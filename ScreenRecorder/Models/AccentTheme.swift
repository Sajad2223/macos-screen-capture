import SwiftUI

/// The app's accent color. `.system` follows the user's macOS accent color
/// (the "Mac theme"); the rest are fixed presets drawn from Apple's palette.
enum AccentTheme: String, CaseIterable, Identifiable {
    case system
    case blue
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case teal
    case graphite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .teal: return "Teal"
        case .graphite: return "Graphite"
        }
    }

    /// The tint to apply. `nil` means "don't override" so SwiftUI uses the
    /// system accent color.
    var color: Color? {
        switch self {
        case .system: return nil
        case .blue: return rgb(10, 132, 255)
        case .purple: return rgb(191, 90, 242)
        case .pink: return rgb(255, 45, 120)
        case .red: return rgb(255, 69, 58)
        case .orange: return rgb(255, 159, 10)
        case .yellow: return rgb(255, 214, 10)
        case .green: return rgb(48, 209, 88)
        case .teal: return rgb(64, 200, 224)
        case .graphite: return rgb(152, 152, 157)
        }
    }

    /// Color used for the swatch in the picker (System shows the live accent).
    var swatchColor: Color { color ?? .accentColor }

    var isSystem: Bool { self == .system }

    private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: 1)
    }
}
