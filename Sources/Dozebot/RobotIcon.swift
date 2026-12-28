import DozebotCore
import AppKit

/// The robot, drawn on a 24-point grid. A template image, so macOS makes it black or white to match the menu bar.
enum RobotIcon {
    static func image(_ state: RobotState, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: size / 24, y: size / 24)
            draw(state, in: context)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func draw(_ state: RobotState, in context: CGContext) {
        context.setFillColor(.black)
        context.setStrokeColor(.black)
        context.setLineWidth(2)
        context.setLineCap(.round)

        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            context.move(to: CGPoint(x: x1, y: y1))
            context.addLine(to: CGPoint(x: x2, y: y2))
            context.strokePath()
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        func erase(_ body: () -> Void) {
            context.setBlendMode(.clear)
            body()
            context.setBlendMode(.normal)
        }

        // Antenna and ears.
        line(12, 8.5, 12, 5.5)
        dot(12, 4, 1.7)
        line(1.9, 12.5, 1.9, 15.5)
        line(22.1, 12.5, 22.1, 15.5)

        let isFilled = state == .awakeLidClosed || state == .needsYou
        if isFilled {
            context.addPath(CGPath(roundedRect: CGRect(x: 4, y: 8, width: 16, height: 11.5), cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.fillPath()
            erase { dot(9.2, 13.8, 1.8); dot(14.8, 13.8, 1.8) }
        } else {
            context.addPath(CGPath(roundedRect: CGRect(x: 5, y: 9, width: 14, height: 9.6), cornerWidth: 2.4, cornerHeight: 2.4, transform: nil))
            context.strokePath()
            if state == .canSleep {
                line(8.2, 13.8, 10, 13.8)
                line(14, 13.8, 15.8, 13.8)
            } else {
                dot(9.2, 13.8, 1.7)
                dot(14.8, 13.8, 1.7)
            }
        }
        if state == .needsYou {
            erase { dot(20.2, 3.8, 5.3) }
            dot(20.2, 3.8, 3.7)
        }
    }
}
