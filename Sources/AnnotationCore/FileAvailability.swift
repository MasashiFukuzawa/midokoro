import Foundation

/// Why a file was refused. Files that would cause network traffic are refused before reading.
public enum FileRefusal: LocalizedError, Equatable {
    case automaticDownloadIsOn
    case notOnThisMac(String)
    case notDownloaded(String)

    public var errorDescription: String? {
        switch self {
        case .automaticDownloadIsOn: "Couldn’t turn off automatic downloads"
        case .notOnThisMac(let name): "“\(name)” is on a network drive"
        case .notDownloaded(let name): "“\(name)” isn’t downloaded"
        }
    }
}

/// Checks whether a file can be read without network traffic.
public struct FileAvailability: Sendable {
    var isOnLocalVolume: @Sendable (URL) throws -> Bool
    var isDownloaded: @Sendable (URL) -> Bool

    public init(isOnLocalVolume: @escaping @Sendable (URL) throws -> Bool, isDownloaded: @escaping @Sendable (URL) -> Bool) {
        self.isOnLocalVolume = isOnLocalVolume
        self.isDownloaded = isDownloaded
    }

    public static let system = FileAvailability(
        isOnLocalVolume: { try $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true },
        isDownloaded: { url in
            var info = stat()
            return lstat(url.path, &info) != 0 || info.st_flags & UInt32(SF_DATALESS) == 0
        }
    )

    /// Stops macOS from downloading cloud files when this process reads them. Call first thing at launch.
    @discardableResult public static func turnOffAutomaticDownloads() -> Bool { automaticDownloadIsOff }
    private static let automaticDownloadIsOff = setiopolicy_np(
        IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0

    /// Folders are checked all the way down, and refused if any file needs the network.
    /// Returns the file to read, with links resolved. Read only what this returns.
    public func readableFile(at url: URL) throws -> URL {
        guard Self.turnOffAutomaticDownloads() else { throw FileRefusal.automaticDownloadIsOn }
        let url = url.resolvingSymlinksInPath()
        guard try isOnLocalVolume(url) else { throw FileRefusal.notOnThisMac(url.lastPathComponent) }
        guard isDownloaded(url) else { throw FileRefusal.notDownloaded(url.lastPathComponent) }
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { return url }
        let contents = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        while let child = contents?.nextObject() as? URL {
            guard isDownloaded(child) else { throw FileRefusal.notDownloaded(child.lastPathComponent) }
        }
        return url
    }
}
