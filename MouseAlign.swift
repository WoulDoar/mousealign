import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

setvbuf(stdout, nil, _IOLBF, 4096)

private enum Config {
    static let edgeSnapTolerance: CGFloat = 6.0
    static let warpInsetPoints: CGFloat = 4.0
    static let edgeTriggerMargin: CGFloat = 1.5
    static let minDeltaThreshold: Double = 0.5
    static let clampMinNorm: CGFloat = 0.002
    static let clampMaxNorm: CGFloat = 0.998
    static let fallbackDesktopPPI: CGFloat = 110.0
    static let fallbackRetinaPPI: CGFloat = 220.0
    static let mmPerInch: CGFloat = 25.4
    static let minValidSizeMM: CGFloat = 120.0
    static let maxValidSizeMM: CGFloat = 2500.0
    static let minValidPPI: CGFloat = 65.0
    static let maxValidPPI: CGFloat = 350.0
    static let aspectMismatchTolerance: CGFloat = 0.12
    static let anchorAlignTolerance: CGFloat = 2.0
    static let echoIgnoreSec: TimeInterval = 0.03
    static let reconfigDelaySec: TimeInterval = 0.35
    static let configPath = NSHomeDirectory() + "/.config/mousealign/displays.json"
}

struct DisplayOverride: Codable {
    var name: String?
    var widthMM: Double?
    var heightMM: Double?
    var offsetXMM: Double?
    var offsetYMM: Double?
}

struct DisplayInfo {
    let id: CGDirectDisplayID
    let hwKey: String
    let rotation: Int
    let bounds: CGRect
    let physWidthMM: CGFloat
    let physHeightMM: CGFloat
    let offsetXMM: CGFloat
    let offsetYMM: CGFloat
    let hasCustomOffsetX: Bool
    let hasCustomOffsetY: Bool
    let source: String
}

enum Edge { case left, right, up, down }

final class DisplayManager {
    static let shared = DisplayManager()
    private let logger = Logger(subsystem: "local.mousealign", category: "DisplayManager")
    private let lock = NSLock()
    private var displays: [DisplayInfo] = []
    let verbose = CommandLine.arguments.contains("--verbose")

    private init() {
        reloadDisplays()
        let cb: CGDisplayReconfigurationCallBack = { (_, flags, _) in
            if !flags.contains(.beginConfigurationFlag) {
                DispatchQueue.main.asyncAfter(deadline: .now() + Config.reconfigDelaySec) {
                    DisplayManager.shared.reloadDisplays()
                }
            }
        }
        CGDisplayRegisterReconfigurationCallback(cb, nil)
    }

