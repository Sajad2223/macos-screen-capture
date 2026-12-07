import SwiftUI
import AVFoundation
import AppKit

/// Hosts the engine's `AVSampleBufferDisplayLayer` so live frames render with
/// hardware acceleration and correct aspect ratio.
struct PreviewView: NSViewRepresentable {
    let renderer: PreviewRenderer

    func makeNSView(context: Context) -> PreviewLayerHostView {
        let view = PreviewLayerHostView()
        view.attach(renderer.layer)
        return view
    }

    func updateNSView(_ nsView: PreviewLayerHostView, context: Context) {
        nsView.attach(renderer.layer)
    }
}

final class PreviewLayerHostView: NSView {
    private weak var displayLayer: CALayer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func attach(_ sublayer: CALayer) {
        guard displayLayer !== sublayer else { return }
        displayLayer?.removeFromSuperlayer()
        sublayer.frame = bounds
        layer?.addSublayer(sublayer)
        displayLayer = sublayer
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer?.frame = bounds
        CATransaction.commit()
    }
}
