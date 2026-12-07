import Foundation
import Combine
import CoreGraphics

/// User-facing, persisted configuration that the control panel binds to.
/// The engine reads this when a recording starts and observes a few keys to
/// react live (e.g. toggling the microphone on/off while idle).
@MainActor
final class RecordingSettings: ObservableObject {

    // MARK: Source selection

    @Published var sourceType: CaptureSourceType = .display
    @Published var selectedDisplayID: CGDirectDisplayID?
    @Published var selectedWindowID: CGWindowID?

    /// Selected region in global display points, plus the display it lives on.
    @Published var region: CGRect = .zero
    @Published var regionDisplayID: CGDirectDisplayID?

    // MARK: Independent source toggles

    @Published var captureScreen: Bool = true
    @Published var captureSystemAudio: Bool = true
    @Published var captureMicrophone: Bool = true

    // MARK: Devices

    @Published var selectedMicrophoneID: String? {
        didSet { defaults.set(selectedMicrophoneID, forKey: Keys.micID) }
    }

    // MARK: Output

    @Published var outputFormat: OutputFormat {
        didSet { defaults.set(outputFormat.rawValue, forKey: Keys.format) }
    }
    @Published var audioTrackMode: AudioTrackMode {
        didSet { defaults.set(audioTrackMode.rawValue, forKey: Keys.audioMode) }
    }
    @Published var outputDirectory: URL {
        didSet { defaults.set(outputDirectory.path, forKey: Keys.outputDir) }
    }
    @Published var filename: String

    // MARK: Quality

    @Published var frameRate: Int {
        didSet { defaults.set(frameRate, forKey: Keys.frameRate) }
    }
    @Published var showsCursor: Bool {
        didSet { defaults.set(showsCursor, forKey: Keys.showsCursor) }
    }
    /// Hide the recorder's own windows from the capture so the UI doesn't
    /// appear in the recording.
    @Published var excludeOwnApp: Bool {
        didSet { defaults.set(excludeOwnApp, forKey: Keys.excludeSelf) }
    }

    // MARK: Appearance

    @Published var accentTheme: AccentTheme {
        didSet { defaults.set(accentTheme.rawValue, forKey: Keys.accentTheme) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let micID = "settings.microphoneID"
        static let format = "settings.outputFormat"
        static let audioMode = "settings.audioTrackMode"
        static let outputDir = "settings.outputDirectory"
        static let frameRate = "settings.frameRate"
        static let showsCursor = "settings.showsCursor"
        static let excludeSelf = "settings.excludeSelf"
        static let accentTheme = "settings.accentTheme"
    }

    init() {
        let defaults = UserDefaults.standard

        if let raw = defaults.string(forKey: Keys.format), let value = OutputFormat(rawValue: raw) {
            outputFormat = value
        } else {
            outputFormat = .mp4
        }

        if let raw = defaults.string(forKey: Keys.audioMode), let value = AudioTrackMode(rawValue: raw) {
            audioTrackMode = value
        } else {
            audioTrackMode = .mixed
        }

        if let path = defaults.string(forKey: Keys.outputDir),
           FileManager.default.fileExists(atPath: path) {
            outputDirectory = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            outputDirectory = Self.defaultDownloadsDirectory()
        }

        frameRate = defaults.object(forKey: Keys.frameRate) as? Int ?? 60
        showsCursor = defaults.object(forKey: Keys.showsCursor) as? Bool ?? true
        excludeOwnApp = defaults.object(forKey: Keys.excludeSelf) as? Bool ?? true
        selectedMicrophoneID = defaults.string(forKey: Keys.micID)

        if let raw = defaults.string(forKey: Keys.accentTheme), let value = AccentTheme(rawValue: raw) {
            accentTheme = value
        } else {
            accentTheme = .blue
        }

        filename = Self.generateFilename()
    }

    /// Build the destination URL for the next recording, ensuring uniqueness.
    func resolvedOutputURL() -> URL {
        let safeName = filename.isEmpty ? Self.generateFilename() : filename
        let sanitized = safeName.replacingOccurrences(of: "/", with: "-")
        var url = outputDirectory
            .appendingPathComponent(sanitized)
            .appendingPathExtension(outputFormat.fileExtension)

        // Avoid clobbering an existing file.
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = outputDirectory
                .appendingPathComponent("\(sanitized) (\(counter))")
                .appendingPathExtension(outputFormat.fileExtension)
            counter += 1
        }
        return url
    }

    func regenerateFilename() {
        filename = Self.generateFilename()
    }

    static func generateFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screen Recording \(formatter.string(from: Date()))"
    }

    static func defaultDownloadsDirectory() -> URL {
        if let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            return url
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
