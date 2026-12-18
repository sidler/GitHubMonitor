// crop.swift <in.png> <out.png> <x> <y> <w> <h>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
let a = CommandLine.arguments
guard a.count == 7,
      let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
      let x = Int(a[3]), let y = Int(a[4]), let w = Int(a[5]), let h = Int(a[6]),
      let cut = img.cropping(to: CGRect(x: x, y: y, width: w, height: h))
else { fputs("usage: crop in out x y w h\n", stderr); exit(1) }
guard let dest = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: a[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(dest, cut, nil)
CGImageDestinationFinalize(dest)
print("\(a[2]) \(cut.width)x\(cut.height)")
