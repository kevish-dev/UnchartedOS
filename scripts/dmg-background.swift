import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let width = 560
let height = 300
let colors = CGColorSpace(name: CGColorSpace.sRGB)!
let canvas = CGRect(x: 0, y: 0, width: width, height: height)
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: 0, space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

let top = CGColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 1)
let bottom = CGColor(srgbRed: 0.86, green: 0.90, blue: 0.94, alpha: 1)
let background = CGGradient(colorsSpace: colors, colors: [bottom, top] as CFArray, locations: nil)!
context.drawLinearGradient(background, start: .zero, end: CGPoint(x: 0, y: canvas.height), options: [])

// Keep the center clear for Finder's live Applications icon and its label.
let portalCenter = CGPoint(x: 417, y: canvas.height - 140)
for (radius, opacity) in [(78.0, 0.34), (72.0, 0.22), (65.0, 0.14)] {
    let ring = CGRect(x: portalCenter.x - radius, y: portalCenter.y - radius,
                      width: radius * 2, height: radius * 2)
    context.setStrokeColor(CGColor(srgbRed: 0.26, green: 0.43, blue: 0.59, alpha: opacity))
    context.setLineWidth(1)
    context.strokeEllipse(in: ring)

    context.setStrokeColor(CGColor(gray: 1, alpha: 0.90))
    context.strokeEllipse(in: ring.insetBy(dx: 1, dy: 1))
}

let arrowY = portalCenter.y
context.setStrokeColor(CGColor(srgbRed: 0.27, green: 0.39, blue: 0.51, alpha: 0.9))
context.setLineWidth(2)
context.setLineCap(.round)
context.setLineJoin(.round)
context.move(to: CGPoint(x: 260, y: arrowY))
context.addLine(to: CGPoint(x: 300, y: arrowY))
context.move(to: CGPoint(x: 292, y: arrowY + 8))
context.addLine(to: CGPoint(x: 300, y: arrowY))
context.addLine(to: CGPoint(x: 292, y: arrowY - 8))
context.strokePath()

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else {
    throw CocoaError(.fileWriteUnknown)
}
