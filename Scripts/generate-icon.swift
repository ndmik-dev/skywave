#!/usr/bin/env swift
// Generates Skywave's macOS app icon (docs/icon.png and Bundling/Skywave.icns)
// using pure AppKit / CoreGraphics vector drawing and iconutil.

import AppKit
import CoreGraphics
import Foundation
import SwiftUI

let repoRoot: URL = {
    let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    return scriptURL.deletingLastPathComponent().deletingLastPathComponent()
}()

func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
}

func hex(_ rgb: UInt32, _ a: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
    let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
    let b = CGFloat(rgb & 0xFF) / 255.0
    return srgb(r, g, b, a)
}

func continuousSquirclePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .path(in: rect)
        .cgPath
}

func makeLinearGradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    let colors = stops.map(\.1) as CFArray
    let locations = stops.map(\.0)
    return CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: colors,
        locations: locations
    )!
}

func makeArcPath(center: CGPoint, radius: CGFloat, startDeg: CGFloat, endDeg: CGFloat, strokeWidth: CGFloat) -> CGPath {
    let raw = CGMutablePath()
    raw.addArc(
        center: center,
        radius: radius,
        startAngle: startDeg * .pi / 180.0,
        endAngle: endDeg * .pi / 180.0,
        clockwise: false
    )
    return raw.copy(
        strokingWithWidth: strokeWidth,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 10
    )
}

func setScaledShadow(in ctx: CGContext, offset: CGSize, blur: CGFloat, color: CGColor, scale: CGFloat) {
    ctx.setShadow(
        offset: CGSize(width: offset.width * scale, height: offset.height * scale),
        blur: blur * scale,
        color: color
    )
}

func drawSculptedArc(
    in ctx: CGContext,
    path: CGPath,
    topColor: CGColor,
    midColor: CGColor,
    bottomColor: CGColor,
    glowAlpha: CGFloat,
    scale: CGFloat,
    isSmall: Bool
) {
    let bounds = path.boundingBoxOfPath

    // 1. Dark cast shadow onto the recessed charcoal dish
    ctx.saveGState()
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -10), blur: 18, color: srgb(0, 0, 0, 0.58), scale: scale)
    ctx.addPath(path)
    ctx.setFillColor(midColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Warm vermilion bounce glow under the arc
    ctx.saveGState()
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -2), blur: 18, color: hex(0xF04E30, glowAlpha), scale: scale)
    ctx.addPath(path)
    ctx.setFillColor(midColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 3. Clipped vertical sculpted gradient + soft inner bevels
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let bodyGrad = makeLinearGradient([
        (0.00, topColor),
        (0.46, midColor),
        (1.00, bottomColor),
    ])
    ctx.drawLinearGradient(
        bodyGrad,
        start: CGPoint(x: bounds.midX, y: bounds.maxY),
        end: CGPoint(x: bounds.midX, y: bounds.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    if !isSmall {
        // Soft inner top catch-light using inverted even-odd shadow so there is no hard stroke seam
        let outerFrame = bounds.insetBy(dx: -60, dy: -60)
        let inverted = CGMutablePath()
        inverted.addRect(outerFrame)
        inverted.addPath(path)

        ctx.saveGState()
        setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -3.0), blur: 5.0, color: srgb(1.0, 0.90, 0.82, 0.42), scale: scale)
        ctx.addPath(inverted)
        ctx.setFillColor(srgb(0, 0, 0, 1))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // Soft inner bottom shade for molded satin thickness
        ctx.saveGState()
        setScaledShadow(in: ctx, offset: CGSize(width: 0, height: 4.0), blur: 6.0, color: hex(0x3D0802, 0.48), scale: scale)
        ctx.addPath(inverted)
        ctx.setFillColor(srgb(0, 0, 0, 1))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    ctx.restoreGState()
}

func makeFineAnodizedGrainImage(width: Int, height: Int) -> CGImage? {
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    var seed: UInt64 = 0x534B_5957_4156_4502
    for i in 0..<(width * height) {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let v = UInt8((seed >> 40) & 0xFF)
        let idx = i * 4
        if v > 155 {
            let intensity = UInt8(min(255, Int(v - 155) / 14))
            pixels[idx] = 255
            pixels[idx + 1] = 255
            pixels[idx + 2] = 255
            pixels[idx + 3] = intensity
        } else if v < 95 {
            let intensity = UInt8(min(255, Int(95 - v) / 12))
            pixels[idx] = 0
            pixels[idx + 1] = 0
            pixels[idx + 2] = 0
            pixels[idx + 3] = intensity
        }
    }
    let data = Data(pixels)
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )
}

