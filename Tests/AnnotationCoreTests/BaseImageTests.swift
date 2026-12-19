import AnnotationCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// 8-bit RGBA pixels, indexed from the top left
struct Pixels: Equatable {
    let width: Int, height: Int
    var bytes: [UInt8]

    init(_ image: CGImage) {
        (width, height) = (image.width, image.height)
        bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                      space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(image, in: area)
        }
    }
    /// An image where every pixel differs
    init(noise width: Int, _ height: Int, alpha: UInt8 = 255) {
        (self.width, self.height) = (width, height)
        var state: UInt32 = 7
        bytes = (0..<width * height * 4).map { index in
            if index % 4 == 3 { return alpha }
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(UInt32(state >> 24) * UInt32(alpha) / 255)
        }
    }
    subscript(x: Int, y: Int) -> [UInt8] {
        get { Array(bytes[((y * width + x) * 4)..<((y * width + x) * 4 + 4)]) }
        set { bytes.replaceSubrange(((y * width + x) * 4)..<((y * width + x) * 4 + 4), with: newValue) }
    }
    var image: CGImage {
        var copy = bytes
        return copy.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
    }
}

func mark(_ kind: Mark.Kind, _ area: CGRect) -> Mark {
    Mark(kind, from: area.origin, to: CGPoint(x: area.maxX, y: area.maxY))
}

@Suite struct HidingTests {
    let original = Pixels(noise: 400, 300)
    let area = CGRect(x: 100.4, y: 80.6, width: 123.3, height: 91.7)   // Starts partway through a pixel

    /// Everything inside is hidden, and no pixel outside changes
    func check(_ result: Pixels, inside: (Int, Int) -> Bool) {
        var insideOK = true, outsideOK = true
        for y in 0..<result.height { for x in 0..<result.width {
            if area.integral.contains(CGPoint(x: x, y: y)) { insideOK = insideOK && inside(x, y) } else { outsideOK = outsideOK && result[x, y] == original[x, y] }
        } }
        #expect(insideOK); #expect(outsideOK)
    }

    @Test func fillIsSolidBlackToTheEdge() {
        let result = Pixels(BaseImage(image: original.image, name: "").render([mark(.fill, area)]))
        check(result) { result[$0, $1] == [0, 0, 0, 255] }
    }

    @Test func mosaicHasOneColorPerBlock() {
        let picture = BaseImage(image: original.image, name: ""), block = picture.mosaicBlock
        let result = Pixels(picture.render([mark(.mosaic, area)]))
        check(result) { x, y in
            result[x, y] == result[max(Int(area.integral.minX), x / block * block), max(Int(area.integral.minY), y / block * block)]
        }
    }

    @Test func mosaicHidesTranslucentImages() {
        let picture = BaseImage(image: Pixels(noise: 400, 300, alpha: 128).image, name: ""), block = picture.mosaicBlock
        let result = Pixels(picture.render([mark(.mosaic, CGRect(x: 0, y: 0, width: 400, height: 300))]))
        #expect((0..<300).allSatisfy { y in (0..<400).allSatisfy { x in result[x, y] == result[x / block * block, y / block * block] } })
    }

    /// Two images that differ only under the fill must export identically. Otherwise hidden content leaks.
    @Test(arguments: [
        ("fill only", ["F"]), ("mosaic on top", ["F", "M"]), ("mosaic below", ["M", "F"]),
        ("partly overlapping mosaic", ["F", "P"]), ("partly overlapping mosaic first", ["P", "F"]), ("with text", ["F", "T", "M"]),
    ])
    func filledContentNeverLeaks(_ name: String, _ order: [String]) {
        let secret = CGRect(x: 150, y: 100, width: 120, height: 70)
        var changed = original
        for y in 100..<170 { for x in 150..<270 { changed[x, y] = [255, 255, 255, 255] } }
        let marks = order.map { key in
            switch key {
            case "F": mark(.fill, secret)
            case "M": mark(.mosaic, secret.insetBy(dx: -40, dy: -40))
            case "P": mark(.mosaic, CGRect(x: 250, y: 130, width: 100, height: 100))
            default: Mark(.text, from: CGPoint(x: 160, y: 110), to: .zero, text: "text")
            }
        }
        #expect(Pixels(BaseImage(image: original.image, name: "").render(marks)) == Pixels(BaseImage(image: changed.image, name: "").render(marks)))
    }
}

@Suite struct LineWidthTests {
    /// How many pixels a vertical line at `x` crosses that the mark painted red
    func redPixels(_ mark: Mark, atX x: Int) -> Int {
        let white = Pixels(BaseImage(image: Pixels(noise: 1000, 800, alpha: 0).image, name: "").render([mark]))
        return (0..<white.height).count { let pixel = white[x, $0]; return pixel[0] > 200 && pixel[3] > 200 }
    }

    @Test func largerFramesHaveThickerLines() {
        let widths = [60, 200, 500].map { redPixels(mark(.frame, CGRect(x: 100, y: 100, width: $0, height: $0)), atX: 100 + $0 / 2) }
        #expect(widths[0] > 0 && widths[0] < widths[1] && widths[1] < widths[2])
    }
    @Test(arguments: [8, 12, 24]) func thinFramesKeepTheirInsideVisible(_ height: Int) {
        let image = BaseImage(image: Pixels(noise: 1000, 800, alpha: 0).image, name: "")
        let result = Pixels(image.render([mark(.frame, CGRect(x: 100, y: 100, width: 600, height: height))]))
        let covered = (100..<100 + height).count { result[400, $0][0] > 200 && result[400, $0][3] > 200 }
        #expect(covered > 0 && covered <= height / 2)
    }
    @Test func longerArrowsAreThicker() {   // Measured on the shaft
        let widths = [80, 250, 600].map { redPixels(Mark(.arrow, from: CGPoint(x: 100, y: 400), to: CGPoint(x: 100 + $0, y: 400)), atX: 100 + $0 / 4) }
        #expect(widths[0] > 0 && widths[0] < widths[1] && widths[1] < widths[2])
    }
}

