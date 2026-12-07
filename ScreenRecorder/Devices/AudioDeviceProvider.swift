import Foundation
import AVFoundation
import Combine

/// Enumerates available microphone / audio input devices and republishes the
/// list when hardware is connected or disconnected.
@MainActor
final class AudioDeviceProvider: ObservableObject {

    @Published private(set) var devices: [AudioInputDevice] = []

    /// Fired with the unique ID of a device that disappears while it was the
    /// active selection — lets the engine react to a mid-recording unplug.
    let deviceDisconnected = PassthroughSubject<String, Never>()

    private var observers: [NSObjectProtocol] = []

    init() {
        refresh()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .AVCaptureDeviceWasConnected, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        observers.append(center.addObserver(
            forName: .AVCaptureDeviceWasDisconnected, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                if let device = note.object as? AVCaptureDevice {
                    self?.deviceDisconnected.send(device.uniqueID)
                }
                self?.refresh()
            }
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func refresh() {
        var types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            types = [.microphone, .external]
        } else {
            types = [.builtInMicrophone, .externalUnknown]
        }
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .audio,
            position: .unspecified
        )
        // De-duplicate by uniqueID (a device can match more than one type).
        var seen = Set<String>()
        devices = session.devices.compactMap { device in
            guard !seen.contains(device.uniqueID) else { return nil }
            seen.insert(device.uniqueID)
            return AudioInputDevice(device: device)
        }
    }

    func device(for id: String?) -> AudioInputDevice? {
        guard let id else { return nil }
        return devices.first { $0.id == id }
    }

    /// The device to actually use given a desired ID — falls back to the system
    /// default input if the desired one is missing.
    func resolved(id: String?) -> AudioInputDevice? {
        if let device = device(for: id) { return device }
        if let id, !id.isEmpty { /* requested device gone */ }
        if let def = AVCaptureDevice.default(for: .audio) {
            return AudioInputDevice(device: def)
        }
        return devices.first
    }
}
