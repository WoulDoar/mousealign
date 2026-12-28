import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers
import AppKit

// Stylized GIF animations for the README, rendered with CoreGraphics + ImageIO.
// Screen configuration mirrors the developer's current setup:
//   - LS37D80xU  (main, landscape): 817.9x468.9 mm, native 5120x2880
//   - Kuycon P10 (portrait, right): 399.6x599.3 mm, native 3414x5120, rot 90
//
// Screens are laid out in millimeters (physical size), so the drawn rectangles
// are proportional to the panel diagonals (37" vs 28"), not to point counts.
// All drawing uses a y-down coordinate space (like NSView drawing).

let cs = CGColorSpaceCreateDeviceRGB()

// MARK: - Screen configuration (millimeters, y-down)

struct ScreenCfg {
    let name: String
    let res: String
    let rect: CGRect
    let physWMM: CGFloat
    let physHMM: CGFloat
}

let screens: [ScreenCfg] = [
    ScreenCfg(name: "37\", 79 DPI", res: "", rect: CGRect(x: 0, y: 0, width: 817.9, height: 468.9), physWMM: 817.9, physHMM: 468.9),
    ScreenCfg(name: "28\", 109 DPI", res: "", rect: CGRect(x: 817.9, y: -150, width: 399.6, height: 599.3), physWMM: 399.6, physHMM: 599.3),
]

// MARK: - Palette (dark theme, matching ArrangementView / macOS dark)

let colCanvasBG = CGColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1)
let colScreenFill = CGColor(red: 0.38, green: 0.38, blue: 0.38, alpha: 1)
let colScreenStroke = CGColor(red: 0.55, green: 0.55, blue: 0.55, alpha: 1)
let colScreenFillDrag = CGColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
let colText = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
let colTextDim = CGColor(red: 0.62, green: 0.62, blue: 0.65, alpha: 1)
let colWindowBG = CGColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1)
let colTitleBar = CGColor(red: 0.22, green: 0.22, blue: 0.23, alpha: 1)
let colCardBG = CGColor(red: 0.24, green: 0.24, blue: 0.26, alpha: 1)
let colSeparator = CGColor(red: 1, green: 1, blue: 1, alpha: 0.08)

// MARK: - Helpers

func makeContext(width: Int, height: Int) -> CGContext {
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    // Y-down user space, matching NSView drawing conventions.
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    return ctx
}

func drawText(_ s: String, centerIn rect: CGRect, size: CGFloat, weight: NSFont.Weight, color: CGColor) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: color)!]
    let sz = (s as NSString).size(withAttributes: attrs)
    (s as NSString).draw(
        at: CGPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2),
        withAttributes: attrs)
}

func drawScreen(ctx: CGContext, rect: CGRect, title: String, subtitle: String?, dragging: Bool) {
    let path = CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil)
    ctx.addPath(path)
    ctx.setFillColor(dragging ? colScreenFillDrag : colScreenFill)
    ctx.fillPath()
    ctx.addPath(path)
    ctx.setStrokeColor(colScreenStroke)
    ctx.setLineWidth(1)
    ctx.strokePath()
    let titleRect = CGRect(x: rect.minX, y: rect.midY - (subtitle == nil ? 9 : 15), width: rect.width, height: 18)
    drawText(title, centerIn: titleRect, size: 13, weight: .medium, color: colText)
    if let subtitle {
        let subRect = CGRect(x: rect.minX, y: rect.midY + 3, width: rect.width, height: 14)
        drawText(subtitle, centerIn: subRect, size: 10, weight: .regular, color: colTextDim)
    }
}

