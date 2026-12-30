import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Usage: icon logo.png mark.png Resources
func image(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fatalError("Cannot read \(path)")
    }
    return image
}
let logo = image(CommandLine.arguments[1])
// The Adthena triangle on its own, centred on a transparent square.
let mark = image(CommandLine.arguments[2])
let resources = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)

// The triangle and sound wave in the original 1254 × 1254 artwork, measured from the top left.
// The wordmark belongs on the full logo, where it's large enough to read.
let scale = CGFloat(logo.width) / 1254
precondition(logo.width == logo.height, "Expected a square Adthena Whispr logo")
precondition(mark.width == mark.height, "Expected a square Adthena mark")
let emblem = logo.cropping(to: CGRect(x: 168, y: 78, width: 918, height: 918)
    .applying(CGAffineTransform(scaleX: scale, y: scale)))!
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
    // The sound wave is too small to read at 32 pixels and below, so those sizes show only the triangle.
    if size <= 32 {
        ctx.draw(mark, in: tile.insetBy(dx: 96, dy: 96))
    } else {
        ctx.draw(emblem, in: tile.insetBy(dx: 66, dy: 66))
    }
    return png(ctx.makeImage()!)
}

// Fill the triangle's shape with black. macOS uses only its outline, tinted for either menu bar appearance.
func menuIcon(size: Int) -> Data {
    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(mark, in: bounds)
    ctx.setBlendMode(.sourceIn)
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
try entry("icns", icons).write(to: resources.appendingPathComponent("AdthenaWhispr.icns"))
try menuIcon(size: 18).write(to: resources.appendingPathComponent("AdthenaTemplate.png"))
try menuIcon(size: 36).write(to: resources.appendingPathComponent("AdthenaTemplate@2x.png"))
