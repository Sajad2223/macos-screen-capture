import Foundation
import AVFoundation
import Accelerate

/// Bridging helpers between Core Media sample buffers and AVAudioPCMBuffers,
/// plus a small lock-free-ish ring buffer used by the mixer.

extension CMSampleBuffer {
    /// Copy the PCM payload of this audio sample buffer into an
    /// `AVAudioPCMBuffer` with a matching format.
    func asPCMBuffer() -> AVAudioPCMBuffer? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(self),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }
        var asbd = asbdPtr.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return nil }

        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(self))
        guard frameCount > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        pcm.frameLength = frameCount

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            self,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcm.mutableAudioBufferList
        )
        return status == noErr ? pcm : nil
    }
}

extension AVAudioPCMBuffer {
    /// Wrap this PCM buffer in a ready-to-append `CMSampleBuffer` carrying the
    /// supplied presentation timestamp.
    func asSampleBuffer(presentationTime: CMTime) -> CMSampleBuffer? {
        var asbd = format.streamDescription.pointee
        var formatDescription: CMAudioFormatDescription?
        var status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard status == noErr, let formatDescription else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(asbd.mSampleRate)),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleCount: CMItemCount(frameLength),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else { return nil }

        status = CMSampleBufferSetDataBufferFromAudioBufferList(
            sampleBuffer,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: mutableAudioBufferList
        )
        return status == noErr ? sampleBuffer : nil
    }

    /// RMS + peak across all channels, normalised to 0...1, for level metering.
    /// Assumes a Float32 buffer (the mixer's canonical format).
    func meterLevels() -> (rms: Float, peak: Float) {
        guard let channels = floatChannelData else { return (0, 0) }
        let channelCount = Int(format.channelCount)
        let frames = Int(frameLength)
        guard frames > 0 else { return (0, 0) }

        var rmsAccum: Float = 0
        var peak: Float = 0
        let stride = format.isInterleaved ? channelCount : 1

        for channel in 0..<channelCount {
            let data = format.isInterleaved ? channels[0] + channel : channels[channel]
            var channelRMS: Float = 0
            vDSP_rmsqv(data, vDSP_Stride(stride), &channelRMS, vDSP_Length(frames))
            rmsAccum += channelRMS

            var channelPeak: Float = 0
            vDSP_maxmgv(data, vDSP_Stride(stride), &channelPeak, vDSP_Length(frames))
            peak = max(peak, channelPeak)
        }
        let rms = rmsAccum / Float(channelCount)
        return (min(rms, 1), min(peak, 1))
    }
}

/// A simple interleaved-Float ring buffer guarded by an unfair lock. Used to
/// hold microphone samples until the system-audio carrier pulls them for mixing.
final class FloatRingBuffer {
    private var storage: [Float]
    private var lock = os_unfair_lock_s()
    private let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        self.storage = []
        self.storage.reserveCapacity(capacity)
    }

    var count: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return storage.count
    }

    func append(_ samples: [Float]) {
        os_unfair_lock_lock(&lock)
        storage.append(contentsOf: samples)
        // Bound latency: if we're accumulating more than `capacity`, drop the
        // oldest samples so mixing stays close to real time.
        if storage.count > capacity {
            storage.removeFirst(storage.count - capacity)
        }
        os_unfair_lock_unlock(&lock)
    }

    /// Remove and return exactly `count` samples, zero-padding on underrun.
    func read(_ count: Int) -> [Float] {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        if storage.count >= count {
            let slice = Array(storage[0..<count])
            storage.removeFirst(count)
            return slice
        } else {
            var out = storage
            storage.removeAll(keepingCapacity: true)
            out.append(contentsOf: repeatElement(0, count: count - out.count))
            return out
        }
    }

    func reset() {
        os_unfair_lock_lock(&lock)
        storage.removeAll(keepingCapacity: true)
        os_unfair_lock_unlock(&lock)
    }
}
