import SwiftUI
import AppKit

/// Owns the long-lived object graph and wires dependencies together once.
@MainActor
final class AppContainer: ObservableObject {
    static let shared = AppContainer()

    let settings: RecordingSettings
    let permissions: PermissionsManager
    let content: ShareableContentProvider
    let audioDevices: AudioDeviceProvider
    let engine: RecorderEngine

    private init() {
        let settings = RecordingSettings()
        let permissions = PermissionsManager()
        let content = ShareableContentProvider()
        let audioDevices = AudioDeviceProvider()
        self.settings = settings
        self.permissions = permissions
        self.content = content
        self.audioDevices = audioDevices
        self.engine = RecorderEngine(settings: settings,
                                     permissions: permissions,
                                     content: content,
                                     audioDevices: audioDevices)
    }
}

@main
struct ScreenRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var container = AppContainer.shared

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(container.engine)
                .environmentObject(container.settings)
                .environmentObject(container.content)
                .environmentObject(container.audioDevices)
                .environmentObject(container.permissions)
                .environmentObject(container.engine.meters)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Recording") {
                Button(container.engine.state.isActive ? "Stop Recording" : "Start Recording") {
                    container.engine.toggleRecording()
                }
                .keyboardShortcut("r", modifiers: [.command])
                Button("Pause / Resume") {
                    container.engine.togglePause()
                }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(!container.engine.state.isActive)
            }
        }

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(container.engine)
                .environmentObject(container.settings)
                .environmentObject(container.engine.meters)
        } label: {
            MenuBarLabel()
                .environmentObject(container.engine)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Handles app-level lifecycle: refreshing permissions and gracefully
/// finalizing a recording if the user quits mid-capture.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppContainer.shared.permissions.refresh()
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppContainer.shared.permissions.refresh()
        // Returning to the app after rearranging windows → refresh immediately
        // so the preview/resolution is current without waiting for the poll.
        AppContainer.shared.engine.refreshSources()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let engine = AppContainer.shared.engine
        guard engine.state == .recording || engine.state == .paused else {
            return .terminateNow
        }
        // Finish writing the file before quitting so the recording isn't lost.
        Task { @MainActor in
            await engine.finishForTermination()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
