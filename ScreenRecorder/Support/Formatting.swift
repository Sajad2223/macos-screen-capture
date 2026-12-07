import Foundation
import SwiftUI

enum Format {
    /// Render an elapsed duration as H:MM:SS (hours omitted under an hour).
    static func timecode(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Map a linear amplitude (0...1) to a 0...1 meter position on a dB scale,
    /// where -60 dB is the floor and 0 dB is full scale.
    static func meterPosition(amplitude: Float, floor: Float = -60) -> Double {
        guard amplitude > 0 else { return 0 }
        let db = 20 * log10(amplitude)
        let clamped = max(floor, min(0, db))
        return Double((clamped - floor) / -floor)
    }
}

extension URL {
    /// A friendly, abbreviated path for display (e.g. "~/Downloads").
    var abbreviatedPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
