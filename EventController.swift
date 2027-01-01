import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

// Единая модель геометрии: границы экрана в точках с учётом смещений.
// От неё происходят рендер канваса, зоны ресайза и триггеры перехода курсора.
func layoutRect(_ d: DisplayInfo, offX: CGFloat, offY: CGFloat) -> CGRect {
    let sx = d.physWidthMM / max(1, d.bounds.width)
    let sy = d.physHeightMM / max(1, d.bounds.height)
    return CGRect(x: d.bounds.minX + offX / sx,
                  y: d.bounds.minY + offY / sy,
                  width: d.bounds.width, height: d.bounds.height)
}

func adjBounds(_ d: DisplayInfo) -> CGRect {
    layoutRect(d, offX: d.offsetXMM, offY: d.offsetYMM)
}

func findDisplay(_ pt: CGPoint, _ list: [DisplayInfo]) -> DisplayInfo? {
    list.first { adjBounds($0).contains(pt) } ?? list.first {
        let b = adjBounds($0)
        return pt.x >= b.minX && pt.x <= b.maxX && pt.y >= b.minY && pt.y <= b.maxY
    }
}

func distToRange(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { v < a ? a - v : (v > b ? v - b : 0) }

func findNeighbor(_ src: DisplayInfo, _ dir: Edge, _ cur: CGPoint, _ list: [DisplayInfo]) -> DisplayInfo? {
    let tol = Config.edgeSnapTolerance
    let sb = adjBounds(src)
    let cands = list.filter { $0.id != src.id }.filter { d in
        let b = adjBounds(d)
        switch dir {
        case .right: return abs(b.minX - sb.maxX) <= tol
        case .left:  return abs(b.maxX - sb.minX) <= tol
        case .down:  return abs(b.minY - sb.maxY) <= tol
        case .up:    return abs(b.maxY - sb.minY) <= tol
        }
    }
    return cands.min { a, b in
        let ab = adjBounds(a), bb = adjBounds(b)
        if dir == .left || dir == .right {
            let da = distToRange(cur.y, ab.minY, ab.maxY), db = distToRange(cur.y, bb.minY, bb.maxY)
            return da != db ? da < db : abs(cur.y - ab.midY) < abs(cur.y - bb.midY)
        } else {
            let da = distToRange(cur.x, ab.minX, ab.maxX), db = distToRange(cur.x, bb.minX, bb.maxX)
            return da != db ? da < db : abs(cur.x - ab.midX) < abs(cur.x - bb.midX)
        }
    }
}

func mapFromTopLeft(_ pos: CGFloat, src: DisplayInfo, dst: DisplayInfo, vertical: Bool) -> CGFloat {
    let sb = adjBounds(src), db = adjBounds(dst)
    let s0 = vertical ? sb.minY : sb.minX
    let sL = vertical ? sb.height : sb.width
    let sMM = vertical ? src.physHeightMM : src.physWidthMM
    let d0 = vertical ? db.minY : db.minX
    let dL = vertical ? db.height : db.width
    let dMM = vertical ? dst.physHeightMM : dst.physWidthMM

    // Позиция от верхнего/левого края исходного монитора в мм
    let posInSrcMM = ((pos - s0) / sL) * sMM

    // Смещение между (0,0) двух мониторов в мм; масштаб берётся у верхнего
    // монитора — прямое и обратное отображение остаются точными инверсиями.
    let sScale = sMM / sL, dScale = dMM / dL
    let refScale = s0 <= d0 ? sScale : dScale
    let shiftMM = (s0 - d0) * refScale

    let targetMM = posInSrcMM + shiftMM
    let dNorm = max(Config.clampMinNorm, min(Config.clampMaxNorm, targetMM / dMM))
    return d0 + dNorm * dL
}

func computeTarget(_ src: DisplayInfo, _ dst: DisplayInfo, _ dir: Edge, _ pos: CGPoint) -> CGPoint {
    let inset = Config.warpInsetPoints
    let db = adjBounds(dst)
    if dir == .right || dir == .left {
        let y = mapFromTopLeft(pos.y, src: src, dst: dst, vertical: true)
        return CGPoint(x: dir == .right ? db.minX + inset : db.maxX - inset, y: y)
    } else {
        let x = mapFromTopLeft(pos.x, src: src, dst: dst, vertical: false)
        return CGPoint(x: x, y: dir == .down ? db.minY + inset : db.maxY - inset)
    }
}
final class EventController {
    private let mgr = DisplayManager.shared
    private var stableID: CGDirectDisplayID?
    private var stableLoc: CGPoint?
    private var ignoreUntil: TimeInterval = 0
    private var tapRef: CFMachPort?

    func setTap(_ tap: CFMachPort) { tapRef = tap }

    func handle(_ type: CGEventType, _ ev: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tapRef { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(ev)
        }

        let now = ProcessInfo.processInfo.systemUptime
        if now < ignoreUntil {
            return Unmanaged.passUnretained(ev)
        }

        let loc = ev.location
        let list = mgr.snapshot()
        guard list.count >= 2, let cur = findDisplay(loc, list) else {
            stableID = nil; stableLoc = nil
            return Unmanaged.passUnretained(ev)
        }
        if let pID = stableID, let pLoc = stableLoc, pID != cur.id, let prev = list.first(where: { $0.id == pID }) {
            let tol = Config.edgeSnapTolerance
            let cb = adjBounds(cur), pb = adjBounds(prev)
            let dir: Edge = cb.minX >= pb.maxX - tol ? .right :
                (cb.maxX <= pb.minX + tol ? .left :
                    (cb.minY >= pb.maxY - tol ? .down : .up))
            let ddx = ev.getDoubleValueField(.mouseEventDeltaX)
            let ddy = ev.getDoubleValueField(.mouseEventDeltaY)
            let consistent: Bool
            switch dir {
            case .right: consistent = ddx > 0
            case .left:  consistent = ddx < 0
            case .down:  consistent = ddy > 0
            case .up:    consistent = ddy < 0
            }
            if consistent {
                let pt = computeTarget(prev, cur, dir, pLoc)
                scheduleWarp(to: pt, newID: cur.id, now: now)
                if mgr.verbose { print("NATIVE: (pLoc) -> (pt)") }
                return Unmanaged.passUnretained(ev)
            }
            stableID = cur.id; stableLoc = loc
            return Unmanaged.passUnretained(ev)
        }
        let dx = ev.getDoubleValueField(.mouseEventDeltaX)
        let dy = ev.getDoubleValueField(.mouseEventDeltaY)
        let m = Config.edgeTriggerMargin, t = Config.minDeltaThreshold
        let cb = adjBounds(cur)
        var dir: Edge?
        if loc.x >= cb.maxX - m && dx > t { dir = .right }
        else if loc.x <= cb.minX + m && dx < -t { dir = .left }
        else if loc.y >= cb.maxY - m && dy > t { dir = .down }
        else if loc.y <= cb.minY + m && dy < -t { dir = .up }
        if let d = dir, let nb = findNeighbor(cur, d, loc, list) {
            let pt = computeTarget(cur, nb, d, loc)
            scheduleWarp(to: pt, newID: nb.id, now: now)
            if mgr.verbose { print("STEP: (loc) -> (pt)") }
            return Unmanaged.passUnretained(ev)
        }
        stableID = cur.id; stableLoc = loc
        return Unmanaged.passUnretained(ev)
    }

    private func scheduleWarp(to pt: CGPoint, newID: CGDirectDisplayID, now: TimeInterval) {
        ignoreUntil = now + Config.echoIgnoreSec
        stableID = newID
        stableLoc = pt
        DispatchQueue.global().async {
            CGWarpMouseCursorPosition(pt)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }
}
