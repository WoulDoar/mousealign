import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

final class ArrangementView: NSView {
    var infos: [DisplayInfo] = []
    var offsets: [String: CGPoint] = [:]
    var sizes: [String: CGSize] = [:]
    var onOffsetsChanged: (([String: CGPoint]) -> Void)?
    var onSizesChanged: (([String: CGSize]) -> Void)?

    private enum DragMode { case move, resizeLeft, resizeRight, resizeTop, resizeBottom }

    private var dragMode: DragMode?
    private var dragIndex: Int?
    private var dragStartMouse: CGPoint = .zero
    private var dragStartOffset: CGPoint = .zero
    private var dragStartLayout: CGRect = .zero
    private var dragStartSizeMM: CGSize = .zero
    private var lastLayout: [CGRect] = []
    private var layoutScale: CGFloat = 1
    private var names: [CGDirectDisplayID: String]?
    var needsNormalize = false

    private let edgeBand: CGFloat = 10
    private let minSizeMM: CGFloat = 100
    
    // For visual highlighting of resize zones
    private var hoveredEdge: Edge?
    private var isResizing: Bool = false

    private func physSize(for info: DisplayInfo) -> CGSize {
        let s = sizes[info.hwKey]
        return CGSize(width: s?.width ?? info.physWidthMM, height: s?.height ?? info.physHeightMM)
    }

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

    private func snapGap(_ raw: CGRect, others: [CGRect]) -> CGRect {
        var r = raw
        let snapDist: CGFloat = 40
        for _ in 0..<8 {
            var moved = false
            for q in others {
                let gapX = max(r.minX - q.maxX, q.minX - r.maxX)
                let gapY = max(r.minY - q.maxY, q.minY - r.maxY)
                let overlapX = min(r.maxX, q.maxX) - max(r.minX, q.minX)
                let overlapY = min(r.maxY, q.maxY) - max(r.minY, q.minY)
                guard overlapX > 0.5, overlapY > 0.5 else { continue }
                if abs(gapX) <= snapDist {
                    r.origin.x = r.midX < q.midX ? q.maxX - r.width : q.minX
                    moved = true
                }
                if abs(gapY) <= snapDist {
                    r.origin.y = r.midY < q.midY ? q.maxY - r.height : q.minY
                    moved = true
                }
            }
            if !moved { break }
        }
        return r
    }

    private func normalize() {
        lastLayout = viewRects()
        guard lastLayout.count > 1 else { return }
        for i in lastLayout.indices {
            let others = lastLayout.enumerated().filter { $0.offset != i }.map { $0.element }
            let fixed = constrain(lastLayout[i], others: others)
            let info = infos[i]
            let dxMM = (fixed.midX - lastLayout[i].midX) / layoutScale
            let dyMM = -(fixed.midY - lastLayout[i].midY) / layoutScale
            if abs(dxMM) > 0.01 || abs(dyMM) > 0.01 {
                var off = offsets[info.hwKey] ?? .zero
                off.x += dxMM
                off.y += dyMM
                offsets[info.hwKey] = off
            }
        }
        onOffsetsChanged?(offsets)
        lastLayout = viewRects()
    }

    private func scale(for info: DisplayInfo) -> (CGFloat, CGFloat) {
        let s = physSize(for: info)
        return (s.width / max(1, info.bounds.width), s.height / max(1, info.bounds.height))
    }

    private func viewRects() -> [CGRect] {
        let qr = rawRects()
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

    private func edgeMode(_ p: CGPoint, in r: CGRect) -> DragMode? {
        let nearLeft = abs(p.x - r.minX) <= edgeBand
        let nearRight = abs(p.x - r.maxX) <= edgeBand
        let nearTop = abs(p.y - r.maxY) <= edgeBand
        let nearBottom = abs(p.y - r.minY) <= edgeBand
        if nearLeft && nearTop { return .resizeTop }
        if nearRight && nearTop { return .resizeTop }
        if nearLeft && nearBottom { return .resizeBottom }
        if nearRight && nearBottom { return .resizeBottom }
        if nearLeft { return .resizeLeft }
        if nearRight { return .resizeRight }
        if nearTop { return .resizeTop }
        if nearBottom { return .resizeBottom }
        return nil
    }

    // Единый источник зон ресайза: полосы пересекают границу, углы принадлежат
    // верх/низ (тот же приоритет, что в edgeMode).
    private func resizeZones(for r: CGRect) -> [(Edge, CGRect)] {
        let b = edgeBand
        return [
            (.up, CGRect(x: r.minX - b, y: r.maxY - b, width: r.width + 2 * b, height: 2 * b)),
            (.down, CGRect(x: r.minX - b, y: r.minY - b, width: r.width + 2 * b, height: 2 * b)),
            (.left, CGRect(x: r.minX - b, y: r.minY + b, width: 2 * b, height: max(0, r.height - 2 * b))),
            (.right, CGRect(x: r.maxX - b, y: r.minY + b, width: 2 * b, height: max(0, r.height - 2 * b))),
        ]
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.13, alpha: 1).setFill()
        bounds.fill()
        lastLayout = viewRects()
        if needsNormalize {
            needsNormalize = false
            normalize()
            lastLayout = viewRects()
        }
        window?.invalidateCursorRects(for: self)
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
        for (i, r) in lastLayout.enumerated() {
            let expanded = r.insetBy(dx: -edgeBand, dy: -edgeBand)
            guard expanded.contains(p) else { continue }
            let mode = edgeMode(p, in: r)
            if mode == nil && !r.contains(p) { continue }
            
            dragIndex = i
            dragStartMouse = p
            dragStartOffset = offsets[infos[i].hwKey] ?? .zero
            dragStartLayout = r
            dragStartSizeMM = physSize(for: infos[i])
            dragMode = mode ?? .move
            isResizing = (mode != nil)
            needsDisplay = true
            return
        }
    }