    func loadOverrides() -> [String: DisplayOverride] {
        let url = URL(fileURLWithPath: Config.configPath)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: DisplayOverride].self, from: data) else { return [:] }
        return decoded
    }

    private func nativePixelSize(for id: CGDirectDisplayID, fallbackBounds: CGRect) -> CGSize {
        if let mode = CGDisplayCopyDisplayMode(id) {
            let pw = CGFloat(mode.pixelWidth), ph = CGFloat(mode.pixelHeight)
            if pw > 0 && ph > 0 { return CGSize(width: pw, height: ph) }
        }
        return fallbackBounds.size
    }

    func systemSize(id: CGDirectDisplayID, bounds: CGRect, rot: Int) -> (CGFloat, CGFloat) {
        let (w, h, _) = resolvePhysicalSize(id: id, bounds: bounds, rot: rot, override: nil)
        return (w, h)
    }

    private func resolvePhysicalSize(id: CGDirectDisplayID, bounds: CGRect, rot: Int, override: DisplayOverride?) -> (CGFloat, CGFloat, String) {
        let isPortrait = (rot == 90 || rot == 270)
        let nativePx = nativePixelSize(for: id, fallbackBounds: bounds)
        let natLong = max(nativePx.width, nativePx.height), natShort = min(nativePx.width, nativePx.height)

        if let ov = override, let ow = ov.widthMM, let oh = ov.heightMM, ow > 10, oh > 10 {
            return (CGFloat(isPortrait ? oh : ow), CGFloat(isPortrait ? ow : oh), "JSON")
        }

        let raw = CGDisplayScreenSize(id)
        var edidLong = max(raw.width, raw.height), edidShort = min(raw.width, raw.height)
        var edidValid = edidLong >= Config.minValidSizeMM && edidLong <= Config.maxValidSizeMM &&
                        edidShort >= Config.minValidSizeMM && edidShort <= Config.maxValidSizeMM

        if edidValid && natShort > 0 {
            let nativeAspect = natLong / natShort, edidAspect = edidLong / edidShort
            if abs(nativeAspect - edidAspect) / nativeAspect > Config.aspectMismatchTolerance {
                edidShort = edidLong / nativeAspect
            }
            let ppi = natLong / (edidLong / Config.mmPerInch)
            if ppi < Config.minValidPPI || ppi > Config.maxValidPPI { edidValid = false }
        }

        if edidValid {
            return (isPortrait ? edidShort : edidLong, isPortrait ? edidLong : edidShort, "EDID")
        }

        let isRetina = (nativePx.width / max(1, bounds.width)) >= 1.8
        let estPPI = isRetina ? Config.fallbackRetinaPPI : Config.fallbackDesktopPPI
        return ((nativePx.width / estPPI) * Config.mmPerInch, (nativePx.height / estPPI) * Config.mmPerInch, "Fallback")
    }

    func reloadDisplays() {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return }

        let overrides = loadOverrides()
        var list: [DisplayInfo] = []

        for id in ids {
            let b = CGDisplayBounds(id)
            guard b.width > 0, b.height > 0 else { continue }
            let hwKey = "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
            let rot = ((Int(round(CGDisplayRotation(id))) % 360) + 360) % 360
            let ov = overrides[hwKey]
            let (w, h, src) = resolvePhysicalSize(id: id, bounds: b, rot: rot, override: ov)

            list.append(DisplayInfo(
                id: id, hwKey: hwKey, rotation: rot, bounds: b,
                physWidthMM: w, physHeightMM: h,
                offsetXMM: CGFloat(ov?.offsetXMM ?? 0),
                offsetYMM: CGFloat(ov?.offsetYMM ?? 0),
                hasCustomOffsetX: ov?.offsetXMM != nil,
                hasCustomOffsetY: ov?.offsetYMM != nil,
                source: src
            ))
        }

        lock.lock(); displays = list; lock.unlock()
        if verbose {
            logger.info("Displays updated: \(list.count)")
            for d in list {
                print("[\(d.hwKey)] id=\(d.id) rot=\(d.rotation)° bounds=\(d.bounds) phys=\(String(format: "%.1f", d.physWidthMM))x\(String(format: "%.1f", d.physHeightMM))мм off=(\(d.offsetXMM),\(d.offsetYMM)) [\(d.source)]")
            }
        }
    }

    func snapshot() -> [DisplayInfo] { lock.lock(); defer { lock.unlock() }; return displays }
}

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

func displayNames() -> [CGDirectDisplayID: String] {
    var result: [CGDirectDisplayID: String] = [:]
    for screen in NSScreen.screens {
        if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let id = CGDirectDisplayID(num.uint32Value)
            result[id] = screen.localizedName
        }
    }
    return result
}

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

final class SettingsCard: NSView {
    var onReset: (() -> Void)?

    init(title: String, symbol: String, content: NSStackView) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.95, alpha: 1).cgColor

        let icon = NSView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 7
        icon.layer?.backgroundColor = NSColor(calibratedWhite: 0.62, alpha: 1).cgColor
        let iconView = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = .white
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        icon.addSubview(iconView)

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        let reset = NSButton()
        reset.translatesAutoresizingMaskIntoConstraints = false
        reset.isBordered = false
        reset.bezelStyle = .inline
        reset.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: "Сбросить")
        reset.contentTintColor = .secondaryLabelColor
        reset.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        reset.target = self
        reset.action = #selector(resetTapped)
        reset.toolTip = "Восстановить значения из системы"

        content.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView(views: [icon, label])
        header.orientation = .horizontal
        header.spacing = 10
        header.translatesAutoresizingMaskIntoConstraints = false
        header.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 10, right: 12)

        addSubview(header)
        addSubview(reset)
        addSubview(content)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 28),
            icon.heightAnchor.constraint(equalToConstant: 28),
            iconView.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: reset.leadingAnchor, constant: -8),
            header.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            reset.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            reset.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: header.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func resetTapped() { onReset?() }
}

final class SettingsWindowController: NSWindowController {
    private var canvas: ArrangementView!
    private var fields: [String: (w: NSTextField, h: NSTextField, ox: NSTextField, oy: NSTextField)] = [:]
    private var infos: [DisplayInfo] = []
    private var offsets: [String: CGPoint] = [:]

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "MouseAlign — расстановка экранов"
        window.backgroundColor = NSColor.windowBackgroundColor
        window.center()
        self.init(window: window)
        buildUI()
    }

    private func makeField(_ value: String) -> NSTextField {
        let f = NSTextField(string: value)
        f.translatesAutoresizingMaskIntoConstraints = false
        f.widthAnchor.constraint(equalToConstant: 90).isActive = true
        return f
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        return l
    }

    private func buildUI() {
        guard let window else { return }
        infos = DisplayManager.shared.snapshot()
        let overrides = DisplayManager.shared.loadOverrides()
        for info in infos {
            let ov = overrides[info.hwKey]
            offsets[info.hwKey] = CGPoint(x: CGFloat(ov?.offsetXMM ?? 0), y: CGFloat(ov?.offsetYMM ?? 0))
        }

        canvas = ArrangementView(frame: .zero)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.infos = infos
        canvas.offsets = offsets
        canvas.needsNormalize = true
        canvas.onOffsetsChanged = { [weak self] offsets in
            self?.offsets = offsets
            self?.syncOffsetFields()
        }

        let side = NSStackView()
        side.orientation = .vertical
        side.alignment = .leading
        side.spacing = 10
        side.translatesAutoresizingMaskIntoConstraints = false
        side.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

        for info in infos {
            let ov = overrides[info.hwKey]
            let w = makeField(ov?.widthMM.map { String(format: "%.1f", $0) } ?? String(format: "%.1f", info.physWidthMM))
            let h = makeField(ov?.heightMM.map { String(format: "%.1f", $0) } ?? String(format: "%.1f", info.physHeightMM))
            let ox = makeField(ov?.offsetXMM.map { String(format: "%.1f", $0) } ?? "0.0")
            let oy = makeField(ov?.offsetYMM.map { String(format: "%.1f", $0) } ?? "0.0")
            fields[info.hwKey] = (w, h, ox, oy)

            let rows = NSStackView()
            rows.orientation = .vertical
            rows.spacing = 0
            rows.alignment = .leading
            rows.translatesAutoresizingMaskIntoConstraints = false
            let items: [(String, NSTextField)] = [("Ширина, мм", w), ("Высота, мм", h), ("Смещ. X, мм", ox), ("Смещ. Y, мм", oy)]
            for (i, item) in items.enumerated() {
                if i > 0 {
                    let sep = NSBox()
                    sep.boxType = .separator
                    sep.translatesAutoresizingMaskIntoConstraints = false
                    rows.addArrangedSubview(sep)
                    sep.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                }
                let row = NSStackView(views: [makeLabel(item.0), item.1])
                row.orientation = .horizontal
                row.spacing = 8
                row.translatesAutoresizingMaskIntoConstraints = false
                row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
                row.heightAnchor.constraint(equalToConstant: 36).isActive = true
                rows.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                item.1.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12).isActive = true
            }

            let names = displayNames()
            let title = names[info.id] ?? info.hwKey
            let card = SettingsCard(title: title, symbol: "display", content: rows)
            card.onReset = { [weak self] in
                guard let self, let f = self.fields[info.hwKey] else { return }
                let (sw, sh) = DisplayManager.shared.systemSize(id: info.id, bounds: info.bounds, rot: info.rotation)
                f.w.stringValue = String(format: "%.1f", sw)
                f.h.stringValue = String(format: "%.1f", sh)
                f.ox.stringValue = "0.0"
                f.oy.stringValue = "0.0"
                self.offsets[info.hwKey] = .zero
                self.canvas.offsets = self.offsets
                self.canvas.needsDisplay = true
            }
            side.addArrangedSubview(card)
        }

        let save = NSButton(title: "Сохранить", target: self, action: #selector(save))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        save.translatesAutoresizingMaskIntoConstraints = false

        let bottomBar = NSView()
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(separator)
        bottomBar.addSubview(save)

        let panel = NSView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        let doc = NSView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(side)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            side.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            side.topAnchor.constraint(equalTo: doc.topAnchor),
            side.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor),
        ])
        scroll.documentView = doc
        let docHeight = doc.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
        docHeight.priority = .defaultHigh
        docHeight.isActive = true
        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        panel.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: panel.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
        ])
        for card in side.arrangedSubviews {
            card.widthAnchor.constraint(equalTo: doc.widthAnchor, constant: -32).isActive = true
        }

        let content = window.contentView!
        content.addSubview(canvas)
        content.addSubview(panel)
        content.addSubview(bottomBar)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.topAnchor.constraint(equalTo: content.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            canvas.widthAnchor.constraint(greaterThanOrEqualToConstant: 400),
            panel.leadingAnchor.constraint(equalTo: canvas.trailingAnchor),
            panel.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            panel.topAnchor.constraint(equalTo: content.topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            panel.widthAnchor.constraint(equalToConstant: 300),
            bottomBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 48),
            separator.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            separator.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            save.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -16),
            save.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
        ])
    }

    private func syncOffsetFields() {
        for info in infos {
            guard let f = fields[info.hwKey], let off = offsets[info.hwKey] else { continue }
            f.ox.stringValue = String(format: "%.1f", off.x)
            f.oy.stringValue = String(format: "%.1f", off.y)
        }
    }

    @objc private func save() {
        var overrides: [String: DisplayOverride] = [:]
        for info in infos {
            guard let f = fields[info.hwKey] else { continue }
            overrides[info.hwKey] = DisplayOverride(
                name: info.hwKey,
                widthMM: Double(f.w.stringValue),
                heightMM: Double(f.h.stringValue),
                offsetXMM: Double(f.ox.stringValue),
                offsetYMM: Double(f.oy.stringValue))
        }
        let dir = (Config.configPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(overrides) {
            try? data.write(to: URL(fileURLWithPath: Config.configPath))
        }
        DisplayManager.shared.reloadDisplays()
        infos = DisplayManager.shared.snapshot()
        canvas.infos = infos
        canvas.needsNormalize = true
        canvas.needsDisplay = true
    }
}

// Menu bar icon mirroring the app icon: two monitor edges ][ (left thin, right thick) with a cursor centered.
func makeMenuBarIcon(scale: CGFloat = 1) -> NSImage {
    let w: CGFloat = 24, h: CGFloat = 18
    let image = NSImage(size: NSSize(width: w * scale, height: h * scale), flipped: true) { _ in
        NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
        NSColor.black.setFill()
        NSBezierPath(roundedRect: NSRect(x: 3.975, y: 2.0, width: 0.65, height: 14.0), xRadius: 0.325, yRadius: 0.325).fill()
        NSBezierPath(roundedRect: NSRect(x: 17.5, y: 1.0, width: 2.5, height: 16.0), xRadius: 1.25, yRadius: 1.25).fill()
        let s: CGFloat = 0.55
        let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, 16.9), (4.5, 12.8), (7.4, 19.3), (10.4, 18.0), (7.5, 11.6), (13.6, 11.6)]
        let ox = 12 - 13.6 * s / 2, oy = 9 - 19.3 * s / 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: ox, y: oy))
        for p in pts.dropFirst() { path.line(to: NSPoint(x: ox + p.0 * s, y: oy + p.1 * s)) }
        path.close()
        path.fill()
        return true
    }
    image.isTemplate = true
    return image
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var settings: SettingsWindowController?
    private let statusMenu = NSMenu()
    private var permissionItem: NSMenuItem!
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = makeMenuBarIcon()
        }
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        permissionItem = statusMenu.addItem(withTitle: "Запросить права…", action: #selector(requestPermission), keyEquivalent: "")
        permissionItem.target = self
        statusMenu.addItem(withTitle: "Настройки…", action: #selector(openSettings), keyEquivalent: ",").target = self
        statusMenu.addItem(withTitle: "Выход", action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = statusMenu
        refreshPermissionState()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.refreshPermissionState()
        }
        startWhenTrusted()
        if CommandLine.arguments.contains("--settings") { openSettings() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshPermissionState()
    }

    private func refreshPermissionState() {
        let present = statusMenu.index(of: permissionItem) != -1
        if AXIsProcessTrusted() {
            if present { statusMenu.removeItem(permissionItem) }
        } else {
            if !present { statusMenu.insertItem(permissionItem, at: 0) }
        }
    }

    @objc func requestPermission() {
        let modern = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
        let legacy = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        if let modern, NSWorkspace.shared.open(modern) { return }
        if let legacy { NSWorkspace.shared.open(legacy) }
    }

    @objc func openSettings() {
        if settings == nil { settings = SettingsWindowController() }
        NSApp.activate(ignoringOtherApps: true)
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func quit() { NSApp.terminate(nil) }
}

CGAssociateMouseAndMouseCursorPosition(1)
if let src = CGEventSource(stateID: .combinedSessionState) {
    src.localEventsSuppressionInterval = 0
}
let controller = EventController()
let mask = (1 << CGEventType.mouseMoved.rawValue) |
    (1 << CGEventType.leftMouseDragged.rawValue) |
    (1 << CGEventType.rightMouseDragged.rawValue) |
    (1 << CGEventType.otherMouseDragged.rawValue)
let refcon = Unmanaged.passUnretained(controller).toOpaque()

func createTap() -> CFMachPort? {
    CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: CGEventMask(mask),
        callback: { (_, type, ev, ptr) in
            guard let ptr = ptr else { return Unmanaged.passUnretained(ev) }
            let controller = Unmanaged<EventController>.fromOpaque(ptr).takeUnretainedValue()
            return controller.handle(type, ev)
        },
        userInfo: refcon
    )
}

func startWhenTrusted(attempt: Int = 0) {
    if !AXIsProcessTrusted() {
        if attempt == 0 {
            fputs("MouseAlign: запрошены права Универсального доступа...\n", stderr)
            let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { startWhenTrusted(attempt: attempt + 1) }
        return
    }
    guard let tap = createTap() else {
        if attempt % 5 == 0 {
            fputs("MouseAlign: CGEventTap не создаётся, повторная попытка...\n", stderr)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { startWhenTrusted(attempt: attempt + 1) }
        return
    }
    controller.setTap(tap)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    fputs("MouseAlign: активен. Нажмите Ctrl+C для остановки.\n", stderr)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.run()