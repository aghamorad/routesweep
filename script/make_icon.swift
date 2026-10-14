// Draws the app icon at every size the .icns needs.
//
// The canvas is painted edge to edge: no transparent pixel anywhere, because
// macOS sets any icon with a transparent edge on a pale plinth of its own
// choosing. The mark is drawn from the same coordinates at each size rather
// than downscaled from one master, so the 16px version is not a smudge.
//
//   swift script/make_icon.swift <output.iconset>

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Palette

let topColor = CGColor(srgbRed: 0.157, green: 0.667, blue: 0.596, alpha: 1)
let bottomColor = CGColor(srgbRed: 0.043, green: 0.310, blue: 0.278, alpha: 1)
let markColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

// MARK: - Drawing

/// Everything below is expressed in a 1024-point square and scaled to fit.
func drawIcon(into ctx: CGContext, size: CGFloat) {
    let scale = size / 1024.0
    ctx.saveGState()
    ctx.scaleBy(x: scale, y: scale)

    // Full-bleed background.
    let space = CGColorSpaceCreateDeviceRGB()
    if let gradient = CGGradient(
        colorsSpace: space, colors: [topColor, bottomColor] as CFArray, locations: [0, 1]
    ) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: 1024),
            end: CGPoint(x: 0, y: 0),
            options: []
        )
    } else {
        ctx.setFillColor(topColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    }

    // A soft highlight off the top-left, so the square does not read as flat
    // paint when it is sitting next to icons that have depth.
    if let glow = CGGradient(
        colorsSpace: space,
        colors: [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0),
        ] as CFArray,
        locations: [0, 1]
    ) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: 300, y: 760), startRadius: 0,
            endCenter: CGPoint(x: 300, y: 760), endRadius: 720,
            options: []
        )
    }

    // The mark: one route that survived, and the sweep that found it.
    // A check, not a chevron: the short stroke comes down from the left into
    // an elbow below centre, and the long stroke runs up past it.
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 231, y: 550))
    path.addLine(to: CGPoint(x: 431, y: 338))
    path.addLine(to: CGPoint(x: 793, y: 686))

    ctx.setShadow(
        offset: CGSize(width: 0, height: -12),
        blur: 30,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22)
    )
    ctx.setStrokeColor(markColor)
    ctx.setLineWidth(98)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(path)
    ctx.strokePath()

    ctx.restoreGState()
}

// MARK: - Output

func renderPNG(points: CGFloat, to url: URL) throws {
    let pixels = Int(points)
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        throw NSError(domain: "make_icon", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "could not create a \(pixels)px context"])
    }

    ctx.interpolationQuality = .high
    drawIcon(into: ctx, size: points)

    guard let image = ctx.makeImage() else {
        throw NSError(domain: "make_icon", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "could not render \(pixels)px"])
    }
    guard let dest = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil
    ) else {
        throw NSError(domain: "make_icon", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "could not write \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "make_icon", code: 4,
                      userInfo: [NSLocalizedDescriptionKey: "could not finalise \(url.path)"])
    }
}

// MARK: - Main

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write("usage: make_icon.swift <output.iconset>\n".data(using: .utf8)!)
    exit(2)
}

let outDir = URL(fileURLWithPath: arguments[1])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// name, pixel size — the pairs iconutil expects.
let variants: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

do {
    for (name, size) in variants {
        try renderPNG(points: size, to: outDir.appendingPathComponent(name))
    }
} catch {
    FileHandle.standardError.write("make_icon: \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}

print("wrote \(variants.count) images to \(outDir.path)")
