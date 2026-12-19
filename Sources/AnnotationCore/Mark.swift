import CoreGraphics
import Foundation

/// One mark on an image, in image pixels with a top-left origin.
public struct Mark: Equatable, Identifiable, Sendable {
    public enum Kind: Sendable, CaseIterable { case arrow, frame, text, mosaic, fill }

    public let id: UUID
    public var kind: Kind
    /// Arrows run from tail to head. Areas use two opposite corners. Text starts at its top left.
    public var start: CGPoint
    public var end: CGPoint
    public var text: String
    /// Text size relative to the default.
    public var textScale: CGFloat = 1

    public init(_ kind: Kind, from start: CGPoint, to end: CGPoint, text: String = "") {
        id = UUID()
        (self.kind, self.start, self.end, self.text) = (kind, start, end, text)
    }

    public var box: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y))
    }

    public mutating func move(by offset: CGSize) {
        start.x += offset.width; start.y += offset.height
        end.x += offset.width; end.y += offset.height
    }

    /// Scales text so its bottom right corner follows the point. The top left stays in place.
    public mutating func resizeText(from frame: CGRect, toward point: CGPoint) {
        let diagonal = frame.width * frame.width + frame.height * frame.height
        guard diagonal > 0 else { return }
        let ratio = ((point.x - frame.minX) * frame.width + (point.y - frame.minY) * frame.height) / diagonal
        textScale = min(5, max(0.4, textScale * ratio))
    }
}

/// The marks and their undo history. A drag counts as a single step.
public struct MarkHistory {
    public private(set) var marks: [Mark] = []
    private var past: [[Mark]] = []
    private var future: [[Mark]] = []
    private var beforeGesture: [Mark]?
    /// Whether anything changed since the last export.
    public private(set) var hasUnsavedChanges = false

    public init() {}
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public mutating func edit(_ change: (inout [Mark]) -> Void) {
        let old = marks
        change(&marks)
        record(old)
    }

    public mutating func preview(_ change: (inout [Mark]) -> Void) {
        if beforeGesture == nil { beforeGesture = marks }
        change(&marks)
    }
    public mutating func finishPreview() {
        if let old = beforeGesture { record(old) }
        beforeGesture = nil
    }
    public mutating func cancelPreview() {
        if let old = beforeGesture { marks = old }
        beforeGesture = nil
    }

    public mutating func undo() {
        guard let previous = past.popLast() else { return }
        future.append(marks)
        marks = previous
        hasUnsavedChanges = true
    }
    public mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(marks)
        marks = next
        hasUnsavedChanges = true
    }
    public mutating func markExported() { hasUnsavedChanges = false }

    private mutating func record(_ old: [Mark]) {
        guard old != marks else { return }
        past.append(old)
        future = []
        hasUnsavedChanges = true
    }
}
