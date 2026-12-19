import AnnotationCore
import AppKit

/// Shows the image and handles drawing on it.
final class Canvas: NSView {
    var picture: BaseImage? { didSet { needsDisplay = true } }
    private(set) var history = MarkHistory()
    var marks: [Mark] { history.marks }
    var tool = Mark.Kind.frame {
        didSet {
            commitText()
            if tool != oldValue { selection = nil }
            changed()
        }
    }
    private(set) var selection: Mark.ID?
    var selected: Mark? { marks.first { $0.id == selection } }
    private(set) var textEditor: NSTextView?
    private var editingMark: Mark?

    /// The tool, the selection or the unsaved state changed.
    var onChange: () -> Void = {}
    /// An image was pasted or dropped.
    var onReceive: (Result<BaseImage, any Error>) -> Void = { _ in }

    private enum Grip { case drawing, moving, start, end, corner(opposite: CGPoint), textSize }
    private var grip: Grip?
    /// Keeps the handle of a text outside it, in screen points, so small text can still be clicked.
    private let textGripOffset: CGFloat = 6
    private var lastPoint = CGPoint.zero
    private let promiseQueue = OperationQueue()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Image")
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    private func changed() {
        needsDisplay = true
        onChange()
    }

    // MARK: Coordinates

    /// Screen points per image pixel. Never larger than actual size.
    private var zoom: CGFloat {
        guard let picture else { return 1 }
        return max(0.01, min((bounds.width - 40) / CGFloat(picture.width), (bounds.height - 40) / CGFloat(picture.height), max(0.25, 72 / picture.dpi)))
    }
    private var origin: CGPoint {
        guard let picture else { return .zero }
        return CGPoint(x: ((bounds.width - CGFloat(picture.width) * zoom) / 2).rounded(), y: ((bounds.height - CGFloat(picture.height) * zoom) / 2).rounded())
    }
    func toPicture(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - origin.x) / zoom, y: (point.y - origin.y) / zoom) }
    func toView(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * zoom + origin.x, y: point.y * zoom + origin.y) }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        layoutTextEditor()
        needsDisplay = true
    }

    // MARK: Display

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.13, alpha: 1).setFill()
        bounds.fill()
        guard let picture, let context = NSGraphicsContext.current?.cgContext else { return drawGuide() }
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: zoom, y: zoom)
        context.clip(to: picture.bounds)
        picture.draw(marks.filter { $0.id != editingMark?.id }, in: context, zoom: zoom * (window?.backingScaleFactor ?? 2))
        context.restoreGState()
        if let selected, textEditor == nil { drawSelection(selected, in: picture) }
    }

    private func drawGuide() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineSpacing = 8
        let guide = NSAttributedString(string: "Paste with ⌘V, or drop an image", attributes: [
            .font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor(white: 0.75, alpha: 1), .paragraphStyle: style,
        ])
        let size = guide.size()
        guide.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
    }

    private func drawSelection(_ mark: Mark, in picture: BaseImage) {
        NSColor.controlAccentColor.setStroke()
        NSColor.white.setFill()
        if mark.kind != .arrow {
            let frame = picture.frame(of: mark)
            let outline = NSBezierPath(rect: NSRect(origin: toView(frame.origin), size: NSSize(width: frame.width * zoom, height: frame.height * zoom)).insetBy(dx: -3, dy: -3))
            outline.setLineDash([4, 3], count: 2, phase: 0)
            outline.stroke()
        }
        for (point, _) in grips(of: mark, in: picture) {
            let center = toView(point), dot = NSBezierPath(ovalIn: NSRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
            dot.fill()
            dot.lineWidth = 2
            dot.stroke()
        }
    }

    // MARK: Hit testing

    private func grips(of mark: Mark, in picture: BaseImage) -> [(CGPoint, Grip)] {
        switch mark.kind {
        case .text:
            let frame = picture.frame(of: mark), offset = textGripOffset / zoom
            return [(CGPoint(x: frame.maxX + offset, y: frame.maxY + offset), .textSize)]
        case .arrow: return [(mark.start, .start), (mark.end, .end)]
        case .frame, .mosaic, .fill:
            let box = mark.box
            let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
            return corners.indices.map { (corners[$0], .corner(opposite: corners[($0 + 2) % 4])) }
        }
    }

    private func isHit(_ mark: Mark, at point: CGPoint, in picture: BaseImage) -> Bool {
        let reach = 7 / zoom, frame = picture.frame(of: mark)
        switch mark.kind {
        case .text, .mosaic, .fill: return frame.insetBy(dx: -reach / 2, dy: -reach / 2).contains(point)
        case .frame:   // Only the border counts, so you can draw inside it
            let edge = reach + picture.lineWidth(of: mark) / 2
            return frame.insetBy(dx: -edge, dy: -edge).contains(point) && !frame.insetBy(dx: edge, dy: edge).contains(point)
        case .arrow:
            let dx = mark.end.x - mark.start.x, dy = mark.end.y - mark.start.y
            let along = max(0, min(1, ((point.x - mark.start.x) * dx + (point.y - mark.start.y) * dy) / max(1, dx * dx + dy * dy)))
            return hypot(point.x - mark.start.x - along * dx, point.y - mark.start.y - along * dy) < reach + picture.lineWidth(of: mark)
        }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let picture else { return }
        let wasEditingText = textEditor != nil
        commitText()
        let point = toPicture(convert(event.locationInWindow, from: nil))
        lastPoint = point
        grip = nil

        // Pressing an existing mark grabs it.
        if let selected, let near = grips(of: selected, in: picture).first(where: { hypot($0.0.x - point.x, $0.0.y - point.y) < 10 / zoom }) { grip = near.1; return }
        if let hit = marks.last(where: { isHit($0, at: point, in: picture) }) {
            selection = hit.id
            if hit.kind == .text, event.clickCount == 2 { beginText(hit) } else { grip = .moving }
            return changed()
        }
        selection = nil
        defer { changed() }
        guard picture.bounds.insetBy(dx: -20 / zoom, dy: -20 / zoom).contains(point) else { return }
        if tool == .text {
            // Clicking outside while typing only commits the text.
            if !wasEditingText {
                var mark = Mark(.text, from: point, to: point)
                mark.start.y -= picture.font(of: mark).pointSize * 0.6
                beginText(mark)
            }
            return
        }
        let mark = Mark(tool, from: point, to: point)
        history.preview { $0.append(mark) }
        selection = mark.id
        grip = .drawing
    }

    override func mouseDragged(with event: NSEvent) {
        guard let picture, let grip, let index = marks.firstIndex(where: { $0.id == selection }) else { return }
        let point = toPicture(convert(event.locationInWindow, from: nil))
        let offset = CGSize(width: point.x - lastPoint.x, height: point.y - lastPoint.y)
        history.preview { marks in
            switch grip {
            case .drawing, .end: marks[index].end = point
            case .start: marks[index].start = point
            case .corner(let opposite): (marks[index].start, marks[index].end) = (opposite, point)
            case .moving: marks[index].move(by: offset)
            case .textSize:
                let corner = CGPoint(x: point.x - textGripOffset / zoom, y: point.y - textGripOffset / zoom)
                marks[index].resizeText(from: picture.frame(of: marks[index]), toward: corner)
            }
        }
        lastPoint = point
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { grip = nil; changed() }
        if case .drawing? = grip, let drawn = selected, hypot(drawn.start.x - drawn.end.x, drawn.start.y - drawn.end.y) * zoom < 5 {
            history.cancelPreview()   // A click without movement draws nothing
            selection = nil
        } else {
            history.finishPreview()
        }
    }

    // MARK: Keys and menus

    static let toolKeys: [(key: String, tool: Mark.Kind)] = [("1", .frame), ("2", .arrow), ("3", .text), ("4", .mosaic), ("5", .fill)]

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .delete?, .deleteForward?, .backspace?: return delete(nil)
        default: break
        }
        if event.keyCode == 53 { selection = nil; return changed() }   // esc
        if let match = Self.toolKeys.first(where: { $0.key == event.charactersIgnoringModifiers }) { tool = match.tool; return }
        super.keyDown(with: event)
    }

    /// While typing, this only undoes the typing.
    @objc func undo(_ sender: Any?) {
        if let textEditor { textEditor.undoManager?.undo(); return }
        history.undo()
        dropMissingSelection()
    }
    @objc func redo(_ sender: Any?) {
        if let textEditor { textEditor.undoManager?.redo(); return }
        history.redo()
        dropMissingSelection()
    }
    private func dropMissingSelection() {
        if selected == nil { selection = nil }
        changed()
    }
    @objc func delete(_ sender: Any?) {
        guard let id = selection else { return }
        history.edit { $0.removeAll { $0.id == id } }
        selection = nil
        changed()
    }
    @objc func copy(_ sender: Any?) { copyImage(sender) }
    /// Copies the whole image, even while typing.
    @objc func copyImage(_ sender: Any?) {
        guard picture != nil else { return }
        do { try write(to: .general) } catch { onReceive(.failure(error)) }
    }
    @objc func paste(_ sender: Any?) {
        if !read(.general) { onReceive(.failure(NoImageError())) }
    }

    // MARK: Import and export

    /// Commits any text being typed first.
    func pngData() throws -> Data? {
        commitText()
        return try picture?.pngData(marks)
    }

    func markExported() {
        history.markExported()
        onChange()
    }

    func write(to pasteboard: NSPasteboard) throws {
        guard let png = try pngData() else { return }
        pasteboard.prepareForNewContents(with: .currentHostOnly)   // Not shared with other devices
        pasteboard.setData(png, forType: .png)
        if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation { pasteboard.setData(tiff, forType: .tiff) }
        markExported()
    }

    func read(_ pasteboard: NSPasteboard) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            for url in urls { onReceive(Result { try BaseImage(contentsOf: url) }) }
        } else if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            let name = "Image " + Date.now.formatted(Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeSeparator: .omitted, timeZone: .current).year().month().day().time(includingFractionalSeconds: false))
            onReceive(Result { try BaseImage(data: data, name: name) })
        } else if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty {
            receive(promises)
        } else {
            return false
        }
        return true
    }

    /// The source app writes the file only after the drop, as Slack does. It is deleted once read.
    private func receive(_ promises: [NSFilePromiseReceiver]) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return onReceive(.failure(error)) }
        let received: @Sendable (URL, (any Error)?) -> Void = { url, error in
            let data = Result { if let error { throw error }; return try Data(contentsOf: url) }
            try? FileManager.default.removeItem(at: url)
            let name = url.deletingPathExtension().lastPathComponent
            Task { @MainActor in self.onReceive(Result { try BaseImage(data: data.get(), name: name) }) }
        }
        for promise in promises { promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promiseQueue, reader: received) }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { sender.draggingSource is DragTab ? [] : .copy }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { read(sender.draggingPasteboard) }
}

