import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

enum Config {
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
