import AppKit
import CoreGraphics
import CoreText
import Foundation

// MARK: - Model

public enum MarkupColor: String, CaseIterable, Sendable {
    case accent
    case white
    case red
    case yellow

    public var cgColor: CGColor {
        switch self {
        case .accent: return CGColor(red: 0.20, green: 0.45, blue: 0.98, alpha: 1)
        case .white: return CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        case .red: return CGColor(red: 1, green: 0.36, blue: 0.36, alpha: 1)
        case .yellow: return CGColor(red: 1, green: 0.80, blue: 0.20, alpha: 1)
        }
    }
}

/// One annotation. Geometry is in the image's own pixel space with a top-left
/// origin, which keeps the pure helpers easy to reason about; the renderer
/// flips into Core Graphics' bottom-left space at draw time.
public struct MarkupStroke: Equatable {
    public enum Tool: String, CaseIterable, Sendable {
        case arrow
        case rectangle
        case text
        case highlight
        case blur
        case pixelate

        public var symbolName: String {
            switch self {
            case .arrow: return "arrow.up.right"
            case .rectangle: return "square"
            case .text: return "t.square"
            case .highlight: return "pencil.tip"
            case .blur: return "drop"
            case .pixelate: return "square.grid.3x3"
            }
        }

        public var label: String {
            switch self {
            case .arrow: return L10n.s("Arrow")
            case .rectangle: return L10n.s("Rectangle")
            case .text: return L10n.s("Text")
            case .highlight: return L10n.s("Highlight")
            case .blur: return L10n.s("Blur")
            case .pixelate: return L10n.s("Pixelate")
            }
        }

        public var help: String {
            switch self {
            case .blur, .pixelate: return L10n.s("Drag over the area you want to obscure")
            case .text: return L10n.s("Type below, then click where the label should go")
            default: return L10n.s("Drag on the image to draw")
            }
        }
    }

    public let tool: Tool
    public let start: CGPoint
    public let end: CGPoint
    public var text: String?
    public var color: MarkupColor
    public var bounds: CGRect?

    public init(tool: Tool, start: CGPoint, end: CGPoint, text: String? = nil,
                color: MarkupColor = .accent, bounds: CGRect? = nil) {
        self.tool = tool
        self.start = start
        self.end = end
        self.text = text
        self.color = color
        self.bounds = bounds
    }
}

// MARK: - Pure geometry

public enum MarkupGeometry {
    /// Normalised rectangle between two drag corners, optionally clipped to
    /// the image bounds. A reversed drag produces the same rectangle.
    public static func rectangle(from a: CGPoint, to b: CGPoint, clampedTo bounds: CGRect? = nil) -> CGRect {
        var rect = CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
        if let bounds { rect = rect.intersection(bounds) }
        return rect
    }

    /// The two tips of an arrowhead at `tip`, splayed back along `from → tip`.
    public static func arrowHead(tip: CGPoint, from: CGPoint, length: CGFloat = 12,
                                 halfAngleDegrees: CGFloat = 26) -> (left: CGPoint, right: CGPoint) {
        let dx = tip.x - from.x
        let dy = tip.y - from.y
        let angle = atan2(dy, dx)
        let half = halfAngleDegrees * .pi / 180
        let back = angle + .pi
        let leftAngle = back - half
        let rightAngle = back + half
        return (
            left: CGPoint(x: tip.x + length * cos(leftAngle), y: tip.y + length * sin(leftAngle)),
            right: CGPoint(x: tip.x + length * cos(rightAngle), y: tip.y + length * sin(rightAngle))
        )
    }

    /// A highlighter band centred on the drag path, at least `thickness` tall.
    public static func highlightRect(from a: CGPoint, to b: CGPoint, thickness: CGFloat = 14,
                                     clampedTo bounds: CGRect? = nil) -> CGRect {
        var rect = rectangle(from: a, to: b)
        let extra = max(0, thickness - rect.height) / 2
        rect = rect.insetBy(dx: 0, dy: -extra)
        if let bounds { rect = rect.intersection(bounds) }
        return rect
    }

    /// Only blur strokes contribute a mask region; pixelation uses the same
    /// geometry but a different fill strategy in the renderer.
    public static func blurRegions(in strokes: [MarkupStroke]) -> [CGRect] {
        strokes.compactMap { stroke in
            guard stroke.tool == .blur else { return nil }
            let rect = rectangle(from: stroke.start, to: stroke.end, clampedTo: stroke.bounds)
            return rect.isEmpty ? nil : rect
        }
    }