    override func mouseDragged(with event: NSEvent) {
        guard let i = dragIndex, let mode = dragMode else { return }
        let p = convert(event.locationInWindow, from: nil)
        let info = infos[i]

        switch mode {
        case .move:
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

            let dxMM = (raw.midX - dragStartLayout.midX) / layoutScale
            let dyMM = -(raw.midY - dragStartLayout.midY) / layoutScale
            offsets[info.hwKey] = CGPoint(x: dragStartOffset.x + dxMM, y: dragStartOffset.y + dyMM)
            onOffsetsChanged?(offsets)

        case .resizeLeft, .resizeRight, .resizeTop, .resizeBottom:
            let dxMM = (p.x - dragStartMouse.x) / layoutScale
            let dyMM = -(p.y - dragStartMouse.y) / layoutScale
            var w = dragStartSizeMM.width
            var h = dragStartSizeMM.height
            var offX = dragStartOffset.x
            var offY = dragStartOffset.y
            switch mode {
            case .resizeLeft:
                w = max(minSizeMM, dragStartSizeMM.width - dxMM)
                offX = dragStartOffset.x + (dragStartSizeMM.width - w)
            case .resizeRight:
                w = max(minSizeMM, dragStartSizeMM.width + dxMM)
            case .resizeTop:
                h = max(minSizeMM, dragStartSizeMM.height - dyMM)
                offY = dragStartOffset.y + (dragStartSizeMM.height - h)
            case .resizeBottom:
                h = max(minSizeMM, dragStartSizeMM.height + dyMM)
            case .move:
                break
            }
            sizes[info.hwKey] = CGSize(width: w, height: h)
            offsets[info.hwKey] = CGPoint(x: offX, y: offY)
            onSizesChanged?(sizes)
            onOffsetsChanged?(offsets)
            anchorFixedEdge(i, mode: mode)
        }
        needsDisplay = true
    }

    private func anchorFixedEdge(_ i: Int, mode: DragMode) {
        let raw = rawRects()
        guard raw.count > 1 else { return }
        let others = raw.enumerated().filter { $0.offset != i }.map { $0.element }
        let info = infos[i]
        var off = offsets[info.hwKey] ?? .zero
        switch mode {
        case .resizeLeft:
            guard let nearest = others.filter({ $0.maxX <= raw[i].minX + 1 }).max(by: { $0.maxX < $1.maxX }) else { return }
            off.x = nearest.maxX - raw[i].width
        case .resizeRight:
            guard let nearest = others.filter({ $0.minX >= raw[i].maxX - 1 }).min(by: { $0.minX < $1.minX }) else { return }
            off.x = nearest.minX
        case .resizeTop:
            guard let nearest = others.filter({ $0.minY >= raw[i].maxY - 1 }).min(by: { $0.minY < $1.minY }) else { return }
            off.y = nearest.minY - raw[i].height
        case .resizeBottom:
            guard let nearest = others.filter({ $0.maxY <= raw[i].minY + 1 }).max(by: { $0.maxY < $1.maxY }) else { return }
            off.y = nearest.maxY
        case .move:
            break
        }
        offsets[info.hwKey] = off
        onOffsetsChanged?(offsets)
    }

    // Единая модель геометрии: layoutRect с локальными смещениями/размерами -> мм.
    // Отсюда рисуются плитки, зоны ресайза и считаются триггеры перехода.
    private func rawRects() -> [CGRect] {
        infos.map { info -> CGRect in
            let off = offsets[info.hwKey] ?? .zero
            let s = physSize(for: info)
            let local = DisplayInfo(id: info.id, hwKey: info.hwKey, rotation: info.rotation, bounds: info.bounds,
                                    physWidthMM: s.width, physHeightMM: s.height,
                                    offsetXMM: off.x, offsetYMM: off.y,
                                    hasCustomOffsetX: true, hasCustomOffsetY: true, source: info.source)
            let b = layoutRect(local, offX: off.x, offY: off.y)
            let sx = s.width / max(1, info.bounds.width)
            let sy = s.height / max(1, info.bounds.height)
            return CGRect(x: b.minX * sx, y: b.minY * sy, width: b.width * sx, height: b.height * sy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragMode = nil
        dragIndex = nil
        isResizing = false
        needsNormalize = true
        needsDisplay = true
    }

    override func resetCursorRects() {
        for r in lastLayout {
            addCursorRect(r.insetBy(dx: -edgeBand, dy: -edgeBand), cursor: .openHand)
            for (edge, zone) in resizeZones(for: r) {
                addCursorRect(zone, cursor: edge == .left || edge == .right ? .resizeLeftRight : .resizeUpDown)
            }
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for r in lastLayout where r.insetBy(dx: -edgeBand, dy: -edgeBand).contains(p) {
            if let mode = edgeMode(p, in: r) {
                switch mode {
                case .resizeLeft, .resizeRight: NSCursor.resizeLeftRight.set()
                case .resizeTop, .resizeBottom: NSCursor.resizeUpDown.set()
                case .move: NSCursor.openHand.set()
                }
                return
            }
        }
        super.cursorUpdate(with: event)
    }
}