import AnnotationCore
import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let exports = ExportFolder(root: .applicationSupportDirectory.appending(path: "Exports"))
    private var editors: [EditorWindow] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.exports.removeOld()
        NSApp.mainMenu = makeMenu()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if editors.isEmpty { newEditor() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ application: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        editors.allSatisfy { $0.confirmDiscard() } ? .terminateNow : .terminateCancel
    }
    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach(open) }

    @discardableResult private func newEditor() -> EditorWindow {
        let editor = EditorWindow(exports: Self.exports)
        editor.openInNewWindow = { [weak self] in self?.newEditor().show($0) }
        editor.onClose = { [weak self] closed in
            // Released only after closing has finished.
            DispatchQueue.main.async { self?.editors.removeAll { $0 === closed } }
        }
        if let last = editors.last {
            editor.window.setFrame(last.window.frame.offsetBy(dx: 24, dy: -24), display: false)
        } else {
            editor.window.setFrameAutosaveName("editor")   // Reopens with the last size and position
        }
        editors.append(editor)
        editor.window.makeKeyAndOrderFront(nil)
        return editor
    }

    private func open(_ url: URL) {
        let editor = editors.first { $0.window.isKeyWindow } ?? editors.last ?? newEditor()
        editor.received(Result { try BaseImage(contentsOf: url) })
    }

    @objc private func newWindow(_ sender: Any?) { newEditor() }
    @objc private func openFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach(open) }
    }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title), holder = NSMenuItem()
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem { NSMenuItem(title: title, action: action, keyEquivalent: key) }
        add("Midokoro", [
            item("About Midokoro", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("Hide Midokoro", #selector(NSApplication.hide(_:)), "h"), item("Quit Midokoro", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("File", [
            item("New Window", #selector(newWindow(_:)), "n"), item("Open…", #selector(openFile(_:)), "o"), .separator(),
            item("Save as PNG…", #selector(EditorWindow.savePicture(_:)), "s"), item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add("Edit", [
            item("Undo", #selector(Canvas.undo(_:)), "z"), item("Redo", #selector(Canvas.redo(_:)), "Z"), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Copy Image", #selector(Canvas.copyImage(_:)), "C"), item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Delete", #selector(NSText.delete(_:))), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        return main
    }
}
