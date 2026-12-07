import SwiftUI

/// Accent-color picker: "System" follows the macOS accent color, the rest are
/// fixed presets. Rendered as a row of colour swatches.
struct AppearanceView: View {
    @EnvironmentObject var settings: RecordingSettings

    private let columns = [GridItem(.adaptive(minimum: 38), spacing: 10)]
    private let rainbow: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .pink]

    var body: some View {
        SectionCard(title: "Appearance", systemImage: "paintpalette") {
            Text(settings.accentTheme.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        } content: {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(AccentTheme.allCases) { theme in
                    swatch(theme)
                }
            }
        }
    }

    private func swatch(_ theme: AccentTheme) -> some View {
        let selected = settings.accentTheme == theme
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                settings.accentTheme = theme
            }
        } label: {
            ZStack {
                if theme.isSystem {
                    Circle().fill(AngularGradient(gradient: Gradient(colors: rainbow), center: .center))
                } else {
                    Circle().fill(theme.swatchColor)
                }
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 1)
                }
            }
            .frame(width: 28, height: 28)
            .overlay(
                Circle().strokeBorder(Color.primary.opacity(selected ? 0 : 0.12), lineWidth: 1)
            )
            .overlay(
                Circle()
                    .strokeBorder(selected ? Color.primary.opacity(0.85) : .clear, lineWidth: 2)
                    .padding(-3)
            )
            .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
        }
        .buttonStyle(.plain)
        .help(theme.title)
    }
}