    /// Pixel block edge length in source pixels. Small targets and large images
    /// produce coarser blocks; the result is never below two pixels.
    public static func pixelationBlockSize(imageSize: CGSize, targetBlocks: Int = 40) -> Int {
        let longest = max(imageSize.width, imageSize.height)
        guard longest.isFinite, longest > 0 else { return 2 }
        let blocks = max(1, targetBlocks)
        let scaled = (longest / CGFloat(blocks)).rounded(.toNearestOrAwayFromZero)
        guard scaled.isFinite, scaled > 0 else { return 2 }
        return max(2, Int(min(scaled, CGFloat(Int32.max))))
    }
}

public enum MarkupHistory {
    /// One step of undo, matching the editor's single-level history.
    public static func undo(_ strokes: [MarkupStroke]) -> [MarkupStroke] {
        Array(strokes.dropLast())
    }

    public static func clear(_ strokes: [MarkupStroke]) -> [MarkupStroke] { [] }
}

/// Converts a pointer location in a fitted SwiftUI view into image pixels.
public enum MarkupCanvasLayout {
    public static func fitScale(viewSize: CGSize, imageSize: CGSize) -> CGFloat {
        guard viewSize.width.isFinite, viewSize.height.isFinite,
              imageSize.width.isFinite, imageSize.height.isFinite,
              viewSize.width > 0, viewSize.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return 1 }
        return min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }

    public static func imagePoint(for point: CGPoint, viewSize: CGSize, imageSize: CGSize) -> CGPoint {
        let scale = fitScale(viewSize: viewSize, imageSize: imageSize)
        guard scale > 0 else { return .zero }
        let drawn = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let originX = (viewSize.width - drawn.width) / 2
        let originY = (viewSize.height - drawn.height) / 2
        return CGPoint(x: (point.x - originX) / scale, y: (point.y - originY) / scale)
    }

    /// Strokes are authored in the base image's point space (`NSImage.size`),
    /// but `MarkupRenderer` draws in the CGImage's pixel space. A Retina
    /// capture's CGImage is 2× its point size, so a stroke drawn at point
    /// (100, 100) would be painted at pixel (100, 100) — half scale, in the
    /// wrong place, and with the wrong-sized region. The screenshot HUD's
    /// file-backed images have `size == pixels`, so this is a no-op there and
    /// only corrects the capture → editor path.
    public static func pixelStrokes(_ strokes: [MarkupStroke],
                                    from imageSize: CGSize,
                                    to pixelSize: CGSize) -> [MarkupStroke] {
        guard imageSize.width > 0, imageSize.height > 0 else { return strokes }
        let sx = pixelSize.width / imageSize.width
        let sy = pixelSize.height / imageSize.height
        guard sx != 1 || sy != 1 else { return strokes }
        return strokes.map { stroke in
            MarkupStroke(
                tool: stroke.tool,
                start: CGPoint(x: stroke.start.x * sx, y: stroke.start.y * sy),
                end: CGPoint(x: stroke.end.x * sx, y: stroke.end.y * sy),
                text: stroke.text,
                color: stroke.color,
                bounds: stroke.bounds.map { bounds in
                    CGRect(x: bounds.minX * sx, y: bounds.minY * sy,
                           width: bounds.width * sx, height: bounds.height * sy)
                }
            )
        }
    }
}

// MARK: - Rendering

public enum MarkupRenderer {
    /// Draws the base image and every stroke into a new bitmap of the same
    /// size. Masks are applied first so annotations stay legible on top.
    public static func rendered(_ base: CGImage, strokes: [MarkupStroke]) -> CGImage? {
        let size = CGSize(width: base.width, height: base.height)
        guard let context = CGContext(
            data: nil,
            width: base.width,
            height: base.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(base, in: CGRect(origin: .zero, size: size))

        for stroke in strokes where stroke.tool == .blur || stroke.tool == .pixelate {
            drawMask(stroke, base: base, into: context, size: size)
        }
        for stroke in strokes where stroke.tool != .blur && stroke.tool != .pixelate {
            draw(stroke, into: context, size: size)
        }
        return context.makeImage()
    }

    // MARK: Private

    private static func flip(_ point: CGPoint, height: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: height - point.y)
    }

