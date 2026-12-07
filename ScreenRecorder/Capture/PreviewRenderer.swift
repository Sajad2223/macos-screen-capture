import Foundation
import AVFoundation
import QuartzCore
import AppKit

/// Owns an `AVSampleBufferDisplayLayer` and renders live frames into it. The
/// layer is created on the main thread but `enqueue(_:)` is safe to call from
/// the capture queue, which is where frames arrive.
final class PreviewRenderer {

    let layer = AVSampleBufferDisplayLayer()

    init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
    }

    func enqueue(_ sampleBuffer: CMSampleBuffer) {
        if layer.status == .failed {
            layer.flush()
        }
        // Render the frame as soon as it arrives rather than relying on a
        // timebase, which keeps the preview live and avoids buffering.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let raw = CFArrayGetValueAtIndex(attachments, 0)
            let dict = unsafeBitCast(raw, to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        layer.enqueue(sampleBuffer)
    }

    func clear() {
        layer.flushAndRemoveImage()
    }
}
