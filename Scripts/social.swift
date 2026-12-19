#!/usr/bin/env swift
import AppKit

let canvas = NSImage(size: NSSize(width: 1280, height: 640))
canvas.lockFocus()
NSColor(calibratedWhite: 0.075, alpha: 1).setFill()
NSRect(origin: .zero, size: canvas.size).fill()
func label(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    (text as NSString).draw(at: NSPoint(x: 96, y: y), withAttributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
    ])
}
let accent = NSColor(red: 1, green: 0.42, blue: 0.28, alpha: 1)
for n in 0..<42 {
    let h: CGFloat = n % 7 == 0 ? 25 : 9
    (n == 14 ? accent : NSColor.darkGray).setFill()
    NSRect(x: 98 + CGFloat(n * 13), y: 123, width: 2, height: n == 14 ? 50 : h).fill()
}
NSImage(contentsOfFile: "docs/icon.png")!.draw(in: NSRect(x: 83, y: 415, width: 132, height: 132))
label("Skywave", y: 304, size: 88, weight: .bold, color: .white)
label("Independent radio in your", y: 246, size: 39, weight: .medium, color: .lightGray)
label("Mac’s menu bar.", y: 198, size: 39, weight: .medium, color: .lightGray)
let shot = NSImage(contentsOfFile: "docs/stations.png")!
let height = 320 * shot.size.height / shot.size.width
shot.draw(in: NSRect(x: 801, y: (640 - height) / 2, width: 320, height: height))
canvas.unlockFocus()
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 640,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
canvas.draw(in: NSRect(origin: .zero, size: canvas.size))
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "docs/social.png"))
