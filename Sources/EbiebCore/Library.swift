import Foundation

public struct ImportedBook: Sendable, Equatable {
    public let id: String
    public let title: String
    /// File name before ebieb renamed it.
    public let originalName: String
}

public struct ImportResult: Sendable, Equatable {
    public var imported: [ImportedBook] = []
    public var duplicates: [String] = []
    /// The files behind `duplicates`.
    public var duplicateFiles: [URL] = []
    public var failed: [String] = []
    public init() {}
}

/// The library: a plain folder of ePubs plus a hidden index holding what the files can't
/// (edits, reading status). The folder is the truth; the index can always be rebuilt.
public actor Library {
    struct Record: Codable {
        var key, title, author: String
        var series, seriesIndex: String?
        /// Last known status per reader (Kobo serial number).
        var reading: [String: ReadingState] = [:]
        var isProtected = false
        var added = Date()
    }

    private struct Index: Codable {
        var books: [String: Record] = [:]
        /// Kobo serial number -> name of the person reading on it.
        var readers: [String: String] = [:]
    }

    public nonisolated let folder: URL
    private var indexURL: URL { folder.appending(path: ".ebieb.json") }
    private var index = Index()
    private var records: [String: Record] {
        get { index.books }
        set { index.books = newValue }
    }
    private var isLoaded = false

    public init(folder: URL) { self.folder = folder }

    /// Reading status differs per person, so it's always that of one reader.
    public func books(readBy reader: String? = nil) throws -> [Book] {
        try refresh()
        return records.map { name, r in
            let reading = reader.flatMap { r.reading[$0] }
            return Book(id: name, url: folder.appending(path: name), key: r.key, title: r.title, author: r.author,
                 series: r.series, seriesIndex: r.seriesIndex,
                 reading: reading ?? ReadingState(), isReadingKnown: reading != nil, isProtected: r.isProtected, added: r.added)
        }
    }

    /// Files in the library folder that can't be read and so aren't in the list.
    public private(set) var unreadable: Set<String> = []

    var indexedNames: Set<String> { Set(records.keys) }

    /// The copy in the library, but only if it can really be read: otherwise a download isn't a double but a rescue.
    func readableTwin(ofKey key: String) -> (title: String, url: URL)? {
        for (name, record) in records where record.key == key {
            let url = folder.appending(path: name)
            if (try? Epub.metadata(of: url)) != nil { return (record.title, url) }
        }
        return nil
    }

    /// Extra copies inside the library: file name -> the copy to keep, which is the oldest one.
    func doubles() -> [String: String] {
        var result: [String: String] = [:]
        for copies in Dictionary(grouping: records, by: \.value.key).values where copies.count > 1 {
            let readable = copies.filter { (try? Epub.metadata(of: folder.appending(path: $0.key))) != nil }
                .sorted { ($0.value.added, $0.key.count, $0.key) < ($1.value.added, $1.key.count, $1.key) } // "Boek" before "Boek 2".
            for copy in readable.dropFirst() { result[copy.key] = readable[0].key }
        }
        return result
    }

    public func readers() throws -> [Reader] {
        try refresh()
        return index.readers.map { Reader(id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func nameReader(_ id: String, _ name: String) throws {
        try refresh()
        index.readers[id] = name
        try save()
    }

    /// `move` is for the downloads folder; anything else is copied so the source stays put.
    public func importFiles(_ urls: [URL], move: Bool) throws -> ImportResult {
        try refresh()
        var result = ImportResult()
        for original in urls {
            var url = original
            do {
                let isFolder = EpubSource(original) == .folder
                if isFolder {
                    url = FileManager.default.temporaryDirectory.appending(path: "ebieb-\(UUID().uuidString)/\(original.deletingPathExtension().lastPathComponent).epub")
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try EpubSource.pack(original, into: url)
                }
                defer { if isFolder { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
                var record = try Self.record(for: url)
                if readableTwin(ofKey: record.key) != nil {
                    result.duplicates.append(record.title)
                    result.duplicateFiles.append(original)
                    continue
                }
                let target = BookNaming.freeURL(for: BookNaming.fileName(title: record.title, author: record.author), in: folder)
                if move || isFolder { try FileManager.default.moveItem(at: url, to: target) }
                else { try FileManager.default.copyItem(at: url, to: target) }
                // The folder has been repacked as one file; the original can still be restored from the trash.
                if isFolder, move { try? FileManager.default.trashItem(at: original, resultingItemURL: nil) }
                record.added = Date()
                records[target.lastPathComponent] = record
                result.imported.append(ImportedBook(id: target.lastPathComponent, title: record.title, originalName: original.lastPathComponent))
            } catch {
                result.failed.append(original.lastPathComponent)
            }
        }
        try save()
        return result
    }

    public func edit(_ id: String, title: String, author: String) throws {
        guard var record = records.removeValue(forKey: id) else { return }
        record.title = title; record.author = author
        var name = BookNaming.fileName(title: title, author: author)
        do {
            if name != id {
                let target = BookNaming.freeURL(for: name, in: folder)
                try FileManager.default.moveItem(at: folder.appending(path: id), to: target)
                name = target.lastPathComponent
            }
            records[name] = record
        } catch {
            records[id] = record
            throw error
        }
        try save()
    }

    public func trash(_ ids: [String]) throws {
        for id in ids {
            try FileManager.default.trashItem(at: folder.appending(path: id), resultingItemURL: nil)
            records[id] = nil
        }
        try save()
    }

    /// Remembers reading status from the Kobo, so it's still known once it's unplugged.
    public func applyStatus(from deviceBooks: [Book], reader: String) throws {
        let known = deviceBooks.filter(\.isReadingKnown).map { ($0.key, $0.reading) }
        let byKey = Dictionary(known) { a, b in a.progress >= b.progress ? a : b }
        var changed = false
        for (id, record) in records {
            guard let state = byKey[record.key], record.reading[reader] != state else { continue }
            records[id]?.reading[reader] = state
            changed = true
        }
        if changed { try save() }
    }

    private func refresh() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !isLoaded {
            if let data = try? Data(contentsOf: indexURL) {
                do { index = try JSONDecoder().decode(Index.self, from: data) }
                catch { // Keep the unreadable index for inspection and rebuild from the files.
                    try? FileManager.default.moveItem(at: indexURL, to: folder.appending(path: ".ebieb-defect-\(Int(Date().timeIntervalSince1970)).json"))
                }
            }
            isLoaded = true
        }
        let names = Set(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { $0.pathExtension.lowercased() == "epub" }.map(\.lastPathComponent))
        unreadable.formIntersection(names)
        let gone = records.filter { !names.contains($0.key) }
        let new = names.subtracting(records.keys)
        guard !gone.isEmpty || !new.isEmpty else { return }
        for name in gone.keys { records[name] = nil }
        // Shortest name first, so "Boek" counts as older than its copy "Boek 2".
        for name in new.sorted(by: { ($0.count, $0) < ($1.count, $1) }) {
            guard let fresh = try? Self.record(for: folder.appending(path: name)) else { unreadable.insert(name); continue }
            unreadable.remove(name)
            // Renamed in Finder: keep the edits and status.
            records[name] = gone.values.first { $0.key == fresh.key } ?? fresh
        }
        try save()
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(index).write(to: indexURL, options: .atomic)
    }

    private static func record(for url: URL) throws -> Record {
        let m = try Epub.metadata(of: url)
        return Record(key: BookNaming.key(title: m.title, author: m.author), title: m.title, author: m.author,
                      series: m.series, seriesIndex: m.seriesIndex,
                      isProtected: m.isProtected)
    }
}
