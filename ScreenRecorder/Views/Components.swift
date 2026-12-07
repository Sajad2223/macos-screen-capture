import SwiftUI
import AppKit

/// A titled card used throughout the control panel for a clean, grouped layout.
struct SectionCard<Header: View, Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                header()
            }
            content()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }
}

extension SectionCard where Header == EmptyView {
    init(title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, systemImage: systemImage, header: { EmptyView() }, content: content)
    }
}

/// A status chip showing the current recorder state with a coloured dot.
struct StatusPill: View {
    let state: RecordingState
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(state.indicatorColor)
                .frame(width: 8, height: 8)
                .opacity(state == .recording ? pulse : 1)
                .animation(state == .recording
                           ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true)
                           : .default,
                           value: pulse)
            if !compact {
                Text(state.statusText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { pulse = 0.3 }
    }

    @State private var pulse: Double = 1
}

/// A small labelled value row.
struct DetailRow<Trailing: View>: View {
    let label: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            trailing()
        }
    }
}
