import Foundation
import ScreenCaptureKit
import CoreMedia

/// Receives sample buffers from an `SCStream` on background queues and forwards
/// them through plain closures. Kept deliberately non-isolated so the hot path
/// never bounces through the main actor.
final class StreamOutput: NSObject, SCStreamOutput, SCStreamDelegate {

    var onVideoFrame: ((CMSampleBuffer) -> Void)?
    var onSystemAudio: ((CMSampleBuffer) -> Void)?
    var onStreamStopped: ((Error?) -> Void)?

    func stream(_ stream: SCStream,
                didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard isComplete(sampleBuffer) else { return }
            onVideoFrame?(sampleBuffer)
        case .audio:
            onSystemAudio?(sampleBuffer)
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamStopped?(error)
    }

    /// Only "complete" frames carry fresh pixels; idle/blank frames repeat the
    /// previous image and must not be written.
    private func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return false }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus) else {
            return true   // No status attachment → assume usable.
        }
        return status == .complete
    }
}