// Classic macOS arrow cursor, tip at (x, y), pointing up-left.
func drawCursor(ctx: CGContext, x: CGFloat, y: CGFloat, scale: CGFloat, alpha: CGFloat = 1) {
    let pts: [(CGFloat, CGFloat)] = [
        (0, 0), (0, 16.9), (4.5, 12.8), (7.4, 19.3), (10.4, 18.0), (7.5, 11.6), (13.6, 11.6)
    ]
    let path = CGMutablePath()
    path.move(to: CGPoint(x: x, y: y))
    for p in pts.dropFirst() { path.addLine(to: CGPoint(x: x + p.0 * scale, y: y + p.1 * scale)) }
    path.closeSubpath()
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.5))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 0.7 * alpha))
    ctx.setLineWidth(1.2)
    ctx.strokePath()
}

func easeInOut(_ t: CGFloat) -> CGFloat {
    t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
}

func writeGIF(frames: [CGImage], delay: CGFloat, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
    let fileProps: [CFString: Any] = [
        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
    ]
    CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
    let frameProps: [CFString: Any] = [
        kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFUnclampedDelayTime: delay,
            kCGImagePropertyGIFDelayTime: delay,
        ]
    ]
    for f in frames { CGImageDestinationAddImage(dest, f, frameProps as CFDictionary) }
    guard CGImageDestinationFinalize(dest) else { fatalError("Failed to write GIF") }
}

// Projects point-space rects (y-down, as CGDisplayBounds reports) into a y-down view
// area: union of all rects, scaled to fit, centered. Mirrors ArrangementView.viewRects,
// adjusted for the y-down drawing space used here.
func projectLayout(_ rects: [CGRect], in area: CGRect) -> (rects: [CGRect], scale: CGFloat) {
    var union = rects[0]
    for r in rects.dropFirst() { union = union.union(r) }
    let s = min(area.width / union.width, area.height / union.height)
    let ox = area.minX + (area.width - union.width * s) / 2
    let oy = area.minY + (area.height - union.height * s) / 2
    let projected = rects.map { r in
        CGRect(x: ox + (r.minX - union.minX) * s,
               y: oy + (r.minY - union.minY) * s,
               width: r.width * s, height: r.height * s)
    }
    return (projected, s)
}

// MARK: - GIF 1: cursor transition between screens

func renderCursorFrame(ctx: CGContext, size: CGSize, t: CGFloat) {
    ctx.setFillColor(colCanvasBG)
    ctx.fill(CGRect(origin: .zero, size: size))

    let area = CGRect(x: 56, y: 70, width: size.width - 112, height: size.height - 126)
    let (rects, _) = projectLayout(screens.map { $0.rect }, in: area)

    // Dashed straight-line path between screen centers.
    let c0 = CGPoint(x: rects[0].midX, y: rects[0].midY)
    let c1 = CGPoint(x: rects[1].midX, y: rects[1].midY)
    ctx.saveGState()
    ctx.setLineDash(phase: 0, lengths: [5, 5])
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(1.5)
    ctx.move(to: c0)
    ctx.addLine(to: c1)
    ctx.strokePath()
    ctx.restoreGState()

    for (i, r) in rects.enumerated() {
        drawScreen(ctx: ctx, rect: r, title: screens[i].name, subtitle: screens[i].res, dragging: false)
    }

    // Cursor motion: fade in -> move (ease in-out) -> hold with pulse -> fade out.
    let moveEnd: CGFloat = 0.62
    let holdEnd: CGFloat = 0.82
    var pos = c0
    var alpha: CGFloat = 1
    if t < moveEnd {
        let e = easeInOut(t / moveEnd)
        pos = CGPoint(x: c0.x + (c1.x - c0.x) * e, y: c0.y + (c1.y - c0.y) * e)
        if t < 0.06 { alpha = t / 0.06 }
        if t > 0.06 {
            let trailCount = 7
            for k in 1...trailCount {
                let tk = max(0, t - CGFloat(k) * 0.018)
                let te = easeInOut(tk / moveEnd)
                let tp = CGPoint(x: c0.x + (c1.x - c0.x) * te, y: c0.y + (c1.y - c0.y) * te)
                ctx.addEllipse(in: CGRect(x: tp.x - 2.5, y: tp.y - 2.5, width: 5, height: 5))
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35 * (1 - CGFloat(k) / CGFloat(trailCount))))
                ctx.fillPath()
            }
        }
    } else if t < holdEnd {
        pos = c1
        let pulse = (t - moveEnd) / (holdEnd - moveEnd)
        ctx.addEllipse(in: CGRect(x: c1.x - 14 - 10 * pulse, y: c1.y - 14 - 10 * pulse,
                                  width: 28 + 20 * pulse, height: 28 + 20 * pulse))
        ctx.setStrokeColor(CGColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 0.6 * (1 - pulse)))
        ctx.setLineWidth(2)
        ctx.strokePath()
    } else {
        pos = c1
        alpha = max(0, 1 - (t - holdEnd) / (1 - holdEnd))
    }

    drawCursor(ctx: ctx, x: pos.x, y: pos.y, scale: 1.1, alpha: alpha)

    drawText("MouseAlign", centerIn: CGRect(x: 0, y: 16, width: size.width, height: 20), size: 13, weight: .semibold, color: colTextDim)
}

