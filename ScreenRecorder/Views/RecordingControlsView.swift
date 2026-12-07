import SwiftUI

/// The prominent transport bar: status, timer, and record / pause / stop.
struct RecordingControlsView: View {
    @EnvironmentObject var engine: RecorderEngine

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                StatusPill(state: engine.state)
                Text(engine.statusDetail)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(minWidth: 160, alignment: .leading)

            Spacer()

            Text(Format.timecode(engine.elapsed))
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(engine.state == .recording ? Color.primary : .secondary)
                .contentTransition(.numericText())

            Spacer()

            HStack(spacing: 12) {
                pauseButton
                recordButton
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var recordButton: some View {
        Button(action: { engine.toggleRecording() }) {
            ZStack {
                Circle()
                    .strokeBorder(Color.primary.opacity(0.25), lineWidth: 2)
                    .frame(width: 52, height: 52)
                RoundedRectangle(cornerRadius: engine.state.isActive ? 6 : 13, style: .continuous)
                    .fill(Color.red)
                    .frame(width: engine.state.isActive ? 22 : 34,
                           height: engine.state.isActive ? 22 : 34)
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: engine.state.isActive)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut("r", modifiers: [.command])
        .help(engine.state.isActive ? "Stop recording (⌘R)" : "Start recording (⌘R)")
        .disabled(engine.state == .preparing || engine.state == .finishing)
    }

    private var pauseButton: some View {
        Button(action: { engine.togglePause() }) {
            Image(systemName: engine.state == .paused ? "play.fill" : "pause.fill")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
        .help(engine.state == .paused ? "Resume (Space)" : "Pause (Space)")
        .disabled(!engine.state.isActive || engine.state == .preparing || engine.state == .finishing)
        .opacity(engine.state.isActive ? 1 : 0.4)
    }
}
