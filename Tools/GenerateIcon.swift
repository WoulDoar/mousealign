import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers

// Icon concept: two monitor edges shaped like ][ —
// the right edge of the left monitor is thin, the left edge of the right monitor is thick.
// A mouse cursor sits in the center, on top of the seam.

let canvas: CGFloat = 1024

func drawIcon(ctx: CGContext) {
    ctx.translateBy(x: 0, y: canvas)
    ctx.scaleBy(x: 1, y: -1)

    let cs = CGColorSpaceCreateDeviceRGB()

    // Background: rounded square, dark gradient
    let inset: CGFloat = 64
    let bgRect = CGRect(x: inset, y: inset, width: canvas - 2 * inset, height: canvas - 2 * inset)
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 200, cornerHeight: 200, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    let bgGradient = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.24, green: 0.27, blue: 0.34, alpha: 1),
            CGColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1)
        ] as CFArray,
        locations: [0, 1])!
    ctx.drawLinearGradient(bgGradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: canvas), options: [])
    ctx.restoreGState()

    // Subtle border on the rounded square
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
    ctx.setLineWidth(3)
    ctx.strokePath()

    // Monitor edges
    let edgeTop = CGColor(red: 0.80, green: 0.84, blue: 0.90, alpha: 1)
    let edgeBottom = CGColor(red: 0.52, green: 0.57, blue: 0.66, alpha: 1)
    let edgeGradient = CGGradient(colorsSpace: cs, colors: [edgeTop, edgeBottom] as CFArray, locations: [0, 1])!

    func drawEdge(x: CGFloat, width: CGFloat, height: CGFloat) {
        let rect = CGRect(x: x, y: (canvas - height) / 2, width: width, height: height)
        let path = CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(edgeGradient, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
        ctx.restoreGState()
    }

    // Left monitor: right edge is thin
    drawEdge(x: 268, width: 44, height: 520)
    // Right monitor: left edge is thick
    drawEdge(x: 692, width: 92, height: 620)

    // Cursor: classic arrow pointing up-left, centered on the seam
    let scale: CGFloat = 17
    let cursorPoints: [(CGFloat, CGFloat)] = [
        (0, 0), (0, 16.9), (4.5, 12.8), (7.4, 19.3), (10.4, 18.0), (7.5, 11.6), (13.6, 11.6)
    ]
    let cursorW: CGFloat = 13.6 * scale
    let cursorH: CGFloat = 19.3 * scale
    let ox = canvas / 2 - cursorW / 2
    let oy = canvas / 2 - cursorH / 2

    let cursorPath = CGMutablePath()
    cursorPath.move(to: CGPoint(x: ox, y: oy))
    for p in cursorPoints.dropFirst() {
        cursorPath.addLine(to: CGPoint(x: ox + p.0 * scale, y: oy + p.1 * scale))
    }
    cursorPath.closeSubpath()

    // Soft shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(cursorPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Thin dark outline for contrast
    ctx.addPath(cursorPath)
    ctx.setStrokeColor(CGColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 0.55))
    ctx.setLineWidth(4)
    ctx.strokePath()
}

func renderPNG(to url: URL, pixelSize: Int) {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }

    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(pixelSize) / canvas, y: CGFloat(pixelSize) / canvas)
    drawIcon(ctx: ctx)

    guard let image = ctx.makeImage() else {
        fatalError("Failed to create image")
    }

    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to write PNG")
    }
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("Usage: GenerateIcon <output-dir>")
    exit(1)
}

let outDir = args[1]
let fm = FileManager.default
try? fm.removeItem(atPath: outDir)
try! fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let sizes: [(name: String, px: Int)] = [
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

for s in sizes {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(s.name)
    renderPNG(to: url, pixelSize: s.px)
    print("rendered \(s.name)")
}