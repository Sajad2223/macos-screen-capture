import Foundation
import Combine
import AVFoundation
import ScreenCaptureKit
import AppKit
import CoreMedia

/// Thread-safe holder for the active `MediaWriter` so the capture queues can
/// reach it without touching the main actor.
private final class WriterBox {
    private let lock = NSLock()
    private var _writer: MediaWriter?
    var current: MediaWriter? {
        get { lock.lock(); defer { lock.unlock() }; return _writer }
        set { lock.lock(); _writer = newValue; lock.unlock() }
    }
}

/// Thread-safe latest-value box for level meters.
private final class LevelsBox {
    private let lock = NSLock()
    private var value = AudioMixer.Levels()
    func set(_ v: AudioMixer.Levels) { lock.lock(); value = v; lock.unlock() }
    func get() -> AudioMixer.Levels { lock.lock(); defer { lock.unlock() }; return value }
}

/// The central recording coordinator. Drives ScreenCaptureKit + microphone
/// capture, live preview, the mixer, and the file writer, and publishes all
/// observable state the UI binds to.
@MainActor
final class RecorderEngine: ObservableObject {

    // MARK: Published state

    @Published private(set) var state: RecordingState = .idle
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var isMicMuted = false
    @Published private(set) var isSystemMuted = false
    @Published private(set) var isPreviewActive = false
    @Published private(set) var activeMicrophoneID: String?
    @Published private(set) var statusDetail: String = ""
    @Published private(set) var lastSavedURL: URL?
    @Published var alert: RecorderAlert?

    let meters = MeterModel()
    let previewRenderer = PreviewRenderer()

    // MARK: Dependencies

    private let settings: RecordingSettings
    private let permissions: PermissionsManager
    private let content: ShareableContentProvider
    private let audioDevices: AudioDeviceProvider

    // MARK: Capture objects

    private let streamOutput = StreamOutput()
    private let mixer = AudioMixer()
    private let mic = MicrophoneCapture()
    private let writerBox = WriterBox()
    private let micLevelsBox = LevelsBox()
    private let systemLevelsBox = LevelsBox()

    private var stream: SCStream?
    private var currentStreamPixelSize: CGSize = CGSize(width: 1280, height: 720)
    private var lockedRecordingSize: CGSize = CGSize(width: 1280, height: 720)
    private var recordingHasVideo = false

    private let videoQueue = DispatchQueue(label: "ScreenRecorder.Video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "ScreenRecorder.SystemAudio", qos: .userInteractive)

    private var cancellables = Set<AnyCancellable>()
    private var uiTimer: Timer?
    private var contentPollTimer: Timer?
    private var opChain: Task<Void, Never> = Task {}

    // Elapsed-time bookkeeping.
    private var recordingStart: Date?
    private var pausedAccumulated: TimeInterval = 0
    private var pauseStarted: Date?

    init(settings: RecordingSettings,
         permissions: PermissionsManager,
         content: ShareableContentProvider,
         audioDevices: AudioDeviceProvider) {
        self.settings = settings
        self.permissions = permissions
        self.content = content
        self.audioDevices = audioDevices

        wireCaptureCallbacks()
        bindSettings()
        startUITimer()
    }

    // MARK: Hot-path wiring (runs on capture queues, never the main actor)

    private func wireCaptureCallbacks() {
        let renderer = previewRenderer
        let box = writerBox
        let mixer = self.mixer

        streamOutput.onVideoFrame = { sampleBuffer in
            renderer.enqueue(sampleBuffer)
            box.current?.appendVideo(sampleBuffer)
        }
        streamOutput.onSystemAudio = { sampleBuffer in
            mixer.appendSystemAudio(sampleBuffer)
        }
        streamOutput.onStreamStopped = { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.handleStreamStopped(error) }
        }

        mic.onSampleBuffer = { sampleBuffer in
            mixer.appendMicAudio(sampleBuffer)
        }
        mic.onRuntimeError = { [weak self] error in
            Task { @MainActor in self?.handleMicError(error) }
        }

        mixer.onMixedAudio = { sampleBuffer in box.current?.appendMixedAudio(sampleBuffer) }
        mixer.onSystemTrack = { sampleBuffer in box.current?.appendSystemAudio(sampleBuffer) }
        mixer.onMicTrack = { sampleBuffer in box.current?.appendMicAudio(sampleBuffer) }

        let micBox = micLevelsBox
        let sysBox = systemLevelsBox
        mixer.onMicLevels = { levels in micBox.set(levels) }
        mixer.onSystemLevels = { levels in sysBox.set(levels) }
    }

