import SwiftUI

/// A horizontal audio level meter with a smoothed RMS bar and a faster peak tick.
struct AudioMeterView: View {
    var amplitude: Float
    var peak: Float
    var isMuted: Bool
    var tint: Color

    private var level: Double { Format.meterPosition(amplitude: amplitude) }
    private var peakLevel: Double { Format.meterPosition(amplitude: peak) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: isMuted
                                ? [Color.secondary.opacity(0.5), Color.secondary.opacity(0.5)]
                                : [tint.opacity(0.85), meterWarnColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(2, geo.size.width * level))
                    .animation(.linear(duration: 0.06), value: level)

                if !isMuted && peakLevel > 0.01 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.5))
                        .frame(width: 2)
                        .offset(x: min(geo.size.width - 2, geo.size.width * peakLevel))
                        .animation(.linear(duration: 0.12), value: peakLevel)
                }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
    }

    private var meterWarnColor: Color {
        level > 0.85 ? .red : (level > 0.7 ? .orange : tint)
    }
}

/// A labelled meter row: icon, name, mute button, and the bar.
struct LabeledMeter: View {
    let title: String
    let systemImage: String
    var amplitude: Float
    var peak: Float
    var isMuted: Bool
    var tint: Color
    var muteAction: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            if let muteAction {
                Button(action: muteAction) {
                    Image(systemName: isMuted ? "\(systemImage).slash" : systemImage)
                        .frame(width: 18)
                        .foregroundStyle(isMuted ? Color.red : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(isMuted ? "Unmute \(title)" : "Mute \(title)")
            } else {
                Image(systemName: systemImage)
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                AudioMeterView(amplitude: amplitude, peak: peak, isMuted: isMuted, tint: tint)
            }
        }
    }
}
