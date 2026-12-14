import AppKit

/// Browser Now Playing entries can carry the application icon as artwork.
@MainActor
enum BrowserArtworkIcon {
    private static let side = 24
    private static var signatures: [String: [UInt8]] = [:]

    static func matches(_ image: NSImage, bundleIdentifier: String) -> Bool {
        let reference: [UInt8]
        if let cached = signatures[bundleIdentifier] {
            reference = cached
        } else {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier),
                  let pixels = signature(NSWorkspace.shared.icon(forFile: url.path)) else { return false }
            signatures[bundleIdentifier] = pixels
            reference = pixels
        }
        guard let candidate = signature(image) else { return false }
        return matches(candidate, reference)
    }

    // Compare flattened rasters so a resized or recompressed icon still matches.
    private static func signature(_ image: NSImage) -> [UInt8]? {
        var rect = CGRect(x: 0, y: 0, width: side, height: side)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(source, in: rect)
        return Array(UnsafeRawBufferPointer(start: data, count: side * side * 4))
    }

    private static func matches(_ candidate: [UInt8], _ reference: [UInt8]) -> Bool {
        let difference = zip(candidate, reference).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return difference <= reference.count * 8
    }
}
