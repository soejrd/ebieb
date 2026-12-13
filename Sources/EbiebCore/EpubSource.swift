import Foundation

/// The shapes in which an ePub turns up: a normal file, a zip that is really an ePub,
/// or a folder (some sites and browsers unpack it, and Apple Books exports that way).
public enum EpubSource: Sendable {
    case file, folder

    public init?(_ url: URL) {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let isNamedEpub = ["epub", "kepub"].contains(url.pathExtension.lowercased())
        if isFolder {
            guard FileManager.default.fileExists(atPath: url.appending(path: "META-INF/container.xml").path) else { return nil }
            self = .folder
        } else if isNamedEpub {
            self = .file
        } else if url.pathExtension.lowercased() == "zip", let zip = try? ZipReader(url: url), zip.contains("META-INF/container.xml") {
            self = .file
        } else { return nil }
    }

    /// Makes a normal ePub file out of a folder. `mimetype` has to come first, uncompressed.
    static func pack(_ folder: URL, into target: URL) throws {
        func zip(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/zip")
            process.currentDirectoryURL = folder
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        }
        if FileManager.default.fileExists(atPath: folder.appending(path: "mimetype").path) {
            try zip(["-q", "-X", "-0", target.path, "mimetype"])
        }
        try zip(["-q", "-X", "-r", target.path, ".", "-x", "mimetype", "./mimetype", "*.DS_Store"])
    }
}
