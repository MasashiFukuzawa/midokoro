import AnnotationCore
import AppKit
import Testing
@testable import Midokoro

/// Sends real window events and checks what the user would see.
@Suite(.serialized) final class EditorTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "midokoro-tests-\(UUID().uuidString)")
    let editor: EditorWindow
    var canvas: Canvas { editor.canvas }
    var kinds: [Mark.Kind] { canvas.marks.map(\.kind) }

    init() async throws {
        try await TestHost.start()
        editor = EditorWindow(exports: ExportFolder(root: folder))
        editor.show(Self.picture())
        editor.window.orderBack(nil)   // Mouse events only reach windows that are on screen
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    static func picture(_ name: String = "image") -> BaseImage {
        let context = CGContext(data: nil, width: 800, height: 500, bitsPerComponent: 8, bytesPerRow: 3200, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.9, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 800, height: 500))
        return BaseImage(image: context.makeImage()!, name: name)
    }
    func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) {
        let point = canvas.convert(canvas.toView(CGPoint(x: x, y: y)), to: nil)
        editor.window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
    }
    func click(_ x: CGFloat, _ y: CGFloat, clicks: Int = 1) { send(.leftMouseDown, x, y, clicks: clicks); send(.leftMouseUp, x, y, clicks: clicks) }
    func drag(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) {
        send(.leftMouseDown, a.0, a.1); send(.leftMouseDragged, (a.0 + b.0) / 2, (a.1 + b.1) / 2); send(.leftMouseDragged, b.0, b.1); send(.leftMouseUp, b.0, b.1)
    }
    func press(_ key: String, code: UInt16 = 0) {
        editor.window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: editor.window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
    }
    func isNear(_ point: CGPoint, _ x: CGFloat, _ y: CGFloat) -> Bool { hypot(point.x - x, point.y - y) < 1.5 }
    func write(_ text: String, at x: CGFloat, _ y: CGFloat) {
        click(x, y); canvas.textEditor?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    @Test(arguments: [(100, 80), (6000, 400), (300, 5000)]) func windowSizeStaysFixedAndImageFits(_ width: Int, _ height: Int) {
        let before = editor.window.frame
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        editor.show(BaseImage(image: context.makeImage()!, name: ""))
        let corner = canvas.toView(CGPoint(x: width, y: height)), origin = canvas.toView(.zero)
        #expect(editor.window.frame == before)
        #expect(canvas.bounds.contains(origin) && canvas.bounds.contains(corner))
    }
    @Test func drawsWithEachTool() {
        for (index, y) in [(0, 40), (1, 120), (3, 200), (4, 280)] as [(Int, CGFloat)] { editor.toolButtons[index].performClick(nil); drag((60, y), (260, y + 50)) }
        #expect(kinds == [.frame, .arrow, .mosaic, .fill])
    }
    @Test func switchesToolsWithKeys() {
        press("5"); drag((60, 40), (200, 100)); press("1"); drag((300, 40), (500, 100))
        #expect(kinds == [.fill, .frame])
    }
    @Test func movesAndResizesAfterDrawing() {
        press("2"); drag((100, 400), (300, 300)); drag((200, 350), (220, 370))
        #expect(isNear(canvas.marks[0].start, 120, 420) && isNear(canvas.marks[0].end, 320, 320))
        drag((320, 320), (400, 250))
        #expect(kinds == [.arrow] && isNear(canvas.marks[0].start, 120, 420) && isNear(canvas.marks[0].end, 400, 250))
    }
    @Test func resizingKeepsTheOppositeCorner() {
        drag((100, 100), (300, 200)); drag((100, 100), (50, 60))
        #expect(canvas.marks[0].box.integral.insetBy(dx: -1, dy: -1).contains(CGRect(x: 50, y: 60, width: 250, height: 140)))
    }
    @Test func drawsInsideAFrame() {
        drag((100, 100), (500, 400)); press("2"); drag((200, 200), (400, 300))
        #expect(kinds == [.frame, .arrow])
    }
    @Test func clickWithoutMovingDrawsNothing() {
        click(200, 200); #expect(canvas.marks.isEmpty && !canvas.history.canUndo && !canvas.history.hasUnsavedChanges)
    }
    @Test func commitsTextOnOutsideClickAndDropsEmptyText() {
        press("3"); write("Look here\nline 2", at: 200, 200); click(600, 450)
        #expect(canvas.marks.map(\.text) == ["Look here\nline 2"] && canvas.textEditor == nil)
        write("", at: 600, 100); click(100, 450); #expect(canvas.marks.count == 1)
    }
    @Test func editsTextOnDoubleClick() {
        press("3"); write("typo", at: 200, 200); click(600, 450); press("1")
        click(215, 200); click(215, 200, clicks: 2)
        canvas.textEditor?.string = "fixed"; canvas.commitText()
        #expect(canvas.marks.map(\.text) == ["fixed"])
        canvas.undo(nil); #expect(canvas.marks.map(\.text) == ["typo"])
    }
    @Test func resizesTextByItsCorner() throws {
        press("3"); write("Look here", at: 200, 200); canvas.commitText()
        let picture = try #require(canvas.picture), before = picture.frame(of: canvas.marks[0])
        drag((before.maxX, before.maxY), (before.minX + before.width * 2, before.minY + before.height * 2))
        let larger = picture.frame(of: canvas.marks[0])
        #expect(kinds == [.text] && larger.origin == before.origin)
        #expect(abs(larger.width / before.width - 2) < 0.1 && abs(larger.height / before.height - 2) < 0.1)

        // Editing the words keeps the size.
        click(larger.midX, larger.midY, clicks: 2); canvas.textEditor?.string = "Look"; canvas.commitText()
        #expect(abs(picture.frame(of: canvas.marks[0]).height - larger.height) < 1)
        canvas.undo(nil); canvas.undo(nil); #expect(picture.frame(of: canvas.marks[0]) == before)
    }
    @Test func smallTextCanStillBeMovedAndEdited() throws {
        press("3"); write("A", at: 200, 200); canvas.commitText()
        let picture = try #require(canvas.picture), before = picture.frame(of: canvas.marks[0])
        drag((before.maxX, before.maxY), (before.minX, before.minY))
        let small = picture.frame(of: canvas.marks[0])
        #expect(small.height < before.height / 2)

        drag((small.midX, small.midY), (small.midX + 100, small.midY + 50))
        let moved = picture.frame(of: canvas.marks[0])
        #expect(moved.size == small.size && isNear(moved.origin, small.minX + 100, small.minY + 50))

        click(moved.midX, moved.midY); click(moved.midX, moved.midY, clicks: 2)
        #expect(canvas.textEditor?.string == "A")
    }
    @Test func undoWhileTypingOnlyAffectsTyping() async throws {
        drag((60, 60), (260, 160)); press("3"); write("Look", at: 400, 300)
        canvas.textEditor?.breakUndoCoalescing()
        // Back-to-back input is merged into one undo step, so wait for the group to close.
        while let manager = canvas.textEditor?.undoManager, manager.groupingLevel > 0 { try await Task.sleep(for: .milliseconds(1)) }
        canvas.textEditor?.insertText(" here", replacementRange: NSRange(location: NSNotFound, length: 0))
        canvas.undo(nil)
        #expect(canvas.textEditor?.string == "Look" && kinds == [.frame])
        canvas.commitText(); canvas.undo(nil); #expect(kinds == [.frame])
        canvas.undo(nil); #expect(canvas.marks.isEmpty)
    }
    @Test func deletesWithUndoAndRedo() {
        press("4"); drag((60, 60), (260, 160)); press("2"); click(150, 100); press("\u{7F}", code: 51)
        #expect(canvas.marks.isEmpty)
        canvas.undo(nil); #expect(kinds == [.mosaic]); canvas.redo(nil); #expect(canvas.marks.isEmpty)
    }
    @Test func movesMarksWithAnyTool() {
        drag((100, 100), (300, 200)); press("2"); drag((400, 300), (600, 400)); drag((200, 100), (230, 140))
        #expect(kinds == [.frame, .arrow] && isNear(canvas.marks[0].start, 130, 140))
    }
    @Test func copiesWhileTyping() throws {
        press("3"); write("typing", at: 200, 200); #expect(canvas.textEditor != nil)
        let board = NSPasteboard.withUniqueName(); try canvas.write(to: board)
        #expect(canvas.marks.map(\.text) == ["typing"])
        #expect(try board.data(forType: .png) == canvas.picture?.pngData(canvas.marks))
        #expect(!canvas.history.hasUnsavedChanges && !editor.window.isDocumentEdited)
    }
    @Test func draggedFileMatchesTheExport() throws {
        drag((60, 60), (260, 160))
        let file = try #require(try editor.dragTab.export())
        #expect(try Data(contentsOf: file) == canvas.picture?.pngData(canvas.marks) && file.lastPathComponent == "image-marked.png")
    }
    @Test func pastingOpensANewWindowIfNeeded() throws {
        drag((60, 60), (260, 160)); var opened: [BaseImage] = []; editor.openInNewWindow = { opened.append($0) }
        let board = NSPasteboard.withUniqueName(); board.clearContents(); board.setData(try Self.picture().pngData([]), forType: .png)
        #expect(canvas.read(board) && opened.count == 1 && kinds == [.frame])
    }
    @Test func namesPastedImagesWithLocalTime() throws {
        let clock = DateFormatter(); clock.locale = Locale(identifier: "en_US_POSIX"); clock.dateFormat = "yyyy-MM-dd HHmm"
        let empty = EditorWindow(exports: ExportFolder(root: folder)), board = NSPasteboard.withUniqueName(), before = clock.string(from: .now)
        board.clearContents(); board.setData(try Self.picture().pngData([]), forType: .png); #expect(empty.canvas.read(board))
        let name = empty.window.title
        #expect(name.hasPrefix("Image " + before) || name.hasPrefix("Image " + clock.string(from: .now)))
    }
    @Test func pastedFileKeepsItsName() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "figure.png"); try Self.picture().pngData([]).write(to: url)
        let empty = EditorWindow(exports: ExportFolder(root: folder)), board = NSPasteboard.withUniqueName()
        board.clearContents(); board.writeObjects([url as NSURL])
        #expect(empty.canvas.read(board) && empty.window.title == "figure" && empty.canvas.picture?.width == 800)
    }
    @Test func explainsWhyAFileWasRefused() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "note.txt"); try Data("text".utf8).write(to: url)
        let empty = EditorWindow(exports: ExportFolder(root: folder)), board = NSPasteboard.withUniqueName(); var reason: String?
        empty.onFailure = { reason = $0.localizedDescription }; board.clearContents(); board.writeObjects([url as NSURL]); _ = empty.canvas.read(board)
        #expect(empty.canvas.picture == nil && reason == "This isn’t an image")
    }
}
