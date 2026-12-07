import Foundation
import AVFoundation
import CoreGraphics
import AppKit
import ScreenCaptureKit

enum PermissionStatus {
    case unknown
    case granted
    case denied

    var isGranted: Bool { self == .granted }
}

/// Tracks and requests the two privacy-sensitive permissions the app needs:
/// Screen Recording (TCC) and Microphone. Provides graceful guidance and deep
/// links into System Settings when a permission is missing.
@MainActor
final class PermissionsManager: ObservableObject {

    @Published private(set) var screenRecording: PermissionStatus = .unknown
    @Published private(set) var microphone: PermissionStatus = .unknown

    /// True once we've attempted a request, used to distinguish "ask" from
    /// "denied, go to Settings" in the UI.
    @Published private(set) var didRequestScreenRecording = false

    init() {
        refresh()
    }

    func refresh() {
        screenRecording = CGPreflightScreenCaptureAccess() ? .granted : (didRequestScreenRecording ? .denied : .unknown)

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            microphone = .granted
        case .denied, .restricted:
            microphone = .denied
        case .notDetermined:
            microphone = .unknown
        @unknown default:
            microphone = .unknown
        }
    }

    /// Returns true if every *enabled* source has the permission it requires.
    func hasPermissions(forScreen needsScreen: Bool, microphone needsMic: Bool) -> Bool {
        if needsScreen && !screenRecording.isGranted { return false }
        if needsMic && !microphone.isGranted { return false }
        return true
    }

    // MARK: Screen Recording

    func requestScreenRecording() async {
        didRequestScreenRecording = true
        // CGRequestScreenCaptureAccess presents the system prompt the first
        // time and returns the current grant state. It can block briefly, so
        // run it off the main actor.
        let granted = await Task.detached { CGRequestScreenCaptureAccess() }.value
        if granted {
            screenRecording = .granted
        } else {
            // Fall back to actually probing ScreenCaptureKit, which is the
            // real gate we depend on.
            screenRecording = (await Self.canAccessShareableContent()) ? .granted : .denied
        }
    }

    private static func canAccessShareableContent() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return true
        } catch {
            return false
        }
    }

    // MARK: Microphone

    func requestMicrophone() async {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            microphone = .granted
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            microphone = granted ? .granted : .denied
        case .denied, .restricted:
            microphone = .denied
        @unknown default:
            microphone = .denied
        }
    }

    // MARK: System Settings deep links

    func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    private func open(_ string: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
    }
}
