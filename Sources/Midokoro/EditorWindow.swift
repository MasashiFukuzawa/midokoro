import AnnotationCore
import AppKit
import UniformTypeIdentifiers

/// A window for marking up one image.
final class EditorWindow: NSResponder, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    let canvas = Canvas(frame: .zero)
    let dragTab: DragTab
    private(set) var toolButtons: [ToolButton] = []
    private let root = RootView()

    /// Another image arrived while this window already had one.
    var openInNewWindow: (BaseImage) -> Void = { _ in }
    var onClose: (EditorWindow) -> Void = { _ in }
    var onFailure: ((any Error) -> Void)?

    init(exports: ExportFolder) {
        dragTab = DragTab(canvas: canvas, exports: exports)
        super.init()
        let tools = [("Frame", "rectangle"), ("Arrow", "arrow.up.right"), ("Text", "textformat"), ("Mosaic", "checkerboard.rectangle"), ("Fill", "rectangle.fill")]
        toolButtons = zip(tools, Canvas.toolKeys).map { tool, shortcut in
            ToolButton(help: "\(tool.0) (\(shortcut.key))", symbol: tool.1) { [weak self] in self?.canvas.tool = shortcut.tool }
        }
        for view in [canvas, dragTab] + toolButtons { root.addSubview(view) }
        root.onLayout = { [weak self] in self?.layout($0) }

        window.title = "Midokoro"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 560, height: 440)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.2, alpha: 1)
        window.contentView = root
        window.delegate = self
        window.nextResponder = self   // Receives "Save" from the menu
        window.center()
        window.makeFirstResponder(canvas)

        canvas.onChange = { [weak self] in self?.refresh() }
        canvas.onReceive = { [weak self] in self?.received($0) }
        dragTab.onFailure = { [weak self] in self?.report($0) }
        layout(root.bounds.size)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    private func layout(_ size: NSSize) {
        canvas.frame = NSRect(x: 48, y: 0, width: size.width - 48, height: size.height - 36)
        dragTab.frame = NSRect(x: 48 + (size.width - 48 - 180) / 2, y: size.height - 34, width: 180, height: 32)
        for (index, button) in toolButtons.enumerated() { button.frame = NSRect(x: 6, y: 12 + index * 38, width: 36, height: 32) }
    }

    private func refresh() {
        for (button, entry) in zip(toolButtons, Canvas.toolKeys) { button.isOn = entry.tool == canvas.tool }
        dragTab.needsDisplay = true
        window.isDocumentEdited = canvas.history.hasUnsavedChanges
    }

    // MARK: Receiving images

    /// Opens a new window rather than replacing the current image.
    func received(_ result: Result<BaseImage, any Error>) {
        switch result {
        case .success(let picture): if canvas.picture == nil { show(picture) } else { openInNewWindow(picture) }
        case .failure(let error): report(error)
        }
    }

    func show(_ picture: BaseImage) {
        canvas.picture = picture
        window.title = picture.name
        refresh()
    }

    private func report(_ error: any Error) {
        if let onFailure { return onFailure(error) }
        let alert = NSAlert()
        alert.messageText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }

    // MARK: Saving and closing

    @objc func savePicture(_ sender: Any?) {
        guard let picture = canvas.picture else { return NSSound.beep() }
        canvas.commitText()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = picture.name + "-marked.png"
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            panel.orderOut(nil)
            do {
                try picture.save(canvas.marks, to: url)
                canvas.markExported()
            } catch { report(error) }
        }
    }

    /// Asks only when there are marks that were never copied, saved or dragged out.
    func confirmDiscard() -> Bool {
        canvas.commitText()
        guard canvas.history.hasUnsavedChanges else { return true }
        window.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Discard your changes?"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmDiscard() }
    func windowWillClose(_ notification: Notification) { onClose(self) }
}

private final class RootView: NSView {
    var onLayout: (NSSize) -> Void = { _ in }
    override var isFlipped: Bool { true }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        onLayout(size)
    }
}

final class ToolButton: NSButton {
    private let onPress: () -> Void
    var isOn = false {
        didSet {
            layer?.backgroundColor = isOn ? NSColor.controlAccentColor.cgColor : nil
            setAccessibilityValue(isOn ? "Selected" : "")
        }
    }

    init(help: String, symbol: String? = nil, title: String = "", onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7
        refusesFirstResponder = true
        toolTip = help
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?.withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
            imagePosition = .imageOnly
            contentTintColor = .white
        } else {
            attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.white, .font: NSFont.boldSystemFont(ofSize: 13)])
        }
        setAccessibilityLabel(help)
        target = self
        action = #selector(press)
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func press() { onPress() }
}