let sharedGrainImage = makeFineAnodizedGrainImage(width: 512, height: 512)

func drawIcon(in ctx: CGContext, pixelSize: Int) {
    let scale = CGFloat(pixelSize) / 1024.0
    let isSmall = pixelSize <= 32
    let showFineDetail = pixelSize >= 64
    let showGrain = pixelSize >= 256

    ctx.saveGState()
    ctx.scaleBy(x: scale, y: scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = continuousSquirclePath(in: tileRect, cornerRadius: 185.4)

    // --- 1. macOS Tile Outer Drop Shadows ---
    ctx.saveGState()
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -18), blur: 30, color: srgb(0, 0, 0, 0.36), scale: scale)
    ctx.addPath(tilePath)
    ctx.setFillColor(hex(0x18181B))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -6), blur: 10, color: srgb(0, 0, 0, 0.24), scale: scale)
    ctx.addPath(tilePath)
    ctx.setFillColor(hex(0x18181B))
    ctx.fillPath()
    ctx.restoreGState()

    // --- 2. Charcoal Anodized Chassis (Clipped to Squircle) ---
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Base vertical machined charcoal gradient
    let chassisGrad = makeLinearGradient([
        (0.00, hex(0x313136)),
        (0.28, hex(0x242429)),
        (0.72, hex(0x1A1A1E)),
        (1.00, hex(0x121215)),
    ])
    ctx.drawLinearGradient(
        chassisGrad,
        start: CGPoint(x: 512, y: tileRect.maxY),
        end: CGPoint(x: 512, y: tileRect.minY),
        options: []
    )

    // Soft studio overhead sheen (startRadius = 0 so there is never an unfilled center disc)
    let topSheen = makeLinearGradient([
        (0.0, srgb(1, 1, 1, 0.065)),
        (1.0, srgb(1, 1, 1, 0.0)),
    ])
    ctx.drawRadialGradient(
        topSheen,
        startCenter: CGPoint(x: 512, y: 900),
        startRadius: 0,
        endCenter: CGPoint(x: 512, y: 800),
        endRadius: 560,
        options: [.drawsBeforeStartLocation]
    )

    if showGrain, let grain = sharedGrainImage {
        ctx.saveGState()
        ctx.setAlpha(0.75)
        ctx.draw(grain, in: tileRect)
        ctx.restoreGState()
    }

    // --- 3. Recessed Circular Retro Tuner Dish ---
    let dishCenter = CGPoint(x: 512, y: 512)
    let dishRadius: CGFloat = 322
    let dishRect = CGRect(
        x: dishCenter.x - dishRadius,
        y: dishCenter.y - dishRadius,
        width: dishRadius * 2,
        height: dishRadius * 2
    )
    let dishPath = CGPath(ellipseIn: dishRect, transform: nil)

    // Outer chamfer catch-light (lower edge catches overhead studio light, upper edge recesses)
    ctx.saveGState()
    let outerBevelRect = dishRect.insetBy(dx: -3.5, dy: -3.5)
    let outerBevelPath = CGPath(ellipseIn: outerBevelRect, transform: nil)
    ctx.addPath(outerBevelPath)
    ctx.setLineWidth(7.0)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let bevelRimGrad = makeLinearGradient([
        (0.00, srgb(0, 0, 0, 0.56)),
        (0.45, srgb(0, 0, 0, 0.10)),
        (0.56, srgb(1, 1, 1, 0.02)),
        (1.00, srgb(1, 1, 1, 0.16)),
    ])
    ctx.drawLinearGradient(
        bevelRimGrad,
        start: CGPoint(x: 512, y: outerBevelRect.maxY),
        end: CGPoint(x: 512, y: outerBevelRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Recessed dish interior
    ctx.saveGState()
    ctx.addPath(dishPath)
    ctx.clip()

    let dishGrad = makeLinearGradient([
        (0.00, hex(0x0C0C0F)),
        (0.35, hex(0x131317)),
        (0.75, hex(0x18181D)),
        (1.00, hex(0x1E1E24)),
    ])
    ctx.drawLinearGradient(
        dishGrad,
        start: CGPoint(x: 512, y: dishRect.maxY),
        end: CGPoint(x: 512, y: dishRect.minY),
        options: []
    )

    // Subtle concentric lathe sheen inside the dish
    if showFineDetail {
        ctx.saveGState()
        for r in stride(from: CGFloat(100), through: CGFloat(312), by: 12) {
            let rr = CGRect(x: dishCenter.x - r, y: dishCenter.y - r, width: r * 2, height: r * 2)
            ctx.setStrokeColor(srgb(1, 1, 1, 0.012))
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: rr)
        }
        ctx.restoreGState()
    }

    // Top inner cast shadow inside the recessed circular rim
    ctx.saveGState()
    let shadowRing = CGMutablePath()
    shadowRing.addRect(dishRect.insetBy(dx: -80, dy: -80))
    shadowRing.addEllipse(in: dishRect)
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -14), blur: 24, color: srgb(0, 0, 0, 0.80), scale: scale)
    ctx.addPath(shadowRing)
    ctx.setFillColor(hex(0x000000))
    ctx.fillPath(using: .evenOdd)
    ctx.restoreGState()

    // Fine concentric calibration rings & retro shortwave dial ticks (hidden at <= 32px)
    if showFineDetail {
        ctx.saveGState()
        for r in [CGFloat(268), CGFloat(182)] {
            let ringRect = CGRect(x: dishCenter.x - r, y: dishCenter.y - r, width: r * 2, height: r * 2)
            ctx.setStrokeColor(srgb(1, 1, 1, 0.044))
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: ringRect)
        }

        // 48 restrained shortwave tuning ticks around the dial perimeter
        let tickCount = 48
        for i in 0..<tickCount {
            let angle = (CGFloat(i) / CGFloat(tickCount)) * 2.0 * .pi
            let isCardinal = (i % 12 == 0)
            let isMajor = (i % 4 == 0)
            let outerR: CGFloat = 304
            let innerR: CGFloat = isCardinal ? 280 : (isMajor ? 286 : 293)
            let alpha: CGFloat = isCardinal ? 0.21 : (isMajor ? 0.13 : 0.068)
            let width: CGFloat = isCardinal ? 3.2 : (isMajor ? 2.4 : 1.6)

            let p1 = CGPoint(x: dishCenter.x + cos(angle) * innerR, y: dishCenter.y + sin(angle) * innerR)
            let p2 = CGPoint(x: dishCenter.x + cos(angle) * outerR, y: dishCenter.y + sin(angle) * outerR)
            ctx.setStrokeColor(srgb(0.95, 0.94, 0.91, alpha))
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.move(to: p1)
            ctx.addLine(to: p2)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    // Warm vermilion ambient "ON AIR" glow spilling across the matte charcoal dish
    let beaconCenter = CGPoint(x: 512, y: 540)
    let ambientGlow = makeLinearGradient([
        (0.00, hex(0xF55436, 0.34)),
        (0.40, hex(0xD8442E, 0.14)),
        (0.80, hex(0xD8442E, 0.03)),
        (1.00, hex(0xD8442E, 0.0)),
    ])
    ctx.drawRadialGradient(
        ambientGlow,
        startCenter: beaconCenter,
        startRadius: 0,
        endCenter: beaconCenter,
        endRadius: 310,
        options: [.drawsBeforeStartLocation]
    )

    // --- 4. Tapered Satin-Gunmetal Broadcast Mast ---
    // Machined dark-titanium mast keeps vermilion as the sole hero accent while
    // anchoring the silhouette directly to Skywave's broadcast antenna glyph.
    let mastTopY: CGFloat = beaconCenter.y - 38
    let mastBottomY: CGFloat = 294
    let mastTopHalfW: CGFloat = isSmall ? 14 : 11.5
    let mastBottomHalfW: CGFloat = isSmall ? 22 : 19.5

    let mastPath = CGMutablePath()
    mastPath.move(to: CGPoint(x: beaconCenter.x - mastTopHalfW, y: mastTopY))
    mastPath.addLine(to: CGPoint(x: beaconCenter.x + mastTopHalfW, y: mastTopY))
    mastPath.addLine(to: CGPoint(x: beaconCenter.x + mastBottomHalfW, y: mastBottomY + 14))
    mastPath.addQuadCurve(
        to: CGPoint(x: beaconCenter.x, y: mastBottomY),
        control: CGPoint(x: beaconCenter.x + mastBottomHalfW, y: mastBottomY)
    )
    mastPath.addQuadCurve(
        to: CGPoint(x: beaconCenter.x - mastBottomHalfW, y: mastBottomY + 14),
        control: CGPoint(x: beaconCenter.x - mastBottomHalfW, y: mastBottomY)
    )
    mastPath.closeSubpath()

    // Mast cast shadow
    ctx.saveGState()
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -10), blur: 16, color: srgb(0, 0, 0, 0.72), scale: scale)
    ctx.addPath(mastPath)
    ctx.setFillColor(hex(0x46464D))
    ctx.fillPath()
    ctx.restoreGState()

    // Cylindrical satin-gunmetal metallic gradient across the mast
    ctx.saveGState()
    ctx.addPath(mastPath)
    ctx.clip()

    let mastHorizGrad = makeLinearGradient([
        (0.00, hex(0x3B3B42)),
        (0.28, hex(0x88878E)),
        (0.46, hex(0x636269)),
        (0.76, hex(0x36363C)),
        (1.00, hex(0x222227)),
    ])
    ctx.drawLinearGradient(
        mastHorizGrad,
        start: CGPoint(x: beaconCenter.x - mastBottomHalfW, y: mastBottomY),
        end: CGPoint(x: beaconCenter.x + mastBottomHalfW, y: mastBottomY),
        options: []
    )

    // Warm vermilion bounce reflection near the upper mast neck + deeper base grounding
    let mastVertGrad = makeLinearGradient([
        (0.00, hex(0xFF6342, 0.44)),
        (0.28, srgb(0, 0, 0, 0.0)),
        (0.78, srgb(0, 0, 0, 0.16)),
        (1.00, srgb(0, 0, 0, 0.42)),
    ])
    ctx.drawLinearGradient(
        mastVertGrad,
        start: CGPoint(x: beaconCenter.x, y: mastTopY),
        end: CGPoint(x: beaconCenter.x, y: mastBottomY),
        options: []
    )
    ctx.restoreGState()

    // Subtle crisp machined rim around the mast so it reads crisply on the dark dish
    if !isSmall {
        ctx.saveGState()
        ctx.addPath(mastPath)
        ctx.setStrokeColor(srgb(1, 1, 1, 0.12))
        ctx.setLineWidth(1.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // --- 5. Sculpted Vermilion Radio Wave Arcs (2 Symmetric Pairs) ---
    let innerStroke: CGFloat = isSmall ? 54 : 46
    let outerStroke: CGFloat = isSmall ? 52 : 44

    let innerRadius: CGFloat = 142
    let outerRadius: CGFloat = 230
    let innerSpan: CGFloat = 43
    let outerSpan: CGFloat = 47

    // Outer pair (rich Skywave signal vermilion #D8442E)
    for (startDeg, endDeg) in [(-outerSpan, outerSpan), (180 - outerSpan, 180 + outerSpan)] {
        let arcPath = makeArcPath(
            center: beaconCenter,
            radius: outerRadius,
            startDeg: startDeg,
            endDeg: endDeg,
            strokeWidth: outerStroke
        )
        drawSculptedArc(
            in: ctx,
            path: arcPath,
            topColor: hex(0xF46244),
            midColor: hex(0xD8442E),
            bottomColor: hex(0x9A2414),
            glowAlpha: 0.26,
            scale: scale,
            isSmall: isSmall
        )
    }

    // Inner pair (brighter, closer to the live transmitter core)
    for (startDeg, endDeg) in [(-innerSpan, innerSpan), (180 - innerSpan, 180 + innerSpan)] {
        let arcPath = makeArcPath(
            center: beaconCenter,
            radius: innerRadius,
            startDeg: startDeg,
            endDeg: endDeg,
            strokeWidth: innerStroke
        )
        drawSculptedArc(
            in: ctx,
            path: arcPath,
            topColor: hex(0xFF7B5B),
            midColor: hex(0xE64E35),
            bottomColor: hex(0xAA2916),
            glowAlpha: 0.36,
            scale: scale,
            isSmall: isSmall
        )
    }

    // --- 6. Central Satin-Lit Vermilion "On Air" Beacon Orb ---
    let bezelRadius: CGFloat = isSmall ? 66 : 64
    let orbRadius: CGFloat = isSmall ? 58 : 53

    // Machined dark socket/collar bezel around the beacon
    let bezelRect = CGRect(
        x: beaconCenter.x - bezelRadius,
        y: beaconCenter.y - bezelRadius,
        width: bezelRadius * 2,
        height: bezelRadius * 2
    )
    ctx.saveGState()
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -9), blur: 18, color: srgb(0, 0, 0, 0.78), scale: scale)
    ctx.addEllipse(in: bezelRect)
    ctx.setFillColor(hex(0x18181C))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: bezelRect)
    ctx.clip()
    let bezelGrad = makeLinearGradient([
        (0.00, hex(0x45444B)),
        (0.45, hex(0x222227)),
        (1.00, hex(0x0E0E11)),
    ])
    ctx.drawLinearGradient(
        bezelGrad,
        start: CGPoint(x: beaconCenter.x, y: bezelRect.maxY),
        end: CGPoint(x: beaconCenter.x, y: bezelRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Luminous satin-anodized vermilion beacon dome (no harsh glossy pinhead specular)
    let orbRect = CGRect(
        x: beaconCenter.x - orbRadius,
        y: beaconCenter.y - orbRadius,
        width: orbRadius * 2,
        height: orbRadius * 2
    )
    ctx.saveGState()
    setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -2), blur: 20, color: hex(0xFF5A3B, 0.56), scale: scale)
    ctx.addEllipse(in: orbRect)
    ctx.setFillColor(hex(0xD8442E))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: orbRect)
    ctx.clip()

    // Soft diffused internal glow radial gradient (startRadius = 0, no hole!)
    let orbGrad = makeLinearGradient([
        (0.00, hex(0xFFA080)),
        (0.28, hex(0xF45D3E)),
        (0.68, hex(0xD8442E)),
        (1.00, hex(0x8C1D0E)),
    ])
    ctx.drawRadialGradient(
        orbGrad,
        startCenter: CGPoint(x: beaconCenter.x - orbRadius * 0.14, y: beaconCenter.y + orbRadius * 0.30),
        startRadius: 0,
        endCenter: beaconCenter,
        endRadius: orbRadius * 1.12,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Delicate satin top dome rim light + warm underside bounce
    if !isSmall {
        let domeFrame = orbRect.insetBy(dx: -40, dy: -40)
        let invOrb = CGMutablePath()
        invOrb.addRect(domeFrame)
        invOrb.addEllipse(in: orbRect)

        ctx.saveGState()
        setScaledShadow(in: ctx, offset: CGSize(width: 0, height: -3.5), blur: 6.0, color: srgb(1.0, 0.92, 0.86, 0.44), scale: scale)
        ctx.addPath(invOrb)
        ctx.setFillColor(srgb(0, 0, 0, 1))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        ctx.saveGState()
        setScaledShadow(in: ctx, offset: CGSize(width: 0, height: 4.0), blur: 7.0, color: hex(0x450902, 0.50), scale: scale)
        ctx.addPath(invOrb)
        ctx.setFillColor(srgb(0, 0, 0, 1))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    ctx.restoreGState() // end orb clip
    ctx.restoreGState() // end dish clip

    // --- 7. Subtle Tactile Inner Rim Bevel on the Charcoal Squircle ---
    ctx.saveGState()
    let insetRect = tileRect.insetBy(dx: 1.8, dy: 1.8)
    let insetPath = continuousSquirclePath(in: insetRect, cornerRadius: 183.6)
    ctx.addPath(insetPath)
    ctx.setLineWidth(isSmall ? 12.0 : 3.4)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let innerRimGrad = makeLinearGradient([
        (0.00, srgb(1, 1, 1, 0.26)),
        (0.28, srgb(1, 1, 1, 0.09)),
        (0.75, srgb(1, 1, 1, 0.05)),
        (1.00, srgb(1, 1, 1, 0.08)),
    ])
    ctx.drawLinearGradient(
        innerRimGrad,
        start: CGPoint(x: 512, y: insetRect.maxY),
        end: CGPoint(x: 512, y: insetRect.minY),
        options: []
    )
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    // Crisp outer hairline so the dark charcoal tile stays sharp on light & dark desktops
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.setStrokeColor(srgb(0, 0, 0, 0.32))
    ctx.setLineWidth(isSmall ? 8.0 : 2.0)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState()
}

func renderPNG(size: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "SkywaveIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }

    // Tag bitmap as sRGB so macOS color management matches Theme.swift.
    let srgbRep = rep.retagging(with: .sRGB) ?? rep

    guard let graphicsContext = NSGraphicsContext(bitmapImageRep: srgbRep) else {
        throw NSError(domain: "SkywaveIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext
    drawIcon(in: graphicsContext.cgContext, pixelSize: size)
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = srgbRep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "SkywaveIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

do {
    let docsDir = repoRoot.appendingPathComponent("docs", isDirectory: true)
    let bundlingDir = repoRoot.appendingPathComponent("Bundling", isDirectory: true)
    try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: bundlingDir, withIntermediateDirectories: true)

    let tmpDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("skywave-icon-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    let iconsetDir = tmpDir.appendingPathComponent("Skywave.iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let slots: [(name: String, pixels: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    for slot in slots {
        try renderPNG(size: slot.pixels, to: iconsetDir.appendingPathComponent(slot.name))
    }

    let docsIconURL = docsDir.appendingPathComponent("icon.png")
    try? FileManager.default.removeItem(at: docsIconURL)
    try FileManager.default.copyItem(
        at: iconsetDir.appendingPathComponent("icon_512x512@2x.png"),
        to: docsIconURL
    )

    let icnsURL = bundlingDir.appendingPathComponent("Skywave.icns")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "SkywaveIcon", code: Int(process.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey: "iconutil failed with status \(process.terminationStatus)"
        ])
    }

    print("generated \(docsIconURL.path)")
    print("generated \(icnsURL.path)")
} catch {
    fputs("error: \(error)\n", stderr)
    exit(1)
}
