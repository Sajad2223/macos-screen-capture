import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreGraphics
import AppKit

/// What the user wants to capture from the screen.
enum CaptureSourceType: String, CaseIterable, Identifiable {
    case display
    case window
    case region

    var id: String { rawValue }

    var title: String {
        switch self {
        case .display: return "Display"
        case .window: return "Window"
        case .region: return "Region"
        }
    }

    var sfSymbol: String {
        switch self {
        case .display: return "display"
        case .window: return "macwindow"
        case .region: return "selection.pin.in.out"
        }
    }
}

/// Container file format for the finished recording.
enum OutputFormat: String, CaseIterable, Identifiable {
    case mp4
    case mov

    var id: String { rawValue }

    var fileExtension: String { rawValue }

    var displayName: String {
        switch self {
        case .mp4: return "MP4 (H.264 / AAC)"
        case .mov: return "MOV (QuickTime)"
        }
    }

    var avFileType: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        }
    }
}

/// How microphone + system audio are laid down in the output file.
enum AudioTrackMode: String, CaseIterable, Identifiable {
    case mixed
    case separate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mixed: return "Single mixed track"
        case .separate: return "Separate tracks"
        }
    }

    var detail: String {
        switch self {
        case .mixed:
            return "Microphone and system audio are blended into one AAC track. Best compatibility."
        case .separate:
            return "Microphone and system audio are kept as independent tracks (MOV recommended)."
        }
    }
}

/// Lightweight, SwiftUI-friendly wrapper around an `SCDisplay`.
struct DisplayInfo: Identifiable, Hashable {
    let id: CGDirectDisplayID
    let width: Int
    let height: Int
    let index: Int
    let display: SCDisplay

    static func == (lhs: DisplayInfo, rhs: DisplayInfo) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var name: String {
        let localized = Self.localizedName(for: id)
        let resolution = "\(width)×\(height)"
        if let localized {
            return "\(localized) (\(resolution))"
        }
        return "Display \(index + 1) (\(resolution))"
    }

    private static func localizedName(for id: CGDirectDisplayID) -> String? {
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               number.uint32Value == id {
                return screen.localizedName
            }
        }
        return nil
    }
}

/// Lightweight, SwiftUI-friendly wrapper around an `SCWindow`.
struct WindowInfo: Identifiable, Hashable {
    let id: CGWindowID
    let title: String
    let appName: String
    let window: SCWindow

    static func == (lhs: WindowInfo, rhs: WindowInfo) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var displayName: String {
        if title.isEmpty {
            return appName
        }
        return "\(appName) — \(title)"
    }
}

/// Wrapper around an audio capture device for stable identity in pickers.
struct AudioInputDevice: Identifiable, Hashable {
    let id: String
    let name: String
    let device: AVCaptureDevice

    init(device: AVCaptureDevice) {
        self.id = device.uniqueID
        self.name = device.localizedName
        self.device = device
    }

    static func == (lhs: AudioInputDevice, rhs: AudioInputDevice) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
