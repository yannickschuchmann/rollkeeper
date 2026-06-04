#!/usr/bin/env swift
//
// make-appicon.swift — renders the Rollkeeper app icon at every macOS size.
//
// Pure AppKit/CoreGraphics so a fresh checkout can regenerate the icon with no
// external tooling. Run:  swift scripts/make-appicon.swift
//
// Design: a 35mm film strip (the "roll") on a warm amber/sunset gradient — the
// analog-film warmth the app is about. Sprocket holes are punched through to
// the gradient; the frames are cream "photos" running off both edges to read
// as a continuous strip even at 16px.

import AppKit
import CoreGraphics

let outDir = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Rollkeeper/Rollkeeper/Assets.xcassets/AppIcon.appiconset"

let rgb = CGColorSpaceCreateDeviceRGB()

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [r/255, g/255, b/255, a])!
}

// Palette
let bgTop    = color(255, 192, 97)   // warm light amber
let bgBottom = color(238, 108, 43)   // deep orange
let stripDark = color(44, 42, 51)    // warm charcoal
let frameCream = color(255, 246, 232)
let frameTeal  = color(126, 196, 186) // one tinted "photo" for life

func roundedRectPath(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(into ctx: CGContext, size S: CGFloat) {
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high

    // ---- Background squircle (Big Sur grid proportions) ----
    let margin = S * 0.0977
    let rect = CGRect(x: margin, y: margin, width: S - 2*margin, height: S - 2*margin)
    let radius = rect.width * 0.2247
    let bgPath = roundedRectPath(rect, radius)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    let grad = CGGradient(colorsSpace: rgb,
                          colors: [bgTop, bgBottom] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad,
                           start: CGPoint(x: rect.midX, y: rect.maxY),
                           end:   CGPoint(x: rect.midX, y: rect.minY),
                           options: [])
    // Soft top-left highlight for depth
    let hi = CGGradient(colorsSpace: rgb,
                        colors: [color(255, 255, 255, 0.28), color(255, 255, 255, 0)] as CFArray,
                        locations: [0, 1])!
    ctx.drawRadialGradient(hi,
                           startCenter: CGPoint(x: rect.minX + rect.width*0.28, y: rect.maxY - rect.height*0.22),
                           startRadius: 0,
                           endCenter: CGPoint(x: rect.minX + rect.width*0.28, y: rect.maxY - rect.height*0.22),
                           endRadius: rect.width * 0.7,
                           options: [])
    ctx.restoreGState()

    // ---- Film strip (rotated, centered) ----
    let W = rect.width
    let stripLen = W * 1.18          // overruns edges → continuous strip
    let stripThick = W * 0.52
    let angle: CGFloat = 18 * .pi / 180

    ctx.saveGState()
    ctx.translateBy(x: rect.midX, y: rect.midY)
    ctx.rotate(by: angle)

    // Drop shadow under the strip
    ctx.setShadow(offset: CGSize(width: 0, height: -S*0.012),
                  blur: S*0.03,
                  color: color(60, 20, 0, 0.35))

    // Strip body with sprocket holes cut out (even-odd)
    let stripRect = CGRect(x: -stripLen/2, y: -stripThick/2, width: stripLen, height: stripThick)
    let body = CGMutablePath()
    body.addPath(roundedRectPath(stripRect, stripThick*0.06))

    let bandH = stripThick * 0.19          // sprocket band height (top & bottom)
    let holeH = bandH * 0.5
    let holeW = holeH * 1.25
    let holeR = holeH * 0.28
    let pitch = holeW * 2.05               // hole spacing
    let topY = stripThick/2 - bandH/2 - holeH/2
    let botY = -stripThick/2 + bandH/2 - holeH/2
    var x = -stripLen/2 + pitch*0.5
    while x < stripLen/2 - holeW {
        body.addPath(roundedRectPath(CGRect(x: x, y: topY, width: holeW, height: holeH), holeR))
        body.addPath(roundedRectPath(CGRect(x: x, y: botY, width: holeW, height: holeH), holeR))
        x += pitch
    }
    ctx.addPath(body)
    ctx.setFillColor(stripDark)
    ctx.fillPath(using: .evenOdd)
    ctx.setShadow(offset: .zero, blur: 0, color: nil) // clear shadow for inner content

    // ---- Photo frames in the central band ----
    let frameBandH = stripThick - 2*bandH
    let frameInsetY = frameBandH * 0.12
    let frameH = frameBandH - 2*frameInsetY
    let frameW = frameH * 0.92
    let gap = frameW * 0.16

    // Clip to central band so edge frames run off cleanly
    ctx.saveGState()
    ctx.clip(to: CGRect(x: -stripLen/2, y: -frameBandH/2, width: stripLen, height: frameBandH))
    let tints = [frameCream, frameTeal, frameCream, frameCream, frameTeal, frameCream]
    var fx = -stripLen/2 + gap
    var i = 0
    while fx < stripLen/2 {
        let f = CGRect(x: fx, y: -frameH/2, width: frameW, height: frameH)
        ctx.addPath(roundedRectPath(f, frameH*0.08))
        ctx.setFillColor(tints[i % tints.count])
        ctx.fillPath()
        fx += frameW + gap
        i += 1
    }
    ctx.restoreGState()
    ctx.restoreGState()
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                              pixelsWide: size, pixelsHigh: size,
                              bitsPerSample: 8, samplesPerPixel: 4,
                              hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    drawIcon(into: ctx.cgContext, size: CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// macOS AppIcon: each entry is (filename, pixel size)
let images: [(String, Int)] = [
    ("icon_16.png", 16), ("icon_16@2x.png", 32),
    ("icon_32.png", 32), ("icon_32@2x.png", 64),
    ("icon_128.png", 128), ("icon_128@2x.png", 256),
    ("icon_256.png", 256), ("icon_256@2x.png", 512),
    ("icon_512.png", 512), ("icon_512@2x.png", 1024),
]

let fm = FileManager.default
try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

// Render each unique pixel size once, reuse for the duplicate dimensions.
var cache: [Int: Data] = [:]
for (name, px) in images {
    let data = cache[px] ?? render(size: px)
    cache[px] = data
    let path = "\(outDir)/\(name)"
    try! data.write(to: URL(fileURLWithPath: path))
    print("wrote \(path) (\(px)px)")
}
print("Done.")
