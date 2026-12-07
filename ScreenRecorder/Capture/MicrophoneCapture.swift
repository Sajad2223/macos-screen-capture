import Foundation
import AVFoundation

/// Wraps an `AVCaptureSession` configured for a single audio input. Supports
/// hot-swapping the input device while running and reports runtime errors
/// (e.g. the active device being unplugged).
final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {

    var onSampleBuffer: ((CMSampleBuffer) -> Void)?
    /// Called (on main) when the capture session hits a runtime error such as a
    /// device disconnect.
    var onRuntimeError: ((Error?) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let sampleQueue = DispatchQueue(label: "ScreenRecorder.MicSamples")
    private let sessionQueue = DispatchQueue(label: "ScreenRecorder.MicSession")
    private var currentInput: AVCaptureDeviceInput?
    private(set) var currentDeviceID: String?

    override init() {
        super.init()
        output.setSampleBufferDelegate(self, queue: sampleQueue)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRuntimeError(_:)),
            name: .AVCaptureSessionRuntimeError,
            object: session
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var isRunning: Bool { session.isRunning }

    func start(device: AVCaptureDevice) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            if self.session.canAddOutput(self.output) {
                self.session.addOutput(self.output)
            }
            self.applyInput(device)
            self.session.commitConfiguration()
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    /// Swap to a different microphone without tearing the session down.
    func switchDevice(_ device: AVCaptureDevice) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.applyInput(device)
            self.session.commitConfiguration()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            if let input = self.currentInput {
                self.session.removeInput(input)
                self.currentInput = nil
                self.currentDeviceID = nil
            }
        }
    }

    private func applyInput(_ device: AVCaptureDevice) {
        if let existing = currentInput {
            session.removeInput(existing)
            currentInput = nil
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
                currentInput = input
                currentDeviceID = device.uniqueID
            }
        } catch {
            DispatchQueue.main.async { self.onRuntimeError?(error) }
        }
    }

    @objc private func handleRuntimeError(_ note: Notification) {
        let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
        DispatchQueue.main.async { self.onRuntimeError?(error) }
    }

    // MARK: AVCaptureAudioDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        onSampleBuffer?(sampleBuffer)
    }
}