@Suite final class ImageFileTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "picture-tests-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// A rotated photo with a location and a camera model
    func photo() throws -> URL {
        let url = folder.appending(path: "photo.jpg")
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, Pixels(noise: 400, 300).image, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Phone"],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(file))
        return url
    }
    func properties(_ data: Data) throws -> [CFString: Any] {
        let file = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any])
    }

    @Test func exportWithoutMarksIsIdentical() throws {
        let original = Pixels(noise: 400, 300)
        let data = try BaseImage(image: original.image, name: "", dpi: 144).pngData([])
        let reopened = try BaseImage(data: data, name: "")
        #expect(Pixels(reopened.image) == original)
        #expect(abs(reopened.dpi - 144) < 0.1)
    }

    @Test func opensUprightAndExportsWithoutMetadata() throws {
        let url = try photo(), picture = try BaseImage(contentsOf: url)
        #expect((picture.width, picture.height) == (300, 400))
        try #expect(properties(Data(contentsOf: url))[kCGImagePropertyGPSDictionary] != nil)
        let exported = try properties(picture.pngData([]))
        #expect(exported[kCGImagePropertyGPSDictionary] == nil)
        #expect((exported[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)
    }

    @Test func refusesToOverwriteTheOriginal() throws {
        let url = try photo(), before = try Data(contentsOf: url), picture = try BaseImage(contentsOf: url)
        let link = folder.appending(path: "alias.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        for target in [url, link] { #expect(throws: ImageError.wouldOverwriteSource) { try picture.save([], to: target) } }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func savesUnderAnotherName() throws {
        let picture = try BaseImage(contentsOf: photo()), target = folder.appending(path: "photo-marked.png")
        let marks = [mark(.frame, CGRect(x: 10, y: 10, width: 100, height: 80))]
        try picture.save(marks, to: target)
        #expect(try Data(contentsOf: target) == picture.pngData(marks))
    }

    @Test func refusesHugeImages() throws {
        let width = 20_000, height = 10_000   // 200 megapixels, 1 bit each
        let provider = try #require(CGDataProvider(data: Data(count: width / 8 * height) as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: width / 8, space: CGColorSpaceCreateDeviceGray(),
                                         bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let data = NSMutableData(), file = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        #expect(CGImageDestinationFinalize(file))
        #expect(throws: ImageError.tooLarge) { try BaseImage(data: data as Data, name: "") }
    }

    @Test func refusesNonImages() throws {
        #expect(throws: ImageError.notAnImage) { try BaseImage(data: Data("text".utf8), name: "") }
    }

    @Test func refusesNetworkAndCloudImages() throws {
        let url = try photo()
        #expect(throws: FileRefusal.notOnThisMac("photo.jpg")) { try BaseImage(contentsOf: url, availability: FileAvailability(isOnLocalVolume: { _ in false }, isDownloaded: { _ in true })) }
        #expect(throws: FileRefusal.notDownloaded("photo.jpg")) { try BaseImage(contentsOf: url, availability: FileAvailability(isOnLocalVolume: { _ in true }, isDownloaded: { _ in false })) }
    }

    @Test func checksTheTargetOfALink() throws {
        let link = folder.appending(path: "link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: photo())
        let onlyLinksAreLocal = FileAvailability(isOnLocalVolume: { $0.lastPathComponent == "link.png" }, isDownloaded: { _ in true })
        #expect(throws: FileRefusal.notOnThisMac("photo.jpg")) { try BaseImage(contentsOf: link, availability: onlyLinksAreLocal) }
    }

    @Test func deletesDraggedFilesAfter24Hours() throws {
        let exports = ExportFolder(root: folder.appending(path: "exports")), file = try exports.write(Data("x".utf8), named: "image.png")
        exports.removeOld(now: .now.addingTimeInterval(23 * 3600)); #expect(FileManager.default.fileExists(atPath: file.path))
        exports.removeOld(now: .now.addingTimeInterval(25 * 3600)); #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite struct HistoryTests {
    let a = mark(.frame, CGRect(x: 0, y: 0, width: 10, height: 10))

    @Test func undoesAndRedoes() {
        var history = MarkHistory()
        history.edit { $0.append(a) }; let one = history.marks
        history.edit { $0.removeAll() }
        history.undo(); #expect(history.marks == one)
        history.undo(); #expect(history.marks.isEmpty && !history.canUndo)
        history.redo(); history.redo(); #expect(history.marks.isEmpty && !history.canRedo)
    }
    @Test func undoesADragInOneStep() {
        var history = MarkHistory()
        history.edit { $0.append(a) }
        for _ in 0..<5 { history.preview { $0[0].move(by: CGSize(width: 3, height: 0)) } }
        history.finishPreview(); #expect(history.marks[0].start.x == 15)
        history.undo(); #expect(history.marks == [a])
    }
    @Test func tracksUnsavedChanges() {
        var history = MarkHistory()
        history.edit { $0.append(a) }; #expect(history.hasUnsavedChanges)
        history.markExported(); #expect(!history.hasUnsavedChanges)
        history.undo(); #expect(history.hasUnsavedChanges)
    }
}
