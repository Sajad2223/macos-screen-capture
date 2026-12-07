import AppKit

/// Presents a full-screen overlay on a chosen display and lets the user drag a
/// rectangle. The result is reported in display points with a top-left origin,
/// matching `SCStreamConfiguration.sourceRect`.
final class RegionSelectionController {
    static let shared = RegionSelectionController()

    private var window: NSWindow?
    private var completion: ((CGRect?) -> Void)?

    func begin(displayID: CGDirectDisplayID?, completion: @escaping (CGRect?) -> Void) {
        cancel()
        guard let screen = Self.screen(for: displayID) ?? NSScreen.main else {
            completion(nil)
            return
        }
        self.completion = completion

        let view = RegionSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onFinish = { [weak self] rect in self?.finish(rect) }

        let win = KeyableWindow(contentRect: screen.frame,
                                styleMask: .borderless,
                                backing: .buffered,
                                defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = .screenSaver
        win.contentView = view
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(view)
        NSApp.activate(ignoringOtherApps: true)
        window = win
    }

    private func finish(_ rect: CGRect?) {
        let completion = self.completion
        cancel()
        // Ignore degenerate selections.
        if let rect, rect.width >= 16, rect.height >= 16 {
            completion?(rect)
        } else {
            completion?(nil)
        }
    }

    func cancel() {
        window?.orderOut(nil)
        window = nil
        completion = nil
    }

    private static func screen(for displayID: CGDirectDisplayID?) -> NSScreen? {
        guard let displayID else { return nil }
        return NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }
}

private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class RegionSelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?

    private var startPoint: NSPoint?
    private var currentRect: NSRect = .zero

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()

        guard currentRect.width > 0, currentRect.height > 0 else {
            drawHint()
            return
        }

        // Punch out the selection so it appears bright.
        NSColor.clear.setFill()
        currentRect.fill(using: .copy)

        let path = NSBezierPath(rect: currentRect)
        path.lineWidth = 2
        NSColor.controlAccentColor.setStroke()
        path.stroke()

        let label = "\(Int(currentRect.width)) × \(Int(currentRect.height))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attrs)
        let origin = NSPoint(x: currentRect.midX - size.width / 2,
                             y: max(2, currentRect.minY - size.height - 6))
        let bg = NSRect(x: origin.x - 6, y: origin.y - 3, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        label.draw(at: origin, withAttributes: attrs)
    }

    private func drawHint() {
        let hint = "Drag to select an area  ·  Esc to cancel"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9)
        ]
        let size = hint.size(withAttributes: attrs)
        hint.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                  withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentRect = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        currentRect = NSRect(x: min(start.x, point.x),
                             y: min(start.y, point.y),
                             width: abs(point.x - start.x),
                             height: abs(point.y - start.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        onFinish?(currentRect.width > 0 ? currentRect : nil)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onFinish?(nil)
        }
    }
}
