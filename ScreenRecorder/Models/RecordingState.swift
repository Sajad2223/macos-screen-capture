import SwiftUI

/// High-level lifecycle of the recorder. Drives almost all UI affordances.
enum RecordingState: Equatable {
    case idle
    case preparing
    case recording
    case paused
    case finishing

    var isActive: Bool {
        switch self {
        case .recording, .paused, .preparing, .finishing:
            return true
        case .idle:
            return false
        }
    }

    /// Whether sample buffers are currently being written to disk.
    var isWriting: Bool {
        self == .recording
    }

    var statusText: String {
        switch self {
        case .idle: return "Idle"
        case .preparing: return "Preparing…"
        case .recording: return "Recording"
        case .paused: return "Paused"
        case .finishing: return "Saving…"
        }
    }

    var sfSymbol: String {
        switch self {
        case .idle: return "stop.circle"
        case .preparing: return "hourglass"
        case .recording: return "record.circle"
        case .paused: return "pause.circle"
        case .finishing: return "square.and.arrow.down"
        }
    }

    var indicatorColor: Color {
        switch self {
        case .idle: return .secondary
        case .preparing: return .orange
        case .recording: return .red
        case .paused: return .yellow
        case .finishing: return .blue
        }
    }
}
