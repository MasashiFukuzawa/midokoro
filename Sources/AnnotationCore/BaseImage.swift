import AppKit

/// An image and the drawing of its marks. The screen and the exported file share the same code.
public final class BaseImage {
    public let image: CGImage
    public let name: String
    /// Pixels per inch. Retina screenshots use 144.
    public let dpi: CGFloat
    /// The original file, remembered so it is never overwritten.
    public let source: URL?
    /// Side length of one mosaic block.
    public let mosaicBlock: Int

    public var width: Int { image.width }
    public var height: Int { image.height }
    public var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    public init(image: CGImage, name: String, dpi: CGFloat = 72, source: URL? = nil) {
        (self.image, self.name, self.dpi, self.source) = (image, name, dpi, source)
        mosaicBlock = max(16, max(image.width, image.height) / 64)
    }

    // MARK: Sizes

    public static let red = NSColor(srgbRed: 1, green: 0.2, blue: 0.3, alpha: 1)

    /// The standard line width. Scales with the image, and all marks follow it.
    private var baseWidth: CGFloat { max(4, CGFloat(min(width, height)) / 50) }

    /// Larger frames and longer arrows get thicker lines, within limits.
    public func lineWidth(of mark: Mark) -> CGFloat {
        let box = mark.box
        let size = mark.kind == .arrow ? hypot(box.width, box.height) : sqrt(box.width * box.height)
        let width = baseWidth * min(1.2, max(0.4, size / (baseWidth * 25)))
        // Thin frames keep their inside visible.
        return mark.kind == .arrow ? width : min(width, max(1, min(box.width, box.height) / 4))
    }
    public func font(of mark: Mark) -> NSFont { .boldSystemFont(ofSize: max(16, baseWidth * 3.25) * mark.textScale) }

    public func frame(of mark: Mark) -> CGRect {
        guard mark.kind == .text else { return mark.box }
        return CGRect(origin: mark.start, size: (mark.text as NSString).size(withAttributes: [.font: font(of: mark)]))
    }

    // MARK: Drawing

    /// Expects a top-left origin with one unit per pixel. `zoom` only affects shadows.
    public func draw(_ marks: [Mark], in context: CGContext, zoom: CGFloat = 1) {
        context.interpolationQuality = .high
        draw(image, in: bounds, of: context)
        let hidden = marks.filter { $0.kind == .fill }.map(pixelArea).filter { !$0.isEmpty }
        for mark in marks {
            context.saveGState()
            switch mark.kind {
            case .fill: cover(pixelArea(mark), with: [pixelArea(mark)], in: context)
            case .mosaic: drawMosaic(pixelArea(mark), hidden: hidden, in: context)
            case .frame:
                setShadow(for: mark, zoom: zoom, in: context)
                context.setStrokeColor(Self.red.cgColor)
                context.setLineWidth(lineWidth(of: mark))
                context.setLineJoin(.round)
                context.stroke(mark.box)
            case .arrow:
                setShadow(for: mark, zoom: zoom, in: context)
                context.setFillColor(Self.red.cgColor)
                context.addPath(arrow(mark))
                context.fillPath()
            case .text: drawText(mark, in: context)
            }
            context.restoreGState()
        }
    }

    /// Rounds outward to whole pixels, so nothing shows through at the edges.
    private func pixelArea(_ mark: Mark) -> CGRect { mark.box.integral.intersection(bounds) }

    private func cover(_ area: CGRect, with hidden: [CGRect], in context: CGContext) {
        guard !area.isEmpty else { return }
        context.clip(to: area)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        hidden.forEach { context.fill($0) }
    }

    private func drawMosaic(_ area: CGRect, hidden: [CGRect], in context: CGContext) {
        guard !area.isEmpty else { return }
        context.clip(to: area)
        context.clear(area)   // Keeps translucent images from showing through
        context.interpolationQuality = .none
        let blocks = averagedBlocks(hiding: hidden)
        draw(blocks, in: CGRect(x: 0, y: 0, width: blocks.width * mosaicBlock, height: blocks.height * mosaicBlock), of: context)
        cover(area, with: hidden, in: context)   // Fills win regardless of the drawing order
    }