struct NoImageError: LocalizedError {
    var errorDescription: String? { "There’s no image on the clipboard" }
}

extension Canvas: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): textEditor.map { $0.undoManager?.canUndo == true } ?? history.canUndo
        case #selector(redo(_:)): textEditor.map { $0.undoManager?.canRedo == true } ?? history.canRedo
        case #selector(delete(_:)): selection != nil
        case #selector(copy(_:)), #selector(copyImage(_:)): picture != nil
        default: true
        }
    }
}

// MARK: - Text input

extension Canvas: NSTextViewDelegate {
    private func beginText(_ mark: Mark) {
        editingMark = mark
        selection = nil
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        editor.delegate = self
        editor.isRichText = false
        editor.allowsUndo = true
        editor.backgroundColor = .white.withAlphaComponent(0.75)
        editor.insertionPointColor = BaseImage.red
        // Keep the text exactly as typed.
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        // Grow with the text instead of wrapping.
        let unlimited = NSSize(width: 1e6, height: 1e6)
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.size = unlimited
        editor.maxSize = unlimited
        editor.isHorizontallyResizable = true
        editor.string = mark.text
        editor.textColor = BaseImage.red
        addSubview(editor)
        textEditor = editor
        layoutTextEditor()
        window?.makeFirstResponder(editor)
        editor.undoManager?.removeAllActions()
        editor.selectAll(nil)
        changed()
    }

