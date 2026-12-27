// crop.swift <in.png> <out.png> <x> <y> <w> <h> <width of the whole>
//
// All in points, so the cut is the same on a display with two pixels to one.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
let a = CommandLine.arguments
guard a.count == 8,
      let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
      let x = Int(a[3]), let y = Int(a[4]), let w = Int(a[5]), let h = Int(a[6]),
      let points = Int(a[7]), case let s = img.width / points,
      let cut = img.cropping(to: CGRect(x: x * s, y: y * s, width: w * s, height: h * s))
else { fputs("usage: crop in out x y w h width\n", stderr); exit(1) }
guard let dest = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: a[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(dest, cut, nil)
CGImageDestinationFinalize(dest)
print("\(a[2]) \(cut.width)x\(cut.height)")
