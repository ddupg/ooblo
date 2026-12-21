import AppKit

@MainActor
struct StatusIcon {
    enum Frame: Hashable {
        case idle, unread, mention
        case sync(Int)
        case offline

        var hasDot: Bool {
            self == .unread || self == .mention
        }
    }

    private struct Key: Hashable {
        let frame: Frame
        let lightInk: Bool
    }

    private static let size = NSSize(width: 28, height: 20)
    private var images: [Key: NSImage] = [:]
    private var scale: CGFloat = 0

    mutating func image(for frame: Frame, dark: Bool, scale: CGFloat) -> NSImage? {
        if self.scale != scale {
            images.removeAll(keepingCapacity: true)
            self.scale = scale
        }
        let key = Key(frame: frame, lightInk: frame.hasDot && dark)
        if let image = images[key] {
            return image
        }

        let size = Self.size
        guard
            let context = CGContext(
                data: nil, width: Int((size.width * scale).rounded(.up)),
                height: Int((size.height * scale).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        Self.draw(frame, lightInk: key.lightInk, in: context)
        guard let bitmap = context.makeImage() else { return nil }
        let image = NSImage(cgImage: bitmap, size: size)
        image.isTemplate = !frame.hasDot
        images[key] = image
        return image
    }

    // Match the geometry in Design/wordmark-and-menu-bar.svg and keep the pupils transparent.
    private static func draw(_ frame: Frame, lightInk: Bool, in context: CGContext) {
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(gray: lightInk ? 1 : 0, alpha: 1)
        for centerX: CGFloat in [7, 18] {
            context.fillEllipse(in: CGRect(x: centerX - 7, y: 3, width: 14, height: 14))
        }
        context.setBlendMode(.clear)
        context.setLineWidth(1.8)
        context.setLineCap(.round)
        context.setStrokeColor(gray: 0, alpha: 1)
        for centerX: CGFloat in [7, 18] {
            switch (frame, centerX) {
            case (.unread, _), (.mention, 7):
                context.fillEllipse(in: CGRect(x: centerX - 1.725, y: 7.05, width: 3.45, height: 5.9))
            case (.idle, _), (.mention, _):
                context.move(to: CGPoint(x: centerX - 2.55, y: 10.55))
                context.addCurve(
                    to: CGPoint(x: centerX + 2.55, y: 10.55),
                    control1: CGPoint(x: centerX - 1.5, y: 7.85),
                    control2: CGPoint(x: centerX + 1.5, y: 7.85))
                context.strokePath()
            case (.offline, _):
                context.addPath(
                    CGPath(
                        roundedRect: CGRect(x: centerX - 2.35, y: 9, width: 4.7, height: 2),
                        cornerWidth: 1, cornerHeight: 1, transform: nil))
                context.fillPath()
            case (.sync(let offset), _):
                context.fillEllipse(
                    in: CGRect(x: centerX + 2.25 * CGFloat(offset) / 6 - 1.55, y: 7.75, width: 3.1, height: 4.5))
            }
        }
        context.setBlendMode(.normal)
        context.endTransparencyLayer()
        if frame.hasDot {
            context.setFillColor(CGColor(srgbRed: 1, green: 89.0 / 255, blue: 20.0 / 255, alpha: 1))
            context.fillEllipse(in: CGRect(x: 22.75, y: 15.25, width: 4.5, height: 4.5))
        }
    }
}