// MARK: - GIF 2: drag-and-drop arrangement in the settings window

func renderDragFrame(ctx: CGContext, size: CGSize, t: CGFloat) {
    ctx.setFillColor(colWindowBG)
    ctx.fill(CGRect(origin: .zero, size: size))

    // Window chrome.
    let win = CGRect(x: 36, y: 24, width: size.width - 72, height: size.height - 48)
    let titleBar = CGRect(x: win.minX, y: win.minY, width: win.width, height: 34)
    ctx.setFillColor(colTitleBar)
    ctx.fill(titleBar)
    let lights: [(CGColor, CGFloat)] = [
        (CGColor(red: 1, green: 0.37, blue: 0.34, alpha: 1), 0),
        (CGColor(red: 1, green: 0.74, blue: 0.24, alpha: 1), 20),
        (CGColor(red: 0.31, green: 0.78, blue: 0.31, alpha: 1), 40),
    ]
    for (color, dx) in lights {
        ctx.addEllipse(in: CGRect(x: titleBar.minX + 14 + dx, y: titleBar.midY - 6, width: 12, height: 12))
        ctx.setFillColor(color)
        ctx.fillPath()
    }
    drawText("MouseAlign — расстановка экранов", centerIn: titleBar, size: 12, weight: .medium, color: colTextDim)

    // Content split: canvas (left) + settings panel (right) + bottom bar.
    let panelW: CGFloat = 264
    let bottomH: CGFloat = 44
    let content = CGRect(x: win.minX, y: titleBar.maxY, width: win.width, height: win.height - titleBar.height - bottomH)
    let canvasRect = CGRect(x: content.minX, y: content.minY, width: content.width - panelW, height: content.height)
    let panelRect = CGRect(x: canvasRect.maxX, y: content.minY, width: panelW, height: content.height)
    let bottomBar = CGRect(x: win.minX, y: content.maxY, width: win.width, height: bottomH)
    ctx.setFillColor(colCanvasBG)
    ctx.fill(canvasRect)
    ctx.setStrokeColor(colSeparator)
    ctx.setLineWidth(1)
    ctx.move(to: CGPoint(x: bottomBar.minX, y: bottomBar.minY))
    ctx.addLine(to: CGPoint(x: bottomBar.maxX, y: bottomBar.minY))
    ctx.strokePath()
    let saveBtn = CGRect(x: bottomBar.maxX - 96, y: bottomBar.midY - 14, width: 80, height: 28)
    let savePath = CGPath(roundedRect: saveBtn, cornerWidth: 6, cornerHeight: 6, transform: nil)
    ctx.addPath(savePath)
    ctx.setFillColor(CGColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1))
    ctx.fillPath()
    drawText("Сохранить", centerIn: saveBtn, size: 12, weight: .medium, color: colText)

    // Animation timeline (normalized t):
    //   0.00-0.10  cursor approaches the portrait screen
    //   0.10-0.16  press (screen turns blue)
    //   0.16-0.62  drag: slide around the main screen, edge-to-edge contact
    //   0.62-0.70  release
    //   0.70-0.90  hold, cursor returns to the panel
    //   0.90-1.00  reset to the initial layout
    let approachEnd: CGFloat = 0.10
    let pressEnd: CGFloat = 0.16
    let dragEnd: CGFloat = 0.62
    let releaseEnd: CGFloat = 0.70

    // Millimeter-space positions. Like the magnet in ArrangementView, the dragged
    // screen never separates from nor overlaps the main one: it travels around it
    // in edge-to-edge contact - up along the right edge, left along the top edge,
    // down along the left edge - and ends vertically centered on the left side.
    let kuyconStart = screens[1].rect
    let mainRect = screens[0].rect
    let kuyconTarget = CGRect(x: -kuyconStart.width,
                              y: mainRect.midY - kuyconStart.height / 2,
                              width: kuyconStart.width, height: kuyconStart.height)
    let topY = mainRect.minY - kuyconStart.height
    let legA = kuyconStart.minY - topY
    let legB = kuyconStart.minX - kuyconTarget.minX
    let legC = kuyconTarget.minY - topY
    let legTotal = legA + legB + legC

    func contactPath(_ e: CGFloat) -> CGPoint {
        let d = e * legTotal
        if d < legA {
            return CGPoint(x: kuyconStart.minX, y: kuyconStart.minY - d)
        } else if d < legA + legB {
            return CGPoint(x: kuyconStart.minX - (d - legA), y: topY)
        } else {
            return CGPoint(x: kuyconTarget.minX, y: topY + (d - legA - legB))
        }
    }

    var kuycon = kuyconStart
    var dragging = false

    if t < approachEnd {
        // Cursor stays in the panel until the press.
    } else if t < pressEnd {
        dragging = true
    } else if t < dragEnd {
        dragging = true
        kuycon.origin = contactPath(easeInOut((t - pressEnd) / (dragEnd - pressEnd)))
    } else if t < releaseEnd {
        kuycon = kuyconTarget
    } else if t < 0.90 {
        kuycon = kuyconTarget
    } else {
        kuycon.origin = contactPath(1 - easeInOut((t - 0.90) / 0.10))
    }

    // Project the live layout every frame, like ArrangementView does.
    let area = canvasRect.insetBy(dx: 20, dy: 20)
    let (viewRects, _) = projectLayout([screens[0].rect, kuycon], in: area)

    // Cursor position in view space.
    let panelCursor = CGPoint(x: panelRect.midX, y: panelRect.maxY - 40)
    var cursorPos = panelCursor
    if t < approachEnd {
        let e = easeInOut(t / approachEnd)
        cursorPos = CGPoint(x: panelCursor.x + (viewRects[1].midX - panelCursor.x) * e,
                            y: panelCursor.y + (viewRects[1].midY - panelCursor.y) * e)
    } else if t < 0.90 {
        cursorPos = CGPoint(x: viewRects[1].midX, y: viewRects[1].midY)
    } else {
        let e = easeInOut((t - 0.90) / 0.10)
        let hold = CGPoint(x: kuyconTarget.midX, y: kuyconTarget.midY)
        cursorPos = CGPoint(x: hold.x + (panelCursor.x - hold.x) * e,
                            y: hold.y + (panelCursor.y - hold.y) * e)
    }
    drawScreen(ctx: ctx, rect: viewRects[0], title: screens[0].name, subtitle: screens[0].res, dragging: false)
    drawScreen(ctx: ctx, rect: viewRects[1], title: screens[1].name, subtitle: screens[1].res, dragging: dragging)

    // Settings panel with two cards; offset values reflect the drag.
    ctx.setFillColor(colWindowBG)
    ctx.fill(panelRect)
    let cardW = panelRect.width - 24
    let cardH: CGFloat = 128
    let rows = ["Ширина, мм", "Высота, мм", "Смещ. X, мм", "Смещ. Y, мм"]
    let mainValues = ["817.9", "468.9", "0.0", "0.0"]
    let kuyconValues = ["399.6", "599.3",
                        String(format: "%.1f", kuycon.minX - kuyconStart.minX),
                        String(format: "%.1f", kuyconStart.minY - kuycon.minY)]

    for (i, cfg) in screens.enumerated() {
        let values = i == 0 ? mainValues : kuyconValues
        let cardY = panelRect.minY + 12 + CGFloat(i) * (cardH + 10)
        let card = CGRect(x: panelRect.minX + 12, y: cardY, width: cardW, height: cardH)
        let cardPath = CGPath(roundedRect: card, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.addPath(cardPath)
        ctx.setFillColor(colCardBG)
        ctx.fillPath()

        let chip = CGRect(x: card.minX + 10, y: card.minY + 10, width: 22, height: 22)
        let chipPath = CGPath(roundedRect: chip, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(chipPath)
        ctx.setFillColor(CGColor(red: 0.62, green: 0.62, blue: 0.62, alpha: 1))
        ctx.fillPath()
        drawText(cfg.name, centerIn: CGRect(x: chip.maxX + 6, y: chip.minY, width: card.width - 40, height: chip.height),
                 size: 12, weight: .semibold, color: colText)

        for (r, row) in rows.enumerated() {
            let rowY = card.minY + 42 + CGFloat(r) * 21
            drawText(row, centerIn: CGRect(x: card.minX + 12, y: rowY - 7, width: 120, height: 14),
                     size: 10, weight: .regular, color: colTextDim)
            let valueColor: CGColor = (i == 1 && r >= 2 && dragging)
                ? CGColor(red: 0.35, green: 0.75, blue: 1.0, alpha: 1)
                : colText
            let valueStr = values[r] as NSString
            let vAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .medium),
                .foregroundColor: NSColor(cgColor: valueColor)!,
            ]
            let vSize = valueStr.size(withAttributes: vAttrs)
            valueStr.draw(at: CGPoint(x: card.maxX - 12 - vSize.width, y: rowY - 7), withAttributes: vAttrs)
            if r < rows.count - 1 {
                ctx.setStrokeColor(colSeparator)
                ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: card.minX + 12, y: rowY + 14))
                ctx.addLine(to: CGPoint(x: card.maxX - 12, y: rowY + 14))
                ctx.strokePath()
            }
        }
    }

    drawCursor(ctx: ctx, x: cursorPos.x, y: cursorPos.y, scale: 1.0)
}