    private func drawText(_ mark: Mark, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        context.setLineJoin(.round)   // Avoids spikes on the outline
        let text = mark.text as NSString, font = font(of: mark)
        text.draw(at: mark.start, withAttributes: [.font: font, .strokeColor: NSColor.white, .strokeWidth: 22])
        text.draw(at: mark.start, withAttributes: [.font: font, .foregroundColor: Self.red])
        NSGraphicsContext.restoreGraphicsState()
    }

    private func setShadow(for mark: Mark, zoom: CGFloat, in context: CGContext) {
        let width = lineWidth(of: mark) * zoom
        context.setShadow(offset: CGSize(width: 0, height: -0.15 * width), blur: 0.5 * width, color: CGColor(gray: 0, alpha: 0.45))
    }

    /// An arrow that widens toward its head.
    private func arrow(_ mark: Mark) -> CGPath {
        let dx = mark.end.x - mark.start.x, dy = mark.end.y - mark.start.y
        let length = max(1, hypot(dx, dy)), width = min(lineWidth(of: mark) * 2.2, length / 4)
        let barb = length - width * 3.2, neck = length - width * 2.5
        let path = CGMutablePath()
        path.addLines(between: [
            CGPoint(x: 0, y: -0.12 * width), CGPoint(x: neck, y: -0.55 * width), CGPoint(x: barb, y: -1.45 * width),
            CGPoint(x: length, y: 0),
            CGPoint(x: barb, y: 1.45 * width), CGPoint(x: neck, y: 0.55 * width), CGPoint(x: 0, y: 0.12 * width),
        ])
        path.closeSubpath()
        var transform = CGAffineTransform(translationX: mark.start.x, y: mark.start.y).rotated(by: atan2(dy, dx))
        return path.copy(using: &transform) ?? path
    }

    private func draw(_ image: CGImage, in area: CGRect, of context: CGContext) {
        context.saveGState()
        context.translateBy(x: area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: area.size))
        context.restoreGState()
    }

    // MARK: Mosaic

    private var blocksCache: (hidden: [CGRect], image: CGImage)?

    /// A small image that holds only the average color of each block.
    /// Filled areas are blackened first, so hidden colors can't leak into neighboring blocks.
    private func averagedBlocks(hiding hidden: [CGRect]) -> CGImage {
        if let blocksCache, blocksCache.hidden == hidden { return blocksCache.image }
        let full = Self.makeContext(width: width, height: height, colorSpace: image.colorSpace)
        full.draw(image, in: bounds)
        full.setFillColor(CGColor(gray: 0, alpha: 1))
        for area in hidden { full.fill(CGRect(x: area.minX, y: CGFloat(height) - area.maxY, width: area.width, height: area.height)) }

        let columns = (width + mosaicBlock - 1) / mosaicBlock, rows = (height + mosaicBlock - 1) / mosaicBlock
        let small = Self.makeContext(width: columns, height: rows, colorSpace: full.colorSpace)
        let from = full.data!.assumingMemoryBound(to: UInt8.self), to = small.data!.assumingMemoryBound(to: UInt8.self)
        for row in 0..<rows {
            for column in 0..<columns {
                let xs = (column * mosaicBlock)..<min(width, (column + 1) * mosaicBlock)
                let ys = (row * mosaicBlock)..<min(height, (row + 1) * mosaicBlock)
                var red = 0, green = 0, blue = 0, alpha = 0
                for y in ys {
                    var offset = (y * width + xs.lowerBound) * 4
                    for _ in xs {
                        red += Int(from[offset]); green += Int(from[offset + 1]); blue += Int(from[offset + 2]); alpha += Int(from[offset + 3])
                        offset += 4
                    }
                }
                let count = xs.count * ys.count, offset = (row * columns + column) * 4
                to[offset] = UInt8(red / count); to[offset + 1] = UInt8(green / count)
                to[offset + 2] = UInt8(blue / count); to[offset + 3] = UInt8(alpha / count)
            }
        }
        let image = small.makeImage()!
        blocksCache = (hidden, image)
        return image
    }

    /// 8-bit RGBA in the image's color space, or sRGB if that isn't possible.
    static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace?) -> CGContext {
        func make(_ space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        if let colorSpace, colorSpace.model == .rgb, let context = make(colorSpace) { return context }
        return make(CGColorSpace(name: CGColorSpace.sRGB)!)!
    }

    // MARK: Export

    public func render(_ marks: [Mark]) -> CGImage {
        let context = Self.makeContext(width: width, height: height, colorSpace: image.colorSpace)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(marks, in: context)
        return context.makeImage()!
    }
}
