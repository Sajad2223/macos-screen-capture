import SwiftUI
import AppKit

/// The menu bar icon. Shows a live timer while recording so the user can keep an
/// eye on it without opening the window.
struct MenuBarLabel: View {
    @EnvironmentObject var engine: RecorderEngine

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            if engine.state == .recording || engine.state == .paused {
                Text(Format.timecode(engine.elapsed))
                    .monospacedDigit()
            }
        }
    }

    private var symbol: String {
        switch engine.state {
        case .recording: return "record.circle.fill"
        case .paused: return "pause.circle.fill"
        case .preparing, .finishing: return "circle.dotted"
        case .idle: return "record.circle"
        }
    }
}

/// The popover content for the menu bar item: quick transport controls and
/// meters without needing the main window.
struct MenuBarContent: View {
    @EnvironmentObject var engine: RecorderEngine
    @EnvironmentObject var settings: RecordingSettings
    @EnvironmentObject var meters: MeterModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Screen Recorder")
                    .font(.headline)
                Spacer()
                StatusPill(state: engine.state)
            }

            HStack {
                Text(Format.timecode(engine.elapsed))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(engine.state == .recording ? .primary : .secondary)
                Spacer()
                Text(engine.statusDetail)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }

            if settings.captureSystemAudio || settings.captureMicrophone {
                VStack(spacing: 8) {
                    if settings.captureSystemAudio {
                        LabeledMeter(title: "System", systemImage: "speaker.wave.2.fill",
                                     amplitude: meters.system.rms, peak: meters.system.peak,
                                     isMuted: engine.isSystemMuted, tint: .blue,
                                     muteAction: engine.state.isActive ? { engine.toggleSystemMute() } : nil)
                    }
                    if settings.captureMicrophone {
                        LabeledMeter(title: "Mic", systemImage: "mic.fill",
                                     amplitude: meters.mic.rms, peak: meters.mic.peak,
                                     isMuted: engine.isMicMuted, tint: .green,
                                     muteAction: engine.state.isActive ? { engine.toggleMicMute() } : nil)
                    }
                }
            }

            HStack(spacing: 10) {
                Button(action: { engine.toggleRecording() }) {
                    Label(engine.state.isActive ? "Stop" : "Record",
                          systemImage: engine.state.isActive ? "stop.fill" : "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(engine.state.isActive ? .red : .accentColor)
                .controlSize(.large)
                .disabled(engine.state == .preparing || engine.state == .finishing)

                Button(action: { engine.togglePause() }) {
                    Image(systemName: engine.state == .paused ? "play.fill" : "pause.fill")
                        .frame(width: 22)
                }
                .controlSize(.large)
                .disabled(!engine.state.isActive)
            }

            Divider()

            HStack {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Open Window", systemImage: "macwindow")
                }
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(.plain)
            .font(.callout)
        }
        .padding(16)
        .frame(width: 300)
        .tint(settings.accentTheme.color)
    }
}
