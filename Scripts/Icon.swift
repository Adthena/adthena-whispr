import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpaceCreateDeviceRGB()
func png(size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let path = CGPath(roundedRect: CGRect(x: 96, y: 96, width: 832, height: 832),
                      cornerWidth: 196, cornerHeight: 196, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 36,
                  color: CGColor(gray: 0, alpha: 0.27))
    ctx.addPath(path)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [
        CGColor(red: 0.63, green: 0.50, blue: 1, alpha: 1),
        CGColor(red: 0.36, green: 0.26, blue: 0.92, alpha: 1),
        CGColor(red: 0.16, green: 0.08, blue: 0.51, alpha: 1)
    ] as CFArray, locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 140, y: 900), end: CGPoint(x: 870, y: 80),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.setLineCap(.round)
    ctx.setLineWidth(61)
    for (i, height) in [74, 230, 426, 170, 298, 86].enumerated() {
        ctx.setStrokeColor(i == 5 ? CGColor(red: 0.45, green: 1, blue: 0.83, alpha: 1) : CGColor(gray: 1, alpha: 1))
        let x = 257 + i * 102
        ctx.move(to: CGPoint(x: x, y: 512 - height / 2))
        ctx.addLine(to: CGPoint(x: x, y: 512 + height / 2))
        ctx.strokePath()
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

func entry(_ key: String, _ payload: Data) -> Data {
    var bytes = Data(key.utf8)
    withUnsafeBytes(of: UInt32(payload.count + 8).bigEndian) { bytes.append(contentsOf: $0) }
    return bytes + payload
}

var icons = Data()
for (key, size) in [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256),
                    ("ic09", 512), ("ic10", 1024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)] {
    icons.append(entry(key, png(size: size)))
}
try entry("icns", icons).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
