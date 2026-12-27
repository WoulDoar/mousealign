import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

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
