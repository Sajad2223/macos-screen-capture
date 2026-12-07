import Foundation
import ScreenCaptureKit
import Combine

/// Loads the list of capturable displays and windows from ScreenCaptureKit and
/// keeps it fresh. Also performs sensible auto-selection so the UI always has a
/// valid source chosen.
@MainActor
final class ShareableContentProvider: ObservableObject {

    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var windows: [WindowInfo] = []
    @Published private(set) var lastError: String?
    @Published private(set) var isRefreshing = false

    /// Our own application as seen by ScreenCaptureKit, used to exclude the
    /// recorder's UI from captures.
    private(set) var ownApplication: SCRunningApplication?

    private let ownBundleID = Bundle.main.bundleIdentifier

    /// Always-fresh snapshots keyed by ID. These are updated on every refresh
    /// (even when the visible list is unchanged) so the capture filter is built
    /// from the window's *current* geometry, while the @Published arrays only
    /// change when the list itself does — that keeps the pickers from flickering
    /// or closing during background polling.
    private var windowByID: [CGWindowID: WindowInfo] = [:]
    private var displayByID: [CGDirectDisplayID: DisplayInfo] = [:]
    private var lastWindowSignature = ""
    private var lastDisplaySignature = ""

    /// Refresh the available content. `settings` is used to auto-select a
    /// default display/window when the current selection is empty or stale.
    func refresh(settings: RecordingSettings? = nil) async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )

            let mappedDisplays = content.displays.enumerated().map { index, display in
                DisplayInfo(
                    id: display.displayID,
                    width: display.width,
                    height: display.height,
                    index: index,
                    display: display
                )
            }

            let mappedWindows = content.windows
                .filter { Self.isUserWindow($0, ownBundleID: self.ownBundleID) }
                .map { window in
                    WindowInfo(
                        id: window.windowID,
                        title: window.title ?? "",
                        appName: window.owningApplication?.applicationName ?? "Unknown",
                        window: window
                    )
                }
                .sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }

            self.ownApplication = content.applications.first { $0.bundleIdentifier == self.ownBundleID }

            // Always refresh the keyed snapshots (current geometry).
            self.windowByID = Dictionary(mappedWindows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            self.displayByID = Dictionary(mappedDisplays.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

            // Only republish the visible lists when they actually change.
            let windowSignature = mappedWindows.map { "\($0.id):\($0.displayName)" }.joined(separator: ",")
            if windowSignature != lastWindowSignature {
                lastWindowSignature = windowSignature
                self.windows = mappedWindows
            }
            let displaySignature = mappedDisplays.map { "\($0.id):\($0.name)" }.joined(separator: ",")
            if displaySignature != lastDisplaySignature {
                lastDisplaySignature = displaySignature
                self.displays = mappedDisplays
            }
            self.lastError = nil

            if let settings {
                autoSelect(settings: settings)
            }
        } catch {
            self.lastError = (error as NSError).localizedDescription
        }
    }

    /// System processes whose windows are never useful capture targets (the
    /// Dock, Stage Manager / WindowManager overlays, Notification Center, the
    /// wallpaper, Control Center, etc.).
    private static let systemBundleIDs: Set<String> = [
        "com.apple.dock",
        "com.apple.WindowManager",
        "com.apple.notificationcenterui",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.wallpaper.agent",
        "com.apple.Spotlight",
        "com.apple.spotlight",
        "com.apple.screencaptureui",
        "com.apple.PowerChime",
        "com.apple.TextInputMenuAgent"
    ]

    /// Whether a window is a real, user-facing application window worth showing
    /// in the picker — filters out the desktop, wallpaper backstops, overlays,
    /// and other window-server chrome.
    private static func isUserWindow(_ window: SCWindow, ownBundleID: String?) -> Bool {
        guard let app = window.owningApplication else { return false }
        guard app.bundleIdentifier != ownBundleID else { return false }
        guard !systemBundleIDs.contains(app.bundleIdentifier) else { return false }
        guard !app.applicationName.isEmpty else { return false }
        guard window.isOnScreen else { return false }
        // Normal application windows sit at layer 0; the Dock, wallpaper,
        // backstops, and gesture/shield overlays live at other layers.
        guard window.windowLayer == 0 else { return false }
        guard window.frame.width >= 60, window.frame.height >= 60 else { return false }
        return true
    }

    private func autoSelect(settings: RecordingSettings) {
        // Display: keep current if still present, otherwise pick the main one.
        if settings.selectedDisplayID == nil || displayByID[settings.selectedDisplayID!] == nil {
            settings.selectedDisplayID = displays.first?.id
        }
        if settings.regionDisplayID == nil {
            settings.regionDisplayID = displays.first?.id
        }
        // Window: clear stale selection.
        if let id = settings.selectedWindowID, windowByID[id] == nil {
            settings.selectedWindowID = windows.first?.id
        }
    }

    func display(for id: CGDirectDisplayID?) -> DisplayInfo? {
        guard let id else { return nil }
        return displayByID[id]
    }

    func window(for id: CGWindowID?) -> WindowInfo? {
        guard let id else { return nil }
        return windowByID[id]
    }
}
