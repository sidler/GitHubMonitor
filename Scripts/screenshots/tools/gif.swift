// gif.swift <out.gif> <WxH> <#bgHex> <seconds> <frame.png> ...
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
let a = CommandLine.arguments
guard a.count >= 6 else { exit(1) }
let out = URL(fileURLWithPath: a[1])
let dims = a[2].split(separator: "x").compactMap { Int($0) }
guard dims.count == 2 else { exit(1) }
let (W, H) = (dims[0], dims[1])
let hex = a[3].hasPrefix("#") ? String(a[3].dropFirst()) : a[3]
let rgb = Int(hex, radix: 16) ?? 0
let bg = CGColor(red: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255,
                 blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
let delay = Double(a[4]) ?? 1.9
let frames = Array(a.dropFirst(5))
let margin: CGFloat = 26, radius: CGFloat = 8
let space = CGSize(width: CGFloat(W) - margin * 2, height: CGFloat(H) - margin * 2)
func compose(_ path: String) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
          let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    ctx.setFillColor(bg)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let size = CGSize(width: img.width, height: img.height)
    let scale = min(space.width / size.width, space.height / size.height, 1)
    let w = size.width * scale, h = size.height * scale
    let rect = CGRect(x: (CGFloat(W) - w) / 2, y: (CGFloat(H) - h) / 2, width: w, height: h)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(img, in: rect)
    ctx.restoreGState()
    return ctx.makeImage()
}
guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString,
                                                 frames.count, nil) else { exit(1) }
CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for f in frames {
    guard let image = compose(f) else { exit(1) }
    CGImageDestinationAddImage(dest, image,
        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
}
guard CGImageDestinationFinalize(dest) else { exit(1) }
print("\(a[1]) \(W)x\(H) \(frames.count) frames")
