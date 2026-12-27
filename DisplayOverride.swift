import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

struct DisplayOverride: Codable {
    var name: String?
    var widthMM: Double?
    var heightMM: Double?
    var offsetXMM: Double?
    var offsetYMM: Double?
}
