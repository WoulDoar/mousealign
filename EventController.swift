import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

func findDisplay(_ pt: CGPoint, _ list: [DisplayInfo]) -> DisplayInfo? {
    list.first { $0.bounds.contains(pt) } ?? list.first {
        pt.x >= $0.bounds.minX && pt.x <= $0.bounds.maxX && pt.y >= $0.bounds.minY && pt.y <= $0.bounds.maxY
    }
}

func distToRange(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { v < a ? a - v : (v > b ? v - b : 0) }

func findNeighbor(_ src: DisplayInfo, _ dir: Edge, _ cur: CGPoint, _ list: [DisplayInfo]) -> DisplayInfo? {
    let tol = Config.edgeSnapTolerance
    let cands = list.filter { $0.id != src.id }.filter { d in
        switch dir {
        case .right: return abs(d.bounds.minX - src.bounds.maxX) <= tol
        case .left:  return abs(d.bounds.maxX - src.bounds.minX) <= tol
        case .down:  return abs(d.bounds.minY - src.bounds.maxY) <= tol
        case .up:    return abs(d.bounds.maxY - src.bounds.minY) <= tol
        }
    }
    return cands.min { a, b in
        if dir == .left || dir == .right {
            let da = distToRange(cur.y, a.bounds.minY, a.bounds.maxY), db = distToRange(cur.y, b.bounds.minY, b.bounds.maxY)
            return da != db ? da < db : abs(cur.y - a.bounds.midY) < abs(cur.y - b.bounds.midY)
        } else {
            let da = distToRange(cur.x, a.bounds.minX, a.bounds.maxX), db = distToRange(cur.x, b.bounds.minX, b.bounds.maxX)
            return da != db ? da < db : abs(cur.x - a.bounds.midX) < abs(cur.x - b.bounds.midX)
        }
    }
}

func mapFromTopLeft(_ pos: CGFloat, src: DisplayInfo, dst: DisplayInfo, vertical: Bool) -> CGFloat {
    let s0 = vertical ? src.bounds.minY : src.bounds.minX
    let sL = vertical ? src.bounds.height : src.bounds.width
    let sMM = vertical ? src.physHeightMM : src.physWidthMM
    let sOff = vertical ? src.offsetYMM : src.offsetXMM
    let hasCustom = vertical ? (src.hasCustomOffsetY || dst.hasCustomOffsetY) : (src.hasCustomOffsetX || dst.hasCustomOffsetX)

    let d0 = vertical ? dst.bounds.minY : dst.bounds.minX
    let dL = vertical ? dst.bounds.height : dst.bounds.width
    let dMM = vertical ? dst.physHeightMM : dst.physWidthMM
    let dOff = vertical ? dst.offsetYMM : dst.offsetXMM

    // Позиция от верхнего/левого края исходного монитора в мм
    let posInSrcMM = ((pos - s0) / sL) * sMM

    // Смещение между (0,0) двух мониторов:
    // если задан offset в JSON — используем его, иначе берём сдвиг из Системных настроек macOS.
    // Масштаб для межэкранного смещения берётся у верхнего монитора — это делает
    // прямое и обратное отображение точными инверсиями (без дрейфа при повторных переходах).
    let sScale = sMM / sL, dScale = dMM / dL
    let refScale = s0 <= d0 ? sScale : dScale
    let systemShiftMM = (s0 - d0) * refScale
    let shiftMM = hasCustom ? (sOff - dOff) : systemShiftMM

    let targetMM = posInSrcMM + shiftMM
    let dNorm = max(Config.clampMinNorm, min(Config.clampMaxNorm, targetMM / dMM))
    return d0 + dNorm * dL
}

func computeTarget(_ src: DisplayInfo, _ dst: DisplayInfo, _ dir: Edge, _ pos: CGPoint) -> CGPoint {
    let inset = Config.warpInsetPoints
    if dir == .right || dir == .left {
        let y = mapFromTopLeft(pos.y, src: src, dst: dst, vertical: true)
        return CGPoint(x: dir == .right ? dst.bounds.minX + inset : dst.bounds.maxX - inset, y: y)
    } else {
        let x = mapFromTopLeft(pos.x, src: src, dst: dst, vertical: false)
        return CGPoint(x: x, y: dir == .down ? dst.bounds.minY + inset : dst.bounds.maxY - inset)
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
            let dir: Edge = cur.bounds.minX >= prev.bounds.maxX - tol ? .right :
                (cur.bounds.maxX <= prev.bounds.minX + tol ? .left :
                    (cur.bounds.minY >= prev.bounds.maxY - tol ? .down : .up))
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
        var dir: Edge?
        if loc.x >= cur.bounds.maxX - m && dx > t { dir = .right }
        else if loc.x <= cur.bounds.minX + m && dx < -t { dir = .left }
        else if loc.y >= cur.bounds.maxY - m && dy > t { dir = .down }
        else if loc.y <= cur.bounds.minY + m && dy < -t { dir = .up }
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
