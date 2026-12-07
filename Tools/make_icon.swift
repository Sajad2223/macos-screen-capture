#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders the Screen Recorder app icon at all macOS sizes into the asset
// catalog. Motif: a modern squircle with a blue→indigo gradient and a white
// record ring with a glowing red dot.  Run:  swift Tools/make_icon.swift

let outputDir = "ScreenRecorder/Assets.xcassets/AppIcon.appiconset"

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a)
}

func makeIcon(pixels S: Int) -> CGImage {
    let s = CGFloat(S)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high

    // Squircle geometry (macOS icon grid leaves transparent margins).
    let inset = s * 0.0935
    let rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = rect.width * 0.2237
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Drop shadow beneath the tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012),
                  blur: s * 0.035,
                  color: color(0, 0, 0, 0.30))
    ctx.addPath(path)
    ctx.setFillColor(color(0, 0, 0, 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient fill.
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let grad = CGGradient(colorsSpace: cs,
                          colors: [color(46, 139, 255), color(106, 44, 224)] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad,
                           start: CGPoint(x: rect.minX, y: rect.maxY),
                           end: CGPoint(x: rect.maxX, y: rect.minY),
                           options: [])

    // Soft top highlight for depth.
    let highlight = CGGradient(colorsSpace: cs,
                               colors: [color(255, 255, 255, 0.22), color(255, 255, 255, 0)] as CFArray,
                               locations: [0, 1])!
    ctx.drawLinearGradient(highlight,
                           start: CGPoint(x: rect.midX, y: rect.maxY),
                           end: CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.08),
                           options: [])
    ctx.restoreGState()

    // Record ring.
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let ringRadius = rect.width * 0.305
    ctx.setStrokeColor(color(255, 255, 255, 0.96))
    ctx.setLineWidth(rect.width * 0.072)
    ctx.addArc(center: center, radius: ringRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    // Glow behind the dot.
    let dotRadius = rect.width * 0.168
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.02, color: color(255, 59, 48, 0.65))
    ctx.setFillColor(color(255, 59, 48, 1))
    ctx.addArc(center: center, radius: dotRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.fillPath()
    ctx.restoreGState()

    // Red record dot with a subtle radial sheen.
    let dotGrad = CGGradient(colorsSpace: cs,
                             colors: [color(255, 105, 97), color(255, 45, 38)] as CFArray,
                             locations: [0, 1])!
    ctx.saveGState()
    ctx.addArc(center: center, radius: dotRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.clip()
    ctx.drawRadialGradient(dotGrad,
                           startCenter: CGPoint(x: center.x - dotRadius * 0.3, y: center.y + dotRadius * 0.3),
                           startRadius: 0,
                           endCenter: center,
                           endRadius: dotRadius * 1.2,
                           options: [])
    ctx.restoreGState()

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to path: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: image.width, height: image.height)
    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: URL(fileURLWithPath: path))
}

let sizes = [16, 32, 64, 128, 256, 512, 1024]
for size in sizes {
    let image = makeIcon(pixels: size)
    writePNG(image, to: "\(outputDir)/icon_\(size).png")
    print("wrote icon_\(size).png")
}