    // MARK: Settings observation

    private func bindSettings() {
        // Screen-related changes rebuild the idle preview (debounced). While
        // recording, source selection is handled live; other keys are locked.
        let screenChanges: [AnyPublisher<Void, Never>] = [
            settings.$sourceType.map { _ in () }.eraseToAnyPublisher(),
            settings.$captureScreen.map { _ in () }.eraseToAnyPublisher(),
            settings.$captureSystemAudio.map { _ in () }.eraseToAnyPublisher(),
            settings.$showsCursor.map { _ in () }.eraseToAnyPublisher(),
            settings.$excludeOwnApp.map { _ in () }.eraseToAnyPublisher(),
            settings.$frameRate.map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(screenChanges)
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.handleScreenSettingChange() }
            .store(in: &cancellables)

        // Source selection (display/window/region) — live switch while
        // recording, otherwise a preview rebuild.
        let selectionChanges: [AnyPublisher<Void, Never>] = [
            settings.$selectedDisplayID.map { _ in () }.eraseToAnyPublisher(),
            settings.$selectedWindowID.map { _ in () }.eraseToAnyPublisher(),
            settings.$regionDisplayID.map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(selectionChanges)
            .dropFirst()
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] in self?.handleSourceSelectionChange() }
            .store(in: &cancellables)

