#!/usr/bin/env swift
// Draws the SnapReply app icon and writes Resources/AppIcon.icns.
// Run from the repo root:  swift scripts/make-icon.swift
//
// Design: a blue-violet macOS squircle, a white "selection frame" (the screen capture) around a speech bubble (the reply)
// with two lines of text. Everything is vector-drawn per size, so small sizes stay crisp.
import AppKit

func drawIcon(in ctx: CGContext, size s: CGFloat) {
    let u = s / 1024                                   // design unit: everything below is in a 1024 x 1024 space
    ctx.saveGState()
    ctx.scaleBy(x: u, y: u)

    // macOS icon grid: the artwork is an 824 pt rounded square centred in the 1024 canvas
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // soft shadow under the body
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.20, green: 0.30, blue: 0.85, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // gradient fill
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    let gradient = CGGradient(colorsSpace: space, colors: [
        CGColor(red: 0.27, green: 0.62, blue: 1.00, alpha: 1),     // top: bright blue
        CGColor(red: 0.45, green: 0.30, blue: 0.96, alpha: 1),     // bottom: violet
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // gentle highlight on the upper half
    let gloss = CGGradient(colorsSpace: space, colors: [
        CGColor(gray: 1, alpha: 0.20), CGColor(gray: 1, alpha: 0.0),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 520), options: [])
    ctx.restoreGState()

    // selection frame: four corner brackets
    let frame = CGRect(x: 232, y: 262, width: 560, height: 500)
    let arm: CGFloat = 96
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
    ctx.setLineWidth(30)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for (corner, dx, dy) in [(CGPoint(x: frame.minX, y: frame.maxY), 1.0, -1.0),     // top left
                             (CGPoint(x: frame.maxX, y: frame.maxY), -1.0, -1.0),    // top right
                             (CGPoint(x: frame.minX, y: frame.minY), 1.0, 1.0),      // bottom left
                             (CGPoint(x: frame.maxX, y: frame.minY), -1.0, 1.0)] {   // bottom right
        ctx.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
        ctx.addLine(to: corner)
        ctx.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
        ctx.strokePath()
    }

    // speech bubble with a tail at the bottom left
    let bubble = CGRect(x: 322, y: 392, width: 380, height: 270)
    let path = CGMutablePath()
    path.addRoundedRect(in: bubble, cornerWidth: 58, cornerHeight: 58)
    path.move(to: CGPoint(x: 372, y: 400))
    path.addLine(to: CGPoint(x: 352, y: 318))
    path.addLine(to: CGPoint(x: 452, y: 396))
    path.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 18, color: CGColor(gray: 0, alpha: 0.28))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // two lines of text inside the bubble
    ctx.setFillColor(CGColor(red: 0.36, green: 0.40, blue: 0.92, alpha: 1))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 372, y: 562, width: 280, height: 38), cornerWidth: 19, cornerHeight: 19, transform: nil))
    ctx.fillPath()
    ctx.setFillColor(CGColor(red: 0.36, green: 0.40, blue: 0.92, alpha: 0.55))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 372, y: 490, width: 190, height: 38), cornerWidth: 19, cornerHeight: 19, transform: nil))
    ctx.fillPath()

    ctx.restoreGState()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = gc
    drawIcon(in: gc.cgContext, size: CGFloat(size))
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let root = fm.currentDirectoryPath
let work = NSTemporaryDirectory() + "SnapReplyIcon"
let iconset = work + "/AppIcon.iconset"
try? fm.removeItem(atPath: work)
try fm.createDirectory(atPath: iconset, withIntermediateDirectories: true)

// name -> pixel size, as iconutil expects
let files: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in files { try png(size: px).write(to: URL(fileURLWithPath: iconset + "/" + name)) }
try png(size: 1024).write(to: URL(fileURLWithPath: work + "/AppIcon-preview.png"))
print("Preview: " + work + "/AppIcon-preview.png")

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset, "-o", root + "/Resources/AppIcon.icns"]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
