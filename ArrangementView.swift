import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

final class ArrangementView: NSView {
    var infos: [DisplayInfo] = []
    var offsets: [String: CGPoint] = [:]
    var onOffsetsChanged: (([String: CGPoint]) -> Void)?

    private var dragIndex: Int?
    private var dragStartMouse: CGPoint = .zero
    private var dragStartOffset: CGPoint = .zero
    private var dragStartLayout: CGRect = .zero
    private var lastLayout: [CGRect] = []
    private var layoutScale: CGFloat = 1
    private var names: [CGDirectDisplayID: String]?
    var needsNormalize = false

    private func constrain(_ raw: CGRect, others: [CGRect]) -> CGRect {
        var r = raw
        for _ in 0..<8 {
            var moved = false
            for q in others {
                let inter = r.intersection(q)
                guard inter.width > 0.5, inter.height > 0.5 else { continue }
                let pushRight = q.maxX - r.minX
                let pushLeft = r.maxX - q.minX
                let pushUp = q.maxY - r.minY
                let pushDown = r.maxY - q.minY
                let dx = min(pushRight, pushLeft)
                let dy = min(pushUp, pushDown)
                if dx <= dy {
                    r.origin.x += pushRight <= pushLeft ? pushRight : -pushLeft
                } else {
                    r.origin.y += pushUp <= pushDown ? pushUp : -pushDown
                }
                moved = true
            }
            if !moved { break }
        }
        return r
    }

    private func normalize() {
        guard lastLayout.count > 1 else { return }
        for i in lastLayout.indices {
            let others = lastLayout.enumerated().filter { $0.offset != i }.map { $0.element }
            let fixed = constrain(lastLayout[i], others: others)
            let info = infos[i]
            let (sx, sy) = scale(for: info)
            let dxMM = (fixed.midX - lastLayout[i].midX) / layoutScale * sx
            let dyMM = -(fixed.midY - lastLayout[i].midY) / layoutScale * sy
            if abs(dxMM) > 0.01 || abs(dyMM) > 0.01 {
                var off = offsets[info.hwKey] ?? .zero
                off.x += dxMM
                off.y += dyMM
                offsets[info.hwKey] = off
            }
        }
        onOffsetsChanged?(offsets)
    }

    private func scale(for info: DisplayInfo) -> (CGFloat, CGFloat) {
        (info.physWidthMM / max(1, info.bounds.width), info.physHeightMM / max(1, info.bounds.height))
    }

    private func viewRects() -> [CGRect] {
        let qr = infos.map { info -> CGRect in
            let off = offsets[info.hwKey] ?? .zero
            let (sx, sy) = scale(for: info)
            return CGRect(
                x: info.bounds.minX + off.x / sx,
                y: info.bounds.minY + off.y / sy,
                width: info.bounds.width, height: info.bounds.height)
        }
        guard !qr.isEmpty else { return [] }
        var rects = qr
        for i in rects.indices {
            let others = rects.enumerated().filter { $0.offset != i }.map { $0.element }
            rects[i] = constrain(rects[i], others: others)
        }
        var union = rects[0]
        for r in rects.dropFirst() { union = union.union(r) }
        let pad: CGFloat = 24
        let avail = CGRect(x: pad, y: pad, width: max(1, bounds.width - 2 * pad), height: max(1, bounds.height - 2 * pad))
        let s = min(avail.width / union.width, avail.height / union.height)
        layoutScale = s
        let ox = avail.minX + (avail.width - union.width * s) / 2
        let oy = avail.minY + (avail.height - union.height * s) / 2
        return rects.map { r in
            CGRect(x: ox + (r.minX - union.minX) * s,
                   y: oy + (union.maxY - r.maxY) * s,
                   width: r.width * s, height: r.height * s)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.13, alpha: 1).setFill()
        bounds.fill()
        lastLayout = viewRects()
        if needsNormalize {
            needsNormalize = false
            normalize()
            needsDisplay = true
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        for (i, r) in lastLayout.enumerated() {
            let path = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)
            (i == dragIndex ? NSColor.systemBlue : NSColor(calibratedWhite: 0.38, alpha: 1)).setFill()
            path.fill()
            NSColor(calibratedWhite: 0.55, alpha: 1).setStroke()
            path.lineWidth = 1
            path.stroke()
            let info = infos[i]
            if names == nil { names = displayNames() }
            let title = names?[info.id] ?? "Дисплей \(info.id)"
            let size = (title as NSString).size(withAttributes: attrs)
            (title as NSString).draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for (i, r) in lastLayout.enumerated() where r.contains(p) {
            dragIndex = i
            dragStartMouse = p
            dragStartOffset = offsets[infos[i].hwKey] ?? .zero
            dragStartLayout = r
            needsDisplay = true
            return
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let i = dragIndex else { return }
        let p = convert(event.locationInWindow, from: nil)
        let info = infos[i]
        let (sx, sy) = scale(for: info)
        var raw = dragStartLayout.offsetBy(dx: p.x - dragStartMouse.x, dy: p.y - dragStartMouse.y)

        let others = lastLayout.enumerated().filter { $0.offset != i }.map { $0.element }

        // Магнит: контакт по доминирующей оси (гарантирует соприкосновение и отсутствие наложения),
        // вторая ось свободно следует за курсором.
        if let nearest = others.min(by: { a, b in
            hypot(raw.midX - a.midX, raw.midY - a.midY) < hypot(raw.midX - b.midX, raw.midY - b.midY)
        }) {
            let dx = raw.midX - nearest.midX
            let dy = raw.midY - nearest.midY
            if abs(dx) >= abs(dy) {
                raw.origin.x = dx >= 0 ? nearest.maxX : nearest.minX - raw.width
            } else {
                raw.origin.y = dy >= 0 ? nearest.maxY : nearest.minY - raw.height
            }
        }

        let dxMM = (raw.midX - dragStartLayout.midX) / layoutScale * sx
        let dyMM = -(raw.midY - dragStartLayout.midY) / layoutScale * sy
        offsets[info.hwKey] = CGPoint(x: dragStartOffset.x + dxMM, y: dragStartOffset.y + dyMM)
        onOffsetsChanged?(offsets)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragIndex = nil
        needsDisplay = true
    }
}
