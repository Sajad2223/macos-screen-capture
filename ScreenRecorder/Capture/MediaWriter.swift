import Foundation
import AVFoundation
import CoreMedia

/// Encodes and muxes the recording to disk via `AVAssetWriter`.
///
/// Owns the video track plus one or two audio tracks (single mixed track, or
/// separate system + mic tracks). Implements gapless pause/resume by tracking a
/// cumulative `timeOffset` that is subtracted from every sample's timestamp.
final class MediaWriter {

    struct Configuration {
        var url: URL
        var fileType: AVFileType
        var hasVideo: Bool
        var videoSize: CGSize
        var frameRate: Int
        var audioMode: AudioTrackMode
        var hasSystemAudio: Bool
        var hasMicrophone: Bool
    }

    enum WriterError: LocalizedError {
        case couldNotCreateWriter
        case noMediaWritten
        case underlying(Error)

        var errorDescription: String? {
            switch self {
            case .couldNotCreateWriter: return "Could not create the output file."
            case .noMediaWritten: return "No frames were captured, so nothing was saved."
            case .underlying(let error): return error.localizedDescription
            }
        }
    }

    /// Invoked (possibly off-main) the first time the writer enters a failed
    /// state, e.g. the disk fills up.
    var onFailure: ((Error) -> Void)?

    let outputURL: URL
    private let config: Configuration
    private let writer: AVAssetWriter

    private var videoInput: AVAssetWriterInput?
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var mixedAudioInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var micAudioInput: AVAssetWriterInput?

    private let lock = NSLock()
    private var sessionStarted = false
    private var isPaused = false
    private var pendingResume = false
    private var isFinishing = false
    private var timeOffset = CMTime.zero
    private var lastPTS = CMTime.invalid
    private var didReportFailure = false

    // Last *adjusted* timestamp appended to each input, used to enforce strict
    // monotonicity. Anything not strictly greater is dropped — this prevents the
    // duplicate timestamp produced at the first frame after a resume, which
    // otherwise fails the writer.
    private var lastVideoAdjusted = CMTime.negativeInfinity
    private var lastMixedAdjusted = CMTime.negativeInfinity
    private var lastSystemAdjusted = CMTime.negativeInfinity
    private var lastMicAdjusted = CMTime.negativeInfinity

    init(configuration: Configuration) throws {
        self.config = configuration
        self.outputURL = configuration.url

        try? FileManager.default.removeItem(at: configuration.url)
        guard let writer = try? AVAssetWriter(outputURL: configuration.url, fileType: configuration.fileType) else {
            throw WriterError.couldNotCreateWriter
        }
        self.writer = writer

        if configuration.hasVideo {
            configureVideo()
        }
        configureAudio()
    }

    func begin() -> Bool {
        writer.startWriting()
    }

    // MARK: Input configuration