// MARK: - Render

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("Usage: GenerateGifs <output-dir>")
    exit(1)
}
let outDir = args[1]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func renderFrames(width: Int, height: Int, count: Int, draw: (CGContext, CGSize, CGFloat) -> Void) -> [CGImage] {
    let size = CGSize(width: width, height: height)
    var frames: [CGImage] = []
    for i in 0..<count {
        let ctx = makeContext(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(ctx, size, CGFloat(i) / CGFloat(count - 1))
        NSGraphicsContext.restoreGraphicsState()
        frames.append(ctx.makeImage()!)
    }
    return frames
}

let gif1 = renderFrames(width: 900, height: 500, count: 44) { ctx, size, t in
    renderCursorFrame(ctx: ctx, size: size, t: t)
}
let url1 = URL(fileURLWithPath: outDir).appendingPathComponent("cursor-transition.gif")
writeGIF(frames: gif1, delay: 0.09, to: url1)
print("rendered \(url1.path) (\(gif1.count) frames)")

let gif2 = renderFrames(width: 960, height: 600, count: 56) { ctx, size, t in
    renderDragFrame(ctx: ctx, size: size, t: t)
}
let url2 = URL(fileURLWithPath: outDir).appendingPathComponent("drag-arrange.gif")
writeGIF(frames: gif2, delay: 0.1, to: url2)
print("rendered \(url2.path) (\(gif2.count) frames)")