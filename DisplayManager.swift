import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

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
            return (ow, oh, "JSON")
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
            if isPortrait {
                return (edidShort, edidLong, "EDID")
            } else {
                return (edidLong, edidShort, "EDID")
            }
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
