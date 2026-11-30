import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let files = URL(fileURLWithPath: "app/ios/Runner/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
let art = URL(fileURLWithPath: "app/assets/logo.png")
let src = CGImageSourceCreateWithURL(art as CFURL, nil)!
let symbol = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let json = try JSONSerialization.jsonObject(with: Data(contentsOf: files.appendingPathComponent("Contents.json"))) as! [String: Any]
for item in json["images"] as! [[String: String]] {
    guard let name = item["filename"], let size = item["size"]?.split(separator: "x").first,
          let points = Double(size), let scale = Double((item["scale"] ?? "1x").dropLast()) else { continue }
    let n = Int((points * scale).rounded())
    let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let box = CGRect(x: 0, y: 0, width: n, height: n)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fill(box)
    ctx.interpolationQuality = .high
    ctx.draw(symbol, in: box.insetBy(dx: -CGFloat(n) * 0.10, dy: -CGFloat(n) * 0.10))
    let dst = CGImageDestinationCreateWithURL(files.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dst))
}
