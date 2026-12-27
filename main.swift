import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log


setvbuf(stdout, nil, _IOLBF, 4096)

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