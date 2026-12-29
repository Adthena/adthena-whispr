import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let resources = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
      let logo = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fatalError("Cannot read \(sourceURL.path)")
}

// Regions in the original 1254 × 1254 artwork, measured from the top left.
// The wordmark belongs on the full logo, where it's large enough to read.
let scale = CGFloat(logo.width) / 1254
precondition(logo.width == logo.height, "Expected a square WhisprKai logo")
func region(_ rect: CGRect) -> CGImage {
    logo.cropping(to: rect.applying(CGAffineTransform(scaleX: scale, y: scale)))!
}
let head = region(CGRect(x: 282, y: 69, width: 690, height: 690))
let emblem = region(CGRect(x: 168, y: 67, width: 918, height: 918))
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func png(_ image: CGImage) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

func appIcon(size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let pixelScale = CGFloat(size) / 1024
    ctx.scaleBy(x: pixelScale, y: pixelScale)
    let tile = CGRect(x: 96, y: 96, width: 832, height: 832)
    let path = CGPath(roundedRect: tile, cornerWidth: 196, cornerHeight: 196, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16 * pixelScale), blur: 36 * pixelScale,
                  color: CGColor(gray: 0, alpha: 0.27))
    ctx.addPath(path)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.interpolationQuality = .high
    ctx.draw(size <= 32 ? head : emblem, in: tile.insetBy(dx: 66, dy: 66))
    return png(ctx.makeImage()!)
}

// Use the white husky as an alpha mask so macOS can tint it for either menu bar appearance.
func menuIcon(size: Int) -> Data {
    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    let gray = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    gray.interpolationQuality = .high
    gray.draw(head, in: bounds)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.clip(to: bounds, mask: gray.makeImage()!)
    ctx.fill(bounds)
    return png(ctx.makeImage()!)
}

func entry(_ key: String, _ payload: Data) -> Data {
    var bytes = Data(key.utf8)
    withUnsafeBytes(of: UInt32(payload.count + 8).bigEndian) { bytes.append(contentsOf: $0) }
    return bytes + payload
}

var icons = Data()
for (key, size) in [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256),
                    ("ic09", 512), ("ic10", 1024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)] {
    icons.append(entry(key, appIcon(size: size)))
}
try entry("icns", icons).write(to: resources.appendingPathComponent("WhisprKai.icns"))
try menuIcon(size: 18).write(to: resources.appendingPathComponent("HuskyTemplate.png"))
try menuIcon(size: 36).write(to: resources.appendingPathComponent("HuskyTemplate@2x.png"))
