#if DEBUG
import AppKit

/// `Dozebot --app-icon <folder.iconset>` draws the icon that Finder shows. `make icon` runs it.
enum AppIcon {
    static var requestedFolder: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--app-icon"), index + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    static func save(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Not 16 and 32: macOS 27 doesn't recognize the shape in so few pixels and puts the icon on a gray plate.
        // Without them it scales a larger one down.
        for points in [128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                try png(pixels: points * scale).write(to: folder.appendingPathComponent(name))
            }
        }
    }

    private static func png(pixels: Int) throws -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
            .retagging(with: .sRGB), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        draw(in: graphics.cgContext, size: CGFloat(pixels))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    /// Apple's grid for Mac icons: on 1024 points, a rounded square of 824 in the middle.
    private static func draw(in context: CGContext, size: CGFloat) {
        context.scaleBy(x: size / 1024, y: size / 1024)
        let square = CGRect(x: 100, y: 100, width: 824, height: 824)

        context.saveGState()
        context.addPath(CGPath(roundedRect: square, cornerWidth: 185, cornerHeight: 185, transform: nil))
        context.clip()
        let colors = [CGColor(srgbRed: 0.29, green: 0.23, blue: 0.56, alpha: 1), CGColor(srgbRed: 0.94, green: 0.54, blue: 0.36, alpha: 1)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: square.maxY), end: CGPoint(x: 512, y: square.minY), options: [])
        context.restoreGState()

        // The robot fills 2.3 to 19.5 of its 24 points from the top, so it sits lower than its frame's middle.
        let side: CGFloat = 640
        let frame = CGRect(x: 512 - side / 2, y: 512 - side / 2 - side * (12 - 10.9) / 24, width: side, height: side)
        // In a layer of its own, so the eyes are cut out of the robot and not out of the square.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        RobotIcon.image(.awakeLidClosed, size: side).draw(in: frame)
        context.setBlendMode(.sourceIn)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(frame)
        context.endTransparencyLayer()
    }
}
#endif
