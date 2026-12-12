import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for (name, pixels) in [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
] {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    let scale = CGFloat(pixels) / 100
    context.scaleBy(x: scale, y: scale)
    let background = CGPath(roundedRect: CGRect(x: 6, y: 6, width: 88, height: 88),
                            cornerWidth: 23, cornerHeight: 23, transform: nil)
    context.addPath(background)
    context.clip()
    let colors = [CGColor(red: 0.08, green: 0.35, blue: 0.42, alpha: 1),
                  CGColor(red: 0.13, green: 0.16, blue: 0.34, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 20, y: 93),
                               end: CGPoint(x: 82, y: 8), options: [.drawsAfterEndLocation])
    for (x, height) in [(23.0, 17.0), (36.5, 35.0), (50.0, 50.0), (63.5, 30.0), (77.0, 15.0)] {
        let bar = CGRect(x: x - 3.3, y: 50 - height / 2, width: 6.6, height: height)
        context.addPath(CGPath(roundedRect: bar, cornerWidth: 3.3, cornerHeight: 3.3, transform: nil))
    }
    context.setFillColor(CGColor(red: 0.87, green: 0.98, blue: 1, alpha: 1))
    context.fillPath()
    let url = output.appendingPathComponent(name).appendingPathExtension("png") as CFURL
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { exit(1) }
}
