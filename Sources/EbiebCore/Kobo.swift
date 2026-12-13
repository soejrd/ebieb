import Foundation
import SQLite3

public enum KoboError: Error { case notEnoughSpace, unreadableDatabase }

/// A connected Kobo: a USB disk with a hidden `.kobo` folder.
/// Its database is only ever read, and only from a temporary copy.
public actor Kobo {
    public nonisolated let root: URL
    /// Serial number: tells two Kobos apart, whatever the disk is called.
    public nonisolated let id: String
    /// Where books from the library go. The Kobo finds books in any folder.
    private var bookFolder: URL { root.appending(path: "ebieb") }
    private var cache: [String: (size: Int, modified: Date, metadata: EpubMetadata)] = [:]

    public init?(volume: URL) {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: volume.appending(path: ".kobo").path, isDirectory: &isFolder),
              isFolder.boolValue else { return nil }
        root = volume.resolvingSymlinksInPath()
        // .kobo/version looks like "N249xxxxxxxxx,4.9.77,4.38.23171,..."
        let version = (try? String(contentsOf: volume.appending(path: ".kobo/version"), encoding: .utf8)) ?? ""
        let serial = version.split(separator: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let volumeID = (try? volume.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        id = serial.isEmpty ? (volumeID ?? "onbekend") : serial
    }

    public static func connected() -> [Kobo] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
        return volumes.compactMap { Kobo(volume: $0) }
    }

    public nonisolated var freeSpace: Int64 {
        Int64((try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity ?? 0)
    }

    var canReadDatabase: Bool { (try? readDatabase()) != nil }

    public func books() -> [Book] {
        // Without a readable database the books themselves still show, just without status.
        let database = (try? readDatabase()) ?? Database()
        var books: [Book] = []
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        while let found = files?.nextObject() as? URL {
            guard found.pathExtension.lowercased() == "epub" else { continue }
            let url = found.resolvingSymlinksInPath()
            let path = String(url.path.dropFirst(root.path.count + 1))
            let values = try? found.resourceValues(forKeys: keys)
            let size = values?.fileSize ?? 0, modified = values?.contentModificationDate ?? .distantPast

            let metadata: EpubMetadata
            if let hit = cache[path], hit.size == size, hit.modified == modified { metadata = hit.metadata }
            else {
                metadata = (try? Epub.metadata(of: url))
                    ?? EpubMetadata(title: url.deletingPathExtension().lastPathComponent, author: "")
                cache[path] = (size, modified, metadata)
            }
            let state = database.states[path.precomposedStringWithCanonicalMapping]
            books.append(Book(
                id: path, url: url, key: BookNaming.key(title: metadata.title, author: metadata.author),
                title: metadata.title, author: metadata.author, series: metadata.series, seriesIndex: metadata.seriesIndex,
                reading: state ?? ReadingState(),
                isReadingKnown: state != nil, isProtected: metadata.isProtected, added: modified))
        }
        return books + database.purchases
    }

    public func add(_ book: Book) throws {
        guard let source = book.url else { return }
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard freeSpace > Int64(size) + 5_000_000 else { throw KoboError.notEnoughSpace }
        try FileManager.default.createDirectory(at: bookFolder, withIntermediateDirectories: true)

        let target = BookNaming.freeURL(for: BookNaming.fileName(title: book.title, author: book.author), in: bookFolder)
        let temporary = bookFolder.appending(path: ".ebieb-\(UUID().uuidString).tmp")
        defer { removeSidecar(of: temporary); removeSidecar(of: target) }
        do {
            // Copy contents only: extended attributes would become "._" files on FAT,
            // which the Kobo shows as broken books.
            FileManager.default.createFile(atPath: temporary.path, contents: nil)
            let input = try FileHandle(forReadingFrom: source), output = try FileHandle(forWritingTo: temporary)
            defer { try? input.close(); try? output.close() }
            while let part = try input.read(upToCount: 1 << 20), !part.isEmpty { try output.write(contentsOf: part) }
            try output.synchronize()
            // Rename last, so an interrupted copy never looks like a book.
            try FileManager.default.moveItem(at: temporary, to: target)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// Permanent: a trash folder on the Kobo itself would keep taking up space.
    public func delete(_ book: Book) throws {
        guard let url = book.url, url.path.hasPrefix(root.path + "/") else { return }
        try FileManager.default.removeItem(at: url)
        removeSidecar(of: url)
        cache[book.id] = nil
    }

    private func removeSidecar(of url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent().appending(path: "._" + url.lastPathComponent))
    }

    // MARK: - Database

    struct Database {
        var states: [String: ReadingState] = [:]
        var purchases: [Book] = []
    }

    private func readDatabase() throws -> Database {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "ebieb-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        for suffix in ["", "-wal"] {
            let source = root.appending(path: ".kobo/KoboReader.sqlite" + suffix)
            if suffix.isEmpty || files.fileExists(atPath: source.path) {
                try files.copyItem(at: source, to: folder.appending(path: "KoboReader.sqlite" + suffix))
            }
        }

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(folder.appending(path: "KoboReader.sqlite").path, &db) == SQLITE_OK else { throw KoboError.unreadableDatabase }

        var result = Database()
        let prefix = "file:///mnt/onboard/"
        try query(db, "SELECT ContentID, ReadStatus, ___PercentRead FROM content WHERE ContentType = 6 AND ContentID LIKE 'file:///mnt/onboard/%'") { row in
            let path = String(text(row, 0).dropFirst(prefix.count)).precomposedStringWithCanonicalMapping
            result.states[path] = state(row, 1, 2)
        }
        // Column names differ between firmware versions; purchases are a bonus, so failure is fine.
        try? query(db, "SELECT ContentID, Title, Attribution, ReadStatus, ___PercentRead FROM content WHERE ContentType = 6 AND ContentID NOT LIKE 'file:%' AND Accessibility = 1 AND IsDownloaded IN ('true', 1)") { row in
            let title = text(row, 1), author = text(row, 2), reading = state(row, 3, 4)
            guard !title.isEmpty else { return }
            result.purchases.append(Book(
                id: text(row, 0), url: nil, key: BookNaming.key(title: title, author: author), title: title, author: author,
                series: nil, seriesIndex: nil, reading: reading, isReadingKnown: true,
                isProtected: true, added: .distantPast))
        }
        return result
    }

    private func query(_ db: OpaquePointer?, _ sql: String, row: (OpaquePointer?) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw KoboError.unreadableDatabase }
        defer { sqlite3_finalize(statement) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw KoboError.unreadableDatabase
            }
        }
    }

    private func text(_ row: OpaquePointer?, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private func state(_ row: OpaquePointer?, _ status: Int32, _ progress: Int32) -> ReadingState {
        ReadingState(status: ReadStatus(rawValue: Int(sqlite3_column_int(row, status))) ?? .unread,
                     progress: min(100, max(0, Int(sqlite3_column_int(row, progress)))))
    }
}
