import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var engine: RecorderEngine
    @EnvironmentObject var settings: RecordingSettings
    @EnvironmentObject var content: ShareableContentProvider
    @EnvironmentObject var audioDevices: AudioDeviceProvider
    @EnvironmentObject var permissions: PermissionsManager

    private var isRecording: Bool { engine.state.isActive }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 340, idealWidth: 360, maxWidth: 460)

            mainArea
                .frame(minWidth: 560)
        }
        .frame(minWidth: 980, minHeight: 640)
        .tint(settings.accentTheme.color)
        .onAppear {
            permissions.refresh()
            engine.activate()
        }
        .alert(item: $engine.alert) { alert in
            if alert.kind == .permission {
                return Alert(
                    title: Text(alert.title),
                    message: Text(alert.message),
                    primaryButton: .default(Text("Open System Settings")) {
                        permissions.openScreenRecordingSettings()
                    },
                    secondaryButton: .cancel(Text("OK"))
                )
            }
            return Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(spacing: 14) {
                SourceSelectionView(isRecording: isRecording)
                AudioSettingsView(isRecording: isRecording)
                OutputSettingsView(isRecording: isRecording)
                AppearanceView()
                savedFooter
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var savedFooter: some View {
        if let url = engine.lastSavedURL {
            Button {
                engine.revealLastRecording()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Saved recording")
                            .font(.callout.weight(.medium))
                        Text(url.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.forward.app")
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Reveal in Finder")
        }
    }

    // MARK: Main area

    private var mainArea: some View {
        VStack(spacing: 0) {
            previewArea
            VStack(spacing: 10) {
                PermissionsBanner()
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            RecordingControlsView()
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private var previewArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.black)
                .overlay {
                    if settings.captureScreen {
                        PreviewView(renderer: engine.previewRenderer)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        audioOnlyPlaceholder
                    }
                }
                .overlay(alignment: .topLeading) {
                    recordingBadge
                        .padding(14)
                }
                .overlay {
                    if settings.captureScreen && !engine.isPreviewActive {
                        noPreviewPlaceholder
                    }
                }
                .padding(18)
        }
    }

    private var recordingBadge: some View {
        Group {
            if engine.state == .recording || engine.state == .paused {
                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.state == .recording ? Color.red : Color.yellow)
                        .frame(width: 9, height: 9)
                    Text(engine.state == .recording ? "REC" : "PAUSED")
                        .font(.caption2.weight(.bold))
                    Text(Format.timecode(engine.elapsed))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(.black.opacity(0.55)))
            }
        }
    }

    private var audioOnlyPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 56, weight: .light))
            Text("Audio-only recording")
                .font(.headline)
            Text("Screen capture is off. Only audio will be recorded.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.white.opacity(0.85))
    }

    private var noPreviewPlaceholder: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.large)
            Text("Starting preview…")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}