    private func configureVideo() {
        let width = Int(config.videoSize.width.rounded(.down)) & ~1   // force even
        let height = Int(config.videoSize.height.rounded(.down)) & ~1
        let pixels = max(width, 2) * max(height, 2)
        // ~0.12 bits/pixel/frame, clamped to a sane range.
        let bitrate = min(max(Int(Double(pixels) * Double(config.frameRate) * 0.12), 2_000_000), 80_000_000)

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: max(width, 2),
            AVVideoHeightKey: max(height, 2),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: config.frameRate,
                AVVideoMaxKeyFrameIntervalKey: config.frameRate * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: max(width, 2),
            kCVPixelBufferHeightKey as String: max(height, 2)
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: attributes
        )
        if writer.canAdd(input) {
            writer.add(input)
            videoInput = input
            pixelAdaptor = adaptor
        }
    }

    private func configureAudio() {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 48_000,
            AVEncoderBitRateKey: 160_000
        ]

        func makeInput() -> AVAssetWriterInput {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            return input
        }

        switch config.audioMode {
        case .mixed:
            guard config.hasSystemAudio || config.hasMicrophone else { return }
            let input = makeInput()
            if writer.canAdd(input) { writer.add(input); mixedAudioInput = input }

        case .separate:
            if config.hasSystemAudio {
                let input = makeInput()
                if writer.canAdd(input) { writer.add(input); systemAudioInput = input }
            }
            if config.hasMicrophone {
                let input = makeInput()
                if writer.canAdd(input) { writer.add(input); micAudioInput = input }
            }
        }
    }

    // MARK: Timing / pause

    /// Compute the offset-adjusted timestamp for a buffer, or nil if it should
    /// be dropped (paused, finishing, or waiting for the first video frame).
    /// The caller must hold `lock`.
    private func prepareTimeLocked(_ pts: CMTime, isVideo: Bool) -> CMTime? {
        if isPaused || isFinishing { return nil }
        guard pts.isNumeric else { return nil }

        if !sessionStarted {
            // Anchor the timeline to the first video frame so audio never
            // precedes it.
            if config.hasVideo && !isVideo { return nil }
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
            lastPTS = pts
            return pts
        }

        if pendingResume {
            // Remove the paused span from the timeline.
            if lastPTS.isValid && pts > lastPTS {
                timeOffset = timeOffset + (pts - lastPTS)
            }
            pendingResume = false
        }
        let adjusted = pts - timeOffset
        lastPTS = pts
        return adjusted
    }

    func pause() {
        lock.lock(); isPaused = true; lock.unlock()
    }

    func resume() {
        lock.lock()
        if isPaused {
            isPaused = false
            pendingResume = true
        }
        lock.unlock()
    }

    // MARK: Appends
    //
    // Appends run fully under `lock` so they can never race with finish()'s
    // markAsFinished() — appending to a finished input raises an exception and
    // crashes. Each append also enforces strictly increasing timestamps per
    // input, which is what makes pause/resume safe.

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        lock.lock(); defer { lock.unlock() }
        guard writerHealthyLocked(),
              let input = videoInput, let adaptor = pixelAdaptor,
              let adjusted = prepareTimeLocked(pts, isVideo: true),
              adjusted > lastVideoAdjusted,
              input.isReadyForMoreMediaData else { return }
        lastVideoAdjusted = adjusted
        adaptor.append(imageBuffer, withPresentationTime: adjusted)
    }

    func appendMixedAudio(_ sampleBuffer: CMSampleBuffer) {
        append(audio: sampleBuffer, to: mixedAudioInput, last: \.lastMixedAdjusted)
    }

    func appendSystemAudio(_ sampleBuffer: CMSampleBuffer) {
        append(audio: sampleBuffer, to: systemAudioInput, last: \.lastSystemAdjusted)
    }

    func appendMicAudio(_ sampleBuffer: CMSampleBuffer) {
        append(audio: sampleBuffer, to: micAudioInput, last: \.lastMicAdjusted)
    }

    private func append(audio sampleBuffer: CMSampleBuffer,
                        to input: AVAssetWriterInput?,
                        last: ReferenceWritableKeyPath<MediaWriter, CMTime>) {
        guard let input else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        lock.lock(); defer { lock.unlock() }
        guard writerHealthyLocked(),
              let adjusted = prepareTimeLocked(pts, isVideo: false),
              adjusted > self[keyPath: last],
              input.isReadyForMoreMediaData,
              let retimed = sampleBuffer.retimed(to: adjusted) else { return }
        self[keyPath: last] = adjusted
        input.append(retimed)
    }

    /// Caller must hold `lock`.
    private func writerHealthyLocked() -> Bool {
        switch writer.status {
        case .writing:
            return true
        case .failed:
            if !didReportFailure {
                didReportFailure = true
                // The closure hops to the main actor asynchronously, so it's
                // safe to invoke while holding the lock.
                onFailure?(writer.error ?? WriterError.noMediaWritten)
            }
            return false
        default:
            // .unknown (not yet started), .completed, or .cancelled → drop.
            return false
        }
    }

    // MARK: Finishing

    func finish() async -> Result<URL, Error> {
        // Block all further appends *before* marking inputs finished, so a
        // capture thread can never append to a finished input (which crashes).
        lock.lock()
        isFinishing = true
        let started = sessionStarted
        lock.unlock()

        videoInput?.markAsFinished()
        mixedAudioInput?.markAsFinished()
        systemAudioInput?.markAsFinished()
        micAudioInput?.markAsFinished()

        guard started, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            if writer.status == .failed, let error = writer.error {
                return .failure(WriterError.underlying(error))
            }
            return .failure(WriterError.noMediaWritten)
        }

        await writer.finishWriting()

        if writer.status == .completed {
            return .success(outputURL)
        } else {
            return .failure(WriterError.underlying(writer.error ?? WriterError.noMediaWritten))
        }
    }

    func cancel() {
        if writer.status == .writing {
            writer.cancelWriting()
        }
        try? FileManager.default.removeItem(at: outputURL)
    }
}

private extension CMSampleBuffer {
    /// Produce a copy of this sample buffer with a new presentation timestamp.
    func retimed(to pts: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(self),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var out: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: self,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &out
        )
        return status == noErr ? out : nil
    }
}
