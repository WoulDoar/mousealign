import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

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
