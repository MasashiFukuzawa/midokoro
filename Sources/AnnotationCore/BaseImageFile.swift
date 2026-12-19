import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageError: LocalizedError, Equatable {
    case notAnImage
    case tooLarge
    case exportFailed
    case wouldOverwriteSource

    public var errorDescription: String? {
        switch self {
        case .notAnImage: "This isn’t an image"
        case .tooLarge: "This image is too large"
        case .exportFailed: "Couldn’t export the image"
        case .wouldOverwriteSource: "The original image can’t be overwritten"
        }
    }
}

extension BaseImage {
    /// Larger images could exhaust memory, so they are refused before decoding.
    static let maxPixels = 150_000_000

    public convenience init(contentsOf url: URL, availability: FileAvailability = .system) throws {
        try self.init(data: Data(contentsOf: availability.readableFile(at: url)), name: url.deletingPathExtension().lastPathComponent, source: url)
    }

    public convenience init(data: Data, name: String, source: URL? = nil) throws {
        guard let file = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { throw ImageError.notAnImage }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixels <= Self.maxPixels else { throw ImageError.tooLarge }
        let isUpright = (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1
        let upright = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ] as CFDictionary
        guard let image = isUpright ? CGImageSourceCreateImageAtIndex(file, 0, nil) : CGImageSourceCreateThumbnailAtIndex(file, 0, upright)
        else { throw ImageError.notAnImage }
        self.init(image: image, name: name, dpi: properties[kCGImagePropertyDPIWidth] as? CGFloat ?? 72, source: source)
    }

    /// Used for copying, saving and dragging. Leaves out the original's metadata.
    public func pngData(_ marks: [Mark]) throws -> Data {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw ImageError.exportFailed }
        CGImageDestinationAddImage(file, render(marks), [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { throw ImageError.exportFailed }
        return data as Data
    }

    public func save(_ marks: [Mark], to url: URL) throws {
        guard !isSource(url) else { throw ImageError.wouldOverwriteSource }
        try pngData(marks).write(to: url, options: .atomic)
    }

    private func isSource(_ url: URL) -> Bool {
        guard let source else { return false }
        if source.resolvingSymlinksInPath().standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL { return true }
        func identity(_ url: URL) -> (any NSObjectProtocol)? {
            try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        }
        guard let a = identity(source), let b = identity(url) else { return false }
        return a.isEqual(b)
    }
}

/// Holds dragged PNGs for 24 hours, since the receiving app may read them later.
public struct ExportFolder {
    private let root: URL
    public init(root: URL) { self.root = root }

    public func write(_ data: Data, named name: String) throws -> URL {
        let folder = root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try data.write(to: file)
        return file
    }

    public func removeOld(olderThan age: TimeInterval = 24 * 60 * 60, now: Date = .now) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            guard let made = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate, now.timeIntervalSince(made) >= age else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
