import CoreGraphics
import Foundation
let owner = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "GitHub Monitor"
guard let list = CGWindowListCopyWindowInfo(
    [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
else { exit(1) }
for w in list {
    guard (w[kCGWindowOwnerName as String] as? String) == owner else { continue }
    let id = w[kCGWindowNumber as String] as? Int ?? 0
    let name = w[kCGWindowName as String] as? String ?? ""
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let x = b["X"] as? Double ?? 0, y = b["Y"] as? Double ?? 0
    let width = b["Width"] as? Double ?? 0, height = b["Height"] as? Double ?? 0
    print("\(id)\t\(layer)\t\(Int(x)),\(Int(y)) \(Int(width))x\(Int(height))\t\(name)")
}