    private static func flip(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func drawMask(_ stroke: MarkupStroke, base: CGImage, into context: CGContext, size: CGSize) {
        let region = MarkupGeometry.rectangle(from: stroke.start, to: stroke.end, clampedTo: stroke.bounds)
        guard !region.isEmpty else { return }
        if stroke.tool == .blur {
            drawBlurred(base, region: region, into: context, imageSize: size)
        } else {
            drawPixelated(base, region: region, block: MarkupGeometry.pixelationBlockSize(imageSize: size),
                          into: context, imageSize: size)
        }
    }

    /// A cheap box blur: downsample the region into a tiny bitmap and stretch
    /// it back with interpolation. Kept to Core Graphics so no extra framework
    /// or permission is involved.
    private static func drawBlurred(_ base: CGImage, region: CGRect, into context: CGContext, imageSize: CGSize) {
        let pixel = CaptureGeometry.pixelRect(for: region, bounds: CGRect(origin: .zero, size: imageSize),
                                              imageSize: imageSize)
        guard !pixel.isEmpty, let cropped = base.cropping(to: pixel) else { return }
        let tinyWidth = max(1, Int(pixel.width / 14))
        let tinyHeight = max(1, Int(pixel.height / 14))
        guard let tiny = CGContext(data: nil, width: tinyWidth, height: tinyHeight, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        tiny.interpolationQuality = .medium
        tiny.draw(cropped, in: CGRect(x: 0, y: 0, width: tinyWidth, height: tinyHeight))
        guard let result = tiny.makeImage() else { return }
        context.saveGState()
        context.interpolationQuality = .medium
        context.draw(result, in: flip(region, height: imageSize.height))
        context.restoreGState()
    }

    private static func drawPixelated(_ base: CGImage, region: CGRect, block: Int,
                                      into context: CGContext, imageSize: CGSize) {
        let side = CGFloat(max(2, block))
        var y = region.minY
        while y < region.maxY {
            var x = region.minX
            while x < region.maxX {
                let width = min(side, region.maxX - x)
                let height = min(side, region.maxY - y)
                let centre = CGPoint(x: x + width / 2, y: y + height / 2)
                context.setFillColor(sampleColor(of: base, at: centre, imageHeight: imageSize.height))
                context.fill(flip(CGRect(x: x, y: y, width: width, height: height), height: imageSize.height))
                x += side
            }
            y += side
        }
    }

    private static func sampleColor(of image: CGImage, at point: CGPoint, imageHeight: CGFloat) -> CGColor {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CGColor(gray: 1, alpha: 1)
        }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let sampleX = min(max(point.x, 0), width - 1).rounded(.toNearestOrAwayFromZero)
        let sampleY = min(max(imageHeight - 1 - point.y, 0), height - 1).rounded(.toNearestOrAwayFromZero)
        context.translateBy(x: -sampleX, y: -sampleY)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [
            CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255, 1
        ]) ?? CGColor(gray: 1, alpha: 1)
    }

    private static func draw(_ stroke: MarkupStroke, into context: CGContext, size: CGSize) {
        let from = flip(stroke.start, height: size.height)
        let to = flip(stroke.end, height: size.height)
        context.setLineWidth(3)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(stroke.color.cgColor)
        context.setFillColor(stroke.color.cgColor)

        switch stroke.tool {
        case .arrow:
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
            let dx = stroke.end.x - stroke.start.x
            let dy = stroke.end.y - stroke.start.y
            guard dx * dx + dy * dy > 1 else { return }
            let head = MarkupGeometry.arrowHead(tip: stroke.end, from: stroke.start)
            context.move(to: flip(head.left, height: size.height))
            context.addLine(to: to)
            context.addLine(to: flip(head.right, height: size.height))
            context.strokePath()
        case .rectangle:
            context.stroke(flip(MarkupGeometry.rectangle(from: stroke.start, to: stroke.end,
                                                          clampedTo: stroke.bounds), height: size.height))
        case .highlight:
            context.saveGState()
            context.setAlpha(0.4)
            context.fill(flip(MarkupGeometry.highlightRect(from: stroke.start, to: stroke.end,
                                                            clampedTo: stroke.bounds), height: size.height))
            context.restoreGState()
        case .text:
            drawText(stroke.text ?? "", at: stroke.start, color: stroke.color, into: context, size: size)
        case .blur, .pixelate:
            break
        }
    }

    private static func drawText(_ text: String, at point: CGPoint, color: MarkupColor,
                                 into context: CGContext, size: CGSize) {
        guard !text.isEmpty else { return }
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 16, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color.cgColor
        ]
        guard let attributed = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString,
                                                        attributes as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attributed)
        context.saveGState()
        context.textPosition = CGPoint(x: point.x, y: size.height - point.y - 16)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
