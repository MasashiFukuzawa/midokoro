import AnnotationCore
import AppKit

/// The tab at the bottom. Drag it to hand over the marked-up PNG.
final class DragTab: NSView, NSDraggingSource {
    private let canvas: Canvas
    private let exports: ExportFolder
    var onFailure: (any Error) -> Void = { _ in }
    private var pressed: NSEvent?

    init(canvas: Canvas, exports: ExportFolder) {
        (self.canvas, self.exports) = (canvas, exports)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Drag me")
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ dirtyRect: NSRect) {
        let isReady = canvas.picture != nil
        NSColor(white: isReady ? 0.92 : 0.35, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 3), xRadius: 8, yRadius: 8).fill()
        let label = NSAttributedString(string: "⠿  Drag me", attributes: [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor(white: isReady ? 0.15 : 0.6, alpha: 1)])
        label.draw(at: NSPoint(x: (bounds.width - label.size().width) / 2, y: (bounds.height - label.size().height) / 2))
    }

    /// Writes a real file, which any app can accept as an attachment.
    func export() throws -> URL? {
        guard let png = try canvas.pngData(), let picture = canvas.picture else { return nil }
        return try exports.write(png, named: picture.name + "-marked.png")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed = event }
    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, let picture = canvas.picture else { return }
        pressed = nil
        do {
            guard let file = try export() else { return }
            let scale = min(160 / CGFloat(picture.width), 110 / CGFloat(picture.height))
            let size = NSSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale), point = convert(event.locationInWindow, from: nil)
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            item.setDraggingFrame(NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), contents: NSImage(contentsOf: file))
            beginDraggingSession(with: [item], event: start, source: self)
        } catch { onFailure(error) }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        if !operation.isEmpty { canvas.markExported() }
    }
}
