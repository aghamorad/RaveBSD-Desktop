// Builds RaveBSD's full-bleed opaque macOS AppIcon (.iconset) from
// Resources/RaveBSD-Icon-Source.png with zero transparent corners so macOS 26+
// never wraps the icon in a pale squircle plate.
//
//   swift script/make_icon.swift <source.png> <output.iconset>

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func loadSource(_ url: URL) throws -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        throw NSError(domain: "make_icon", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Could not load \(url.path)"])
    }
    return img
}

func drawFullBleedIcon(into ctx: CGContext, size: CGFloat, source: CGImage) {
    let scale = size / 1024.0
    ctx.saveGState()
    ctx.scaleBy(x: scale, y: scale)

    // 1. Deep royal-plum to midnight-indigo full-bleed studio backdrop (matches artwork edge).
    let space = CGColorSpaceCreateDeviceRGB()
    let topColor = CGColor(srgbRed: 0.196, green: 0.039, blue: 0.365, alpha: 1.0)
    let midColor = CGColor(srgbRed: 0.125, green: 0.020, blue: 0.255, alpha: 1.0)
    let bottomColor = CGColor(srgbRed: 0.075, green: 0.012, blue: 0.165, alpha: 1.0)
    if let grad = CGGradient(
        colorsSpace: space,
        colors: [topColor, midColor, bottomColor] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: 512, y: 1024),
            end: CGPoint(x: 512, y: 0),
            options: []
        )
    } else {
        ctx.setFillColor(midColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    }

    // 2. Subtle top-center prism radiance behind the jewel book.
    if let glow = CGGradient(
        colorsSpace: space,
        colors: [
            CGColor(srgbRed: 0.42, green: 0.18, blue: 0.72, alpha: 0.42),
            CGColor(srgbRed: 0.18, green: 0.04, blue: 0.36, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: 512, y: 575), startRadius: 20,
            endCenter: CGPoint(x: 512, y: 575), endRadius: 520,
            options: []
        )
    }

    // 3. Draw the source artwork at 1.18x zoom so its purple background fills
    //    past every corner and macOS's native squircle mask crops cleanly with
    //    zero white border and zero inner seam.
    let zoom: CGFloat = 1.18
    let drawSize = 1024.0 * zoom
    let offset = (1024.0 - drawSize) / 2.0
    ctx.interpolationQuality = .high
    ctx.draw(source, in: CGRect(x: offset, y: offset, width: drawSize, height: drawSize))

    ctx.restoreGState()
}

func renderPNG(points: CGFloat, source: CGImage, to url: URL) throws {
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
        throw NSError(domain: "make_icon", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Could not create \(pixels)px RGB context"])
    }

    drawFullBleedIcon(into: ctx, size: points, source: source)

    guard let image = ctx.makeImage() else {
        throw NSError(domain: "make_icon", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "Could not finalize \(pixels)px image"])
    }
    guard let dest = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil
    ) else {
        throw NSError(domain: "make_icon", code: 4,
                      userInfo: [NSLocalizedDescriptionKey: "Could not open destination \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "make_icon", code: 5,
                      userInfo: [NSLocalizedDescriptionKey: "Could not write \(url.path)"])
    }
}

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: make_icon.swift <source.png> <output.iconset>\n".data(using: .utf8)!)
    exit(2)
}

let sourceURL = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let variants: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

do {
    let source = try loadSource(sourceURL)
    for (name, size) in variants {
        try renderPNG(points: size, source: source, to: outDir.appendingPathComponent(name))
    }
    // Also emit an opaque full-bleed 512x512 PNG beside the Resources folder if requested later
    print("wrote \(variants.count) opaque full-bleed icon PNGs to \(outDir.path)")
} catch {
    FileHandle.standardError.write("make_icon: \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}
