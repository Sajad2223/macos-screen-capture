import Foundation
import AVFoundation
import Accelerate

/// Combines ScreenCaptureKit system audio with AVFoundation microphone audio.
///
/// Two modes:
///  - `.mixed`     → a single blended AAC track (system audio is the timing
///                   carrier; mic samples are buffered and pulled to match).
///  - `.separate`  → each source is converted and emitted on its own track.
///
/// Live mute for either source is honoured by zeroing that source's
/// contribution. Level metering is computed pre-mute so the meters keep moving
/// even while muted.
final class AudioMixer {

    struct Levels: Equatable {
        var rms: Float = 0
        var peak: Float = 0
    }

    /// Canonical mixing/output format: 48 kHz, stereo, interleaved Float32.
    let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 48_000,
        channels: 2,
        interleaved: true
    )!

    // Output sinks (set by the engine).
    var onMixedAudio: ((CMSampleBuffer) -> Void)?
    var onSystemTrack: ((CMSampleBuffer) -> Void)?
    var onMicTrack: ((CMSampleBuffer) -> Void)?
    var onSystemLevels: ((Levels) -> Void)?
    var onMicLevels: ((Levels) -> Void)?

    // Configuration (set before capture starts).
    private(set) var mode: AudioTrackMode = .mixed
    private var systemEnabled = true
    private var micEnabled = true

    // Live state.
    private var systemMuted = false
    private var micMuted = false
    /// When false, levels are still computed but nothing is forwarded to disk.
    /// Mutated only on `queue` (via setWriting) so it can't race with ingest.
    private var isWriting = false

    private let queue = DispatchQueue(label: "ScreenRecorder.AudioMixer")
    private let micRing: FloatRingBuffer
    private var systemConverter: AVAudioConverter?
    private var systemConverterInputFormat: AVAudioFormat?
    private var micConverter: AVAudioConverter?
    private var micConverterInputFormat: AVAudioFormat?

    init() {
        // Hold up to ~0.5 s of stereo float samples before dropping oldest.
        micRing = FloatRingBuffer(capacity: 48_000 * 2 / 2)
    }

    // MARK: Configuration

    func configure(mode: AudioTrackMode, systemEnabled: Bool, micEnabled: Bool) {
        queue.sync {
            self.mode = mode
            self.systemEnabled = systemEnabled
            self.micEnabled = micEnabled
            self.systemMuted = false
            self.micMuted = false
            self.micRing.reset()
            // Clear any converter state carried over from a previous recording.
            self.systemConverter?.reset()
            self.micConverter?.reset()
        }
    }

    func setSystemMuted(_ muted: Bool) {
        queue.async { self.systemMuted = muted }
    }

    func setMicMuted(_ muted: Bool) {
        queue.async { self.micMuted = muted }
    }

    /// Gate forwarding to the writer. Routed through `queue` so it is correctly
    /// ordered with respect to in-flight audio buffers.
    func setWriting(_ writing: Bool) {
        queue.async { self.isWriting = writing }
    }

    func reset() {
        queue.async {
            self.micRing.reset()
            self.isWriting = false
        }
    }

    // MARK: Ingest

    func appendSystemAudio(_ sampleBuffer: CMSampleBuffer) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard let input = sampleBuffer.asPCMBuffer() else { return }
        queue.async { self.handleSystem(input, pts: pts) }
    }

    func appendMicAudio(_ sampleBuffer: CMSampleBuffer) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard let input = sampleBuffer.asPCMBuffer() else { return }
        queue.async { self.handleMic(input, pts: pts) }
    }

    // MARK: System path (carrier)

    private func handleSystem(_ input: AVAudioPCMBuffer, pts: CMTime) {
        guard let converted = convertSystem(input) else { return }
        let levels = converted.meterLevels()
        onSystemLevels?(Levels(rms: levels.rms, peak: levels.peak))

        if systemMuted { zero(converted) }

        switch mode {
        case .separate:
            guard isWriting else { return }
            emit(converted, pts: pts, sink: onSystemTrack)

        case .mixed:
            if micEnabled {
                // Pull a matching number of mic samples and blend.
                let frames = Int(converted.frameLength)
                let channels = Int(outputFormat.channelCount)
                let micSamples = micRing.read(frames * channels)
                blend(into: converted, micInterleaved: micSamples)
            }
            guard isWriting else { return }
            emit(converted, pts: pts, sink: onMixedAudio)
        }
    }

    // MARK: Mic path

    private func handleMic(_ input: AVAudioPCMBuffer, pts: CMTime) {
        guard let converted = convertMic(input) else { return }
        let levels = converted.meterLevels()
        onMicLevels?(Levels(rms: levels.rms, peak: levels.peak))

        if micMuted { zero(converted) }

        switch mode {
        case .separate:
            guard isWriting else { return }
            emit(converted, pts: pts, sink: onMicTrack)

        case .mixed:
            if systemEnabled {
                // System audio is the carrier; stash mic samples for it to pull.
                micRing.append(interleavedSamples(from: converted))
            } else {
                // Mic is the only source → it becomes the carrier.
                guard isWriting else { return }
                emit(converted, pts: pts, sink: onMixedAudio)
            }
        }
    }

    // MARK: Mixing helpers

    /// Sum mic samples into the system buffer in place, then clip to [-1, 1].
    private func blend(into system: AVAudioPCMBuffer, micInterleaved: [Float]) {
        guard let dst = system.floatChannelData?[0] else { return }
        let total = Int(system.frameLength) * Int(outputFormat.channelCount)
        guard total > 0, micInterleaved.count >= total else { return }
        micInterleaved.withUnsafeBufferPointer { mic in
            vDSP_vadd(dst, 1, mic.baseAddress!, 1, dst, 1, vDSP_Length(total))
        }
        var low: Float = -1, high: Float = 1
        vDSP_vclip(dst, 1, &low, &high, dst, 1, vDSP_Length(total))
    }

    private func interleavedSamples(from buffer: AVAudioPCMBuffer) -> [Float] {
        let total = Int(buffer.frameLength) * Int(outputFormat.channelCount)
        guard let data = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: total))
    }

    private func zero(_ buffer: AVAudioPCMBuffer) {
        let total = Int(buffer.frameLength) * Int(outputFormat.channelCount)
        if let data = buffer.floatChannelData?[0] {
            vDSP_vclr(data, 1, vDSP_Length(total))
        }
    }

    private func emit(_ buffer: AVAudioPCMBuffer, pts: CMTime, sink: ((CMSampleBuffer) -> Void)?) {
        guard let sink, let sampleBuffer = buffer.asSampleBuffer(presentationTime: pts) else { return }
        sink(sampleBuffer)
    }

    // MARK: Format conversion

    private func convertSystem(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if input.format == outputFormat { return input }
        if systemConverterInputFormat != input.format {
            systemConverter = AVAudioConverter(from: input.format, to: outputFormat)
            systemConverterInputFormat = input.format
        }
        return convert(input, with: systemConverter)
    }

    private func convertMic(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if input.format == outputFormat { return input }
        if micConverterInputFormat != input.format {
            micConverter = AVAudioConverter(from: input.format, to: outputFormat)
            micConverterInputFormat = input.format
        }
        return convert(input, with: micConverter)
    }

    private func convert(_ input: AVAudioPCMBuffer, with converter: AVAudioConverter?) -> AVAudioPCMBuffer? {
        guard let converter else { return nil }
        let ratio = outputFormat.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return nil
        }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error || output.frameLength == 0 { return nil }
        return output
    }
}