    private func layoutTextEditor() {
        guard let textEditor, let editingMark, let picture, let container = textEditor.textContainer else { return }
        let font = picture.font(of: editingMark), shown = font.pointSize * zoom
        textEditor.font = NSFont(descriptor: font.fontDescriptor, size: shown)
        textEditor.setFrameOrigin(toView(editingMark.start))
        textEditor.layoutManager?.ensureLayout(for: container)
        let used = textEditor.layoutManager?.usedRect(for: container).size ?? .zero
        textEditor.setFrameSize(NSSize(width: max(24, used.width + 6), height: max(shown * 1.25, used.height)))
    }

    func textDidChange(_ notification: Notification) { layoutTextEditor() }

    /// Esc commits the text. Esc pressed during IME conversion doesn't reach here.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        commitText()
        return true
    }

    func commitText() {
        guard let textEditor, var mark = editingMark else { return }
        (self.textEditor, editingMark) = (nil, nil)
        textEditor.undoManager?.removeAllActions()   // Drop undo steps that point to the removed editor
        mark.text = textEditor.string.trimmingCharacters(in: .newlines)
        if window?.firstResponder === textEditor { window?.makeFirstResponder(self) }
        textEditor.removeFromSuperview()
        history.edit { marks in
            let index = marks.firstIndex { $0.id == mark.id }
            switch (index, mark.text.isEmpty) {
            case (let index?, true): marks.remove(at: index)
            case (let index?, false): marks[index] = mark
            case (nil, false): marks.append(mark)
            case (nil, true): break
            }
        }
        selection = mark.text.isEmpty ? nil : mark.id
        changed()
    }
}