        settings.$region
            .dropFirst()
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.handleSourceSelectionChange() }
            .store(in: &cancellables)

        // Microphone changes apply both while idle and while recording.
        Publishers.CombineLatest(settings.$captureMicrophone, settings.$selectedMicrophoneID)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.handleMicrophoneSettingChange() }
            .store(in: &cancellables)

        // A disconnected device that we were actively using → fall back.
        audioDevices.deviceDisconnected
            .receive(on: RunLoop.main)
            .sink { [weak self] id in self?.handleMicrophoneDisconnect(id) }
            .store(in: &cancellables)

        // When the user grants a permission, immediately bring the preview /
        // microphone online without making them hit Refresh.
        permissions.$screenRecording
            .map(\.isGranted)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] granted in if granted { self?.activate() } }
            .store(in: &cancellables)

        permissions.$microphone
            .map(\.isGranted)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] granted in
                guard let self, granted else { return }
                self.updateMicrophone(reconfigureMixer: !self.state.isActive)
            }
            .store(in: &cancellables)
    }

    private func handleScreenSettingChange() {
        guard !state.isActive else { return }
        refreshAndRebuildPreview()
    }

    private func handleSourceSelectionChange() {
        if state.isActive {
            switchSourceLive()
        } else {
            refreshAndRebuildPreview()
        }
    }

    private func handleMicrophoneSettingChange() {
        updateMicrophone(reconfigureMixer: !state.isActive)
    }

    // MARK: Public lifecycle

    /// Refresh available content then (re)build the live preview. Call on
    /// appear and whenever the user asks to refresh sources.
    func activate() {
        runSerial { [weak self] in
            guard let self else { return }
            await self.content.refresh(settings: self.settings)
            self.audioDevices.refresh()
            await self.buildPreview()
        }
    }

    func rebuildPreview() {
        runSerial { [weak self] in
            await self?.buildPreview()
        }
    }

    /// Re-fetch shareable content (fresh window geometry) and rebuild the
    /// preview. Used when the user changes the source so the very first preview
    /// reflects the window's current size/position.
    private func refreshAndRebuildPreview() {
        runSerial { [weak self] in
            guard let self else { return }
            await self.content.refresh(settings: self.settings)
            await self.buildPreview()
        }
    }

    /// Lightweight periodic refresh: re-fetch content (so the window list and the
    /// selected window's geometry stay current) and rebuild the preview only if
    /// the captured size actually changed — e.g. the window was resized or moved
    /// to a display with a different scale. Does nothing while recording.
    func refreshSources() {
        // Only while idle and frontmost — no need to poll the window server in
        // the background. `applicationDidBecomeActive` refreshes on return.
        guard state == .idle, NSApp.isActive else { return }
        runSerial { [weak self] in
            guard let self else { return }
            await self.content.refresh()
            await self.rebuildPreviewIfSizeChanged()
        }
    }

    private func rebuildPreviewIfSizeChanged() async {
        guard state == .idle else { return }
        guard wantsScreenVideo() else { return }
        guard let plan = makeCapturePlan() else { return }
        let width = max(Int(plan.pixelSize.width.rounded(.down)) & ~1, 2)
        let height = max(Int(plan.pixelSize.height.rounded(.down)) & ~1, 2)
        if abs(CGFloat(width) - currentStreamPixelSize.width) > 1 ||
            abs(CGFloat(height) - currentStreamPixelSize.height) > 1 {
            await buildPreview()
        }
    }

    // MARK: Preview construction

    private func buildPreview() async {
        guard !state.isActive else { return }

        let needsStream = wantsScreenVideo() || settings.captureSystemAudio
        await teardownStream()

        if needsStream {
            await startStream(forRecording: false, lockedSize: nil)
        } else {
            previewRenderer.clear()
            systemLevelsBox.set(AudioMixer.Levels())
        }

        // Configure the mixer for preview (levels only, no writing).
        mixer.configure(mode: settings.audioTrackMode,
                        systemEnabled: settings.captureSystemAudio,
                        micEnabled: settings.captureMicrophone)
        mixer.setWriting(false)
        isMicMuted = false
        isSystemMuted = false

        updateMicrophone(reconfigureMixer: false)
        isPreviewActive = needsStream || mic.isRunning
        updateStatusDetail()
    }

    // MARK: Stream construction

    private func startStream(forRecording: Bool, lockedSize: CGSize?) async {
        guard let plan = makeCapturePlan() else {
            isPreviewActive = false
            return
        }
        let config = makeConfiguration(plan: plan, lockedSize: lockedSize)
        currentStreamPixelSize = CGSize(width: config.width, height: config.height)

        let newStream = SCStream(filter: plan.filter, configuration: config, delegate: streamOutput)
        do {
            try newStream.addStreamOutput(streamOutput, type: .screen, sampleHandlerQueue: videoQueue)
            if config.capturesAudio {
                try newStream.addStreamOutput(streamOutput, type: .audio, sampleHandlerQueue: audioQueue)
            }
            try await newStream.startCapture()
            self.stream = newStream
        } catch {
            self.stream = nil
            handleStreamStartFailure(error)
        }
    }

    private func teardownStream() async {
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
    }

    // MARK: Capture plan (filter + sizing)

    private struct CapturePlan {
        var filter: SCContentFilter
        var pixelSize: CGSize
        var wantsVideo: Bool
        var sourceRectPoints: CGRect?
    }

    private func wantsScreenVideo() -> Bool {
        guard settings.captureScreen else { return false }
        switch settings.sourceType {
        case .display: return content.display(for: settings.selectedDisplayID) != nil
        case .window: return content.window(for: settings.selectedWindowID) != nil
        case .region: return (content.display(for: settings.regionDisplayID) ?? content.displays.first) != nil
        }
    }

    private func makeCapturePlan() -> CapturePlan? {
        let wantsVideo = wantsScreenVideo()

        if !wantsVideo {
            // Audio-only: still need a display filter, but keep the frame tiny.
            guard let display = content.display(for: settings.regionDisplayID) ?? content.displays.first else {
                return nil
            }
            return CapturePlan(filter: makeDisplayFilter(display.display),
                               pixelSize: CGSize(width: 192, height: 108),
                               wantsVideo: false,
                               sourceRectPoints: nil)
        }

        switch settings.sourceType {
        case .display:
            guard let info = content.display(for: settings.selectedDisplayID) else { return nil }
            let filter = makeDisplayFilter(info.display)
            let size = pixelDimensions(for: filter,
                                       fallbackPoints: CGSize(width: info.width, height: info.height),
                                       fallbackDisplayID: info.id)
            return CapturePlan(filter: filter, pixelSize: size, wantsVideo: true, sourceRectPoints: nil)
        case .window:
            guard let info = content.window(for: settings.selectedWindowID) else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: info.window)
            // Size from the filter's own scale — the scale of whichever display
            // the window is actually on — so capture is at native resolution
            // even across displays with different scale factors.
            let size = pixelDimensions(for: filter,
                                       fallbackPoints: info.window.frame.size,
                                       fallbackDisplayID: settings.selectedDisplayID)
            return CapturePlan(filter: filter, pixelSize: size, wantsVideo: true, sourceRectPoints: nil)
        case .region:
            guard let info = content.display(for: settings.regionDisplayID) ?? content.displays.first else { return nil }
            let scale = backingScale(for: info.id)
            let region = settings.region == .zero
                ? CGRect(x: 0, y: 0, width: CGFloat(info.width), height: CGFloat(info.height))
                : settings.region
            return CapturePlan(filter: makeDisplayFilter(info.display),
                               pixelSize: CGSize(width: region.width * scale, height: region.height * scale),
                               wantsVideo: true,
                               sourceRectPoints: region)
        }
    }

    private func makeDisplayFilter(_ display: SCDisplay) -> SCContentFilter {
        if settings.excludeOwnApp, let own = content.ownApplication {
            return SCContentFilter(display: display, excludingApplications: [own], exceptingWindows: [])
        }
        return SCContentFilter(display: display, excludingWindows: [])
    }

    private func makeConfiguration(plan: CapturePlan, lockedSize: CGSize?) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let size = lockedSize ?? plan.pixelSize
        config.width = max(Int(size.width.rounded(.down)) & ~1, 2)
        config.height = max(Int(size.height.rounded(.down)) & ~1, 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.frameRate))
        config.queueDepth = 6
        config.showsCursor = settings.showsCursor
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = settings.captureSystemAudio
        config.sampleRate = 48_000
        config.channelCount = 2

        if #available(macOS 14.0, *) {
            config.scalesToFit = true
            if let rect = plan.sourceRectPoints {
                config.sourceRect = rect
            }
        }
        return config
    }

    // MARK: Recording control

    func toggleRecording() {
        switch state {
        case .idle:
            startRecording()
        case .recording, .paused:
            stopRecording()
        case .preparing, .finishing:
            break
        }
    }

    func startRecording() {
        guard state == .idle else { return }

        // Validate that at least one source is enabled.
        guard settings.captureScreen || settings.captureSystemAudio || settings.captureMicrophone else {
            alert = RecorderAlert(title: "Nothing to record",
                                  message: "Enable at least one source: screen, system audio, or microphone.")
            return
        }

        // Permission gate.
        let needsScreen = settings.captureScreen || settings.captureSystemAudio
        let needsMic = settings.captureMicrophone
        guard permissions.hasPermissions(forScreen: needsScreen, microphone: needsMic) else {
            alert = RecorderAlert(title: "Permission required",
                                  message: "Grant Screen Recording and/or Microphone access to start recording.",
                                  kind: .permission)
            return
        }

        // Disk-space guard.
        if let free = availableDiskSpace(at: settings.outputDirectory), free < 300_000_000 {
            alert = RecorderAlert(title: "Low disk space",
                                  message: "Only \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) is available at the destination. Free up space or choose another folder.")
            return
        }

        state = .preparing
        let outputURL = settings.resolvedOutputURL()
        recordingHasVideo = wantsScreenVideo()
        lockedRecordingSize = currentStreamPixelSize

        runSerial { [weak self] in
            await self?.beginRecording(url: outputURL)
        }
    }

    private func beginRecording(url: URL) async {
        // Ensure capture is live and matches record settings.
        let needsStream = recordingHasVideo || settings.captureSystemAudio
        if needsStream && stream == nil {
            await startStream(forRecording: true, lockedSize: nil)
            lockedRecordingSize = currentStreamPixelSize
        }
        updateMicrophone(reconfigureMixer: false)

        let writerConfig = MediaWriter.Configuration(
            url: url,
            fileType: settings.outputFormat.avFileType,
            hasVideo: recordingHasVideo,
            videoSize: lockedRecordingSize,
            frameRate: settings.frameRate,
            audioMode: settings.audioTrackMode,
            hasSystemAudio: settings.captureSystemAudio,
            hasMicrophone: settings.captureMicrophone
        )

        do {
            let writer = try MediaWriter(configuration: writerConfig)
            writer.onFailure = { [weak self] error in
                Task { @MainActor in self?.handleWriterFailure(error) }
            }
            guard writer.begin() else {
                throw MediaWriter.WriterError.couldNotCreateWriter
            }
            mixer.configure(mode: settings.audioTrackMode,
                            systemEnabled: settings.captureSystemAudio,
                            micEnabled: settings.captureMicrophone)
            isMicMuted = false
            isSystemMuted = false
            writerBox.current = writer
            mixer.setWriting(true)

            recordingStart = Date()
            pausedAccumulated = 0
            pauseStarted = nil
            elapsed = 0
            state = .recording
            updateStatusDetail()
        } catch {
            writerBox.current = nil
            mixer.setWriting(false)
            state = .idle
            alert = RecorderAlert(title: "Couldn’t start recording",
                                  message: error.localizedDescription)
        }
    }

    func pause() {
        guard state == .recording else { return }
        writerBox.current?.pause()
        mixer.setWriting(false)
        pauseStarted = Date()
        state = .paused
        updateStatusDetail()
    }

    func resume() {
        guard state == .paused else { return }
        if let pauseStarted {
            pausedAccumulated += Date().timeIntervalSince(pauseStarted)
        }
        pauseStarted = nil
        writerBox.current?.resume()
        mixer.setWriting(true)
        state = .recording
        updateStatusDetail()
    }

    func togglePause() {
        switch state {
        case .recording: pause()
        case .paused: resume()
        default: break
        }
    }

    func stopRecording() {
        guard state == .recording || state == .paused else { return }
        state = .finishing

        // Stop feeding the writer.
        mixer.setWriting(false)
        let writer = writerBox.current
        writerBox.current = nil

        runSerial { [weak self] in
            guard let self else { return }
            let result = await writer?.finish()
            await MainActor.run {
                self.finalizeStop(result: result)
            }
        }
    }

    private func finalizeStop(result: Result<URL, Error>?) {
        recordingStart = nil
        pauseStarted = nil
        pausedAccumulated = 0
        elapsed = 0
        state = .idle
        mixer.reset()

        switch result {
        case .success(let url):
            lastSavedURL = url
            updateStatusDetail()
        case .failure(let error):
            alert = RecorderAlert(title: "Recording not saved", message: error.localizedDescription)
        case .none:
            break
        }
        // Return to live preview.
        rebuildPreview()
    }

    // MARK: Live controls

    func toggleMicMute() {
        isMicMuted.toggle()
        mixer.setMicMuted(isMicMuted)
    }

    func toggleSystemMute() {
        isSystemMuted.toggle()
        mixer.setSystemMuted(isSystemMuted)
    }

    func selectMicrophone(id: String) {
        settings.selectedMicrophoneID = id   // triggers handleMicrophoneSettingChange
    }

    private func updateMicrophone(reconfigureMixer: Bool) {
        let micAllowed = permissions.microphone != .denied
        if settings.captureMicrophone, micAllowed, let device = audioDevices.resolved(id: settings.selectedMicrophoneID) {
            if !mic.isRunning {
                mic.start(device: device.device)
            } else if mic.currentDeviceID != device.id {
                mic.switchDevice(device.device)
            }
            activeMicrophoneID = device.id
            if settings.selectedMicrophoneID != device.id {
                settings.selectedMicrophoneID = device.id
            }
        } else {
            mic.stop()
            activeMicrophoneID = nil
            micLevelsBox.set(AudioMixer.Levels())
        }

        if reconfigureMixer && !state.isActive {
            mixer.configure(mode: settings.audioTrackMode,
                            systemEnabled: settings.captureSystemAudio,
                            micEnabled: settings.captureMicrophone)
        }
        updateStatusDetail()
    }

    private func switchSourceLive() {
        runSerial { [weak self] in
            guard let self, let stream = self.stream else { return }
            guard let plan = self.makeCapturePlan() else { return }
            // Keep the locked recording size so the encoder dimensions stay
            // constant; ScreenCaptureKit scales the new source to fit.
            let config = self.makeConfiguration(plan: plan, lockedSize: self.lockedRecordingSize)
            try? await stream.updateConfiguration(config)
            try? await stream.updateContentFilter(plan.filter)
            await MainActor.run { self.updateStatusDetail() }
        }
    }

    // MARK: Error handling

    private func handleStreamStartFailure(_ error: Error) {
        permissions.refresh()
        if !permissions.screenRecording.isGranted {
            alert = RecorderAlert(title: "Screen Recording permission needed",
                                  message: "ScreenCaptureKit could not start. Grant Screen Recording access in System Settings.",
                                  kind: .permission)
        } else {
            alert = RecorderAlert(title: "Capture failed", message: error.localizedDescription)
        }
        isPreviewActive = false
    }

    private func handleStreamStopped(_ error: Error) {
        // The stream died unexpectedly. If we were recording, save what we have.
        if state == .recording || state == .paused {
            alert = RecorderAlert(title: "Capture interrupted",
                                  message: "The screen capture stopped unexpectedly. Saving what was recorded so far.")
            stopRecording()
        } else {
            self.stream = nil
            isPreviewActive = false
        }
    }

    private func handleMicError(_ error: Error?) {
        // The active mic likely disconnected; try to fall back to the default.
        audioDevices.refresh()
        updateMicrophone(reconfigureMixer: false)
        if activeMicrophoneID == nil && settings.captureMicrophone {
            alert = RecorderAlert(title: "Microphone disconnected",
                                  message: "The selected microphone is no longer available. Choose another input.")
        }
    }

    private func handleMicrophoneDisconnect(_ id: String) {
        guard id == activeMicrophoneID else { return }
        updateMicrophone(reconfigureMixer: false)
    }

    private func handleWriterFailure(_ error: Error) {
        guard state == .recording || state == .paused else { return }
        alert = RecorderAlert(title: "Recording stopped",
                              message: "Writing failed (the disk may be full): \(error.localizedDescription)")
        stopRecording()
    }

    // MARK: Termination

    /// Finish any in-progress recording synchronously-ish for app termination.
    func finishForTermination() async {
        guard state == .recording || state == .paused else { return }
        mixer.setWriting(false)
        let writer = writerBox.current
        writerBox.current = nil
        _ = await writer?.finish()
        state = .idle
    }

    // MARK: UI tick

    private func startUITimer() {
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        uiTimer = timer

        // Periodically re-fetch sources so the window list and capture
        // resolution track windows being moved, resized, opened, or closed —
        // no manual Refresh needed.
        let poll = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshSources() }
        }
        RunLoop.main.add(poll, forMode: .common)
        contentPollTimer = poll
    }

    private func tick() {
        // Elapsed time — only republish when the whole-second value changes so
        // the timer drives at most 1 Hz of UI work.
        if state == .recording, let start = recordingStart {
            let raw = Date().timeIntervalSince(start) - pausedAccumulated
            if Int(raw) != Int(elapsed) { elapsed = raw }
        } else if state == .paused, let start = recordingStart, let pauseStarted {
            let raw = pauseStarted.timeIntervalSince(start) - pausedAccumulated
            if Int(raw) != Int(elapsed) { elapsed = raw }
        }

        // Meters (deduped inside MeterModel) only re-render the meter views.
        let mic = settings.captureMicrophone ? micLevelsBox.get() : AudioMixer.Levels()
        let system = settings.captureSystemAudio ? systemLevelsBox.get() : AudioMixer.Levels()
        meters.update(mic: mic, system: system)
    }

    private func updateStatusDetail() {
        var parts: [String] = []
        if wantsScreenVideo() {
            switch settings.sourceType {
            case .display:
                parts.append(content.display(for: settings.selectedDisplayID)?.name ?? "Display")
            case .window:
                parts.append(content.window(for: settings.selectedWindowID)?.displayName ?? "Window")
            case .region:
                parts.append("Region")
            }
        }
        if settings.captureSystemAudio { parts.append("System audio") }
        if settings.captureMicrophone {
            parts.append(audioDevices.device(for: activeMicrophoneID)?.name ?? "Microphone")
        }
        statusDetail = parts.isEmpty ? "No source selected" : parts.joined(separator: " · ")
    }

    // MARK: Helpers

    private func backingScale(for displayID: CGDirectDisplayID?) -> CGFloat {
        if let displayID {
            for screen in NSScreen.screens {
                if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                   number.uint32Value == displayID {
                    return screen.backingScaleFactor
                }
            }
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }

    /// Native pixel dimensions for a content filter. On macOS 14+ this uses the
    /// filter's own `contentRect` / `pointPixelScale`, which are correct even
    /// when the content lives on a display whose scale differs from the one
    /// selected elsewhere in the UI. Falls back to points × backing scale.
    private func pixelDimensions(for filter: SCContentFilter,
                                 fallbackPoints: CGSize,
                                 fallbackDisplayID: CGDirectDisplayID?) -> CGSize {
        if #available(macOS 14.0, *) {
            let scale = CGFloat(filter.pointPixelScale)
            let rect = filter.contentRect
            if scale > 0, rect.width > 1, rect.height > 1 {
                return CGSize(width: rect.width * scale, height: rect.height * scale)
            }
        }
        let scale = backingScale(for: fallbackDisplayID)
        return CGSize(width: fallbackPoints.width * scale, height: fallbackPoints.height * scale)
    }

    private func availableDiskSpace(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    func revealLastRecording() {
        guard let url = lastSavedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Serialize async capture operations so stream rebuilds never overlap.
    private func runSerial(_ operation: @escaping () async -> Void) {
        let previous = opChain
        opChain = Task { @MainActor in
            await previous.value
            await operation()
        }
    }
}

/// A simple alert payload surfaced to the UI.
struct RecorderAlert: Identifiable {
    enum Kind { case generic, permission }
    let id = UUID()
    let title: String
    let message: String
    var kind: Kind = .generic

    init(title: String, message: String, kind: Kind = .generic) {
        self.title = title
        self.message = message
        self.kind = kind
    }
}
