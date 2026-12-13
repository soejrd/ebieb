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
    public var failed: [String] = []
    public init() {}
}

/// The library: a plain folder of ePubs plus a hidden index holding what the files can't
/// (edits, genre, reading status). The folder is the truth; the index can always be rebuilt.
public actor Library {
    struct Record: Codable {
        var key, title, author: String
        var series, seriesIndex, genre: String?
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
                 series: r.series, seriesIndex: r.seriesIndex, genre: r.genre,
                 reading: reading ?? ReadingState(), isReadingKnown: reading != nil, isProtected: r.isProtected, added: r.added)
        }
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
        for url in urls {
            do {
                var record = try Self.record(for: url)
                if records.values.contains(where: { $0.key == record.key }) {
                    result.duplicates.append(record.title)
                    continue
                }
                let target = BookNaming.freeURL(for: BookNaming.fileName(title: record.title, author: record.author), in: folder)
                if move { try FileManager.default.moveItem(at: url, to: target) }
                else { try FileManager.default.copyItem(at: url, to: target) }
                record.added = Date()
                records[target.lastPathComponent] = record
                result.imported.append(ImportedBook(id: target.lastPathComponent, title: record.title, originalName: url.lastPathComponent))
            } catch {
                result.failed.append(url.lastPathComponent)
            }
        }
        try save()
        return result
    }

    public func edit(_ id: String, title: String, author: String, genre: String?) throws {
        guard var record = records.removeValue(forKey: id) else { return }
        record.title = title; record.author = author; record.genre = genre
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
        let gone = records.filter { !names.contains($0.key) }
        let new = names.subtracting(records.keys)
        guard !gone.isEmpty || !new.isEmpty else { return }
        for name in gone.keys { records[name] = nil }
        for name in new {
            guard let fresh = try? Self.record(for: folder.appending(path: name)) else { continue }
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
                      series: m.series, seriesIndex: m.seriesIndex, genre: Genre.guess(from: m.subjects),
                      isProtected: m.isProtected)
    }
}
