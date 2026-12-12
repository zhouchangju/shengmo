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
    let colors = [CGColor(red: 0.07, green: 0.48, blue: 0.41, alpha: 1),
                  CGColor(red: 0.04, green: 0.16, blue: 0.21, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 17, y: 94),
                               end: CGPoint(x: 86, y: 7), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    let light = CGGradient(colorsSpace: space, colors: [
        CGColor(red: 0.60, green: 0.98, blue: 0.72, alpha: 0.38),
        CGColor(red: 0.60, green: 0.98, blue: 0.72, alpha: 0)
    ] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(light, startCenter: CGPoint(x: 21, y: 93), startRadius: 1,
                               endCenter: CGPoint(x: 29, y: 88), endRadius: 72, options: [])
    context.setLineWidth(1.1)
    context.setStrokeColor(CGColor(red: 0.84, green: 0.99, blue: 0.93, alpha: 0.37))
    context.addPath(CGPath(roundedRect: CGRect(x: 7, y: 7, width: 86, height: 86),
                           cornerWidth: 22, cornerHeight: 22, transform: nil))
    context.strokePath()

    let wave: [(Double, Double, Double, Double)] = [
        (0.225, 0.55, 0.135, 0.066), (0.355, 0.49, 0.275, 0.074),
        (0.49, 0.45, 0.472, 0.088), (0.625, 0.52, 0.324, 0.076),
        (0.755, 0.56, 0.145, 0.063)
    ]
    context.setLineCap(.round)
    context.setStrokeColor(CGColor(red: 0.81, green: 0.99, blue: 0.91, alpha: 1))
    for (x, y, height, width) in wave {
        context.setLineWidth(width * 94)
        context.move(to: CGPoint(x: 3 + (x - 0.024) * 94, y: 97 - (y + height / 2) * 94))
        context.addQuadCurve(to: CGPoint(x: 3 + (x + 0.024) * 94, y: 97 - (y - height / 2) * 94),
                             control: CGPoint(x: 3 + (x - 0.018) * 94, y: 97 - y * 94))
        context.strokePath()
    }
    let url = output.appendingPathComponent(name).appendingPathExtension("png") as CFURL
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { exit(1) }
}
