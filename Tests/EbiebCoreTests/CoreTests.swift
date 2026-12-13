import Foundation
import SQLite3
import Testing
@testable import EbiebCore

/// A throwaway folder with a library, downloads and a fake Kobo.
final class Sandbox {
    let root = FileManager.default.temporaryDirectory.appending(path: "ebieb-test-\(UUID().uuidString)")
    var downloads: URL { root.appending(path: "Downloads") }
    var library: URL { root.appending(path: "Bibliotheek") }
    var kobo: URL { root.appending(path: "KOBOeReader") }

    init() throws {
        for folder in [downloads, kobo.appending(path: ".kobo")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func epub(_ name: String, title: String, author: String, extra: String = "", in folder: URL? = nil) throws -> URL {
        let work = root.appending(path: "werk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work.appending(path: "META-INF"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work.appending(path: "OEBPS"), withIntermediateDirectories: true)
        try Data("application/epub+zip".utf8).write(to: work.appending(path: "mimetype"))
        try Data(#"<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>"#.utf8)
            .write(to: work.appending(path: "META-INF/container.xml"))
        try Data("""
        <package xmlns="http://www.idpf.org/2007/opf" xmlns:opf="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:title>\(title)</dc:title><dc:creator>\(author)</dc:creator>\(extra)</metadata>
        <manifest><item id="c" href="img/kaft%201.png" media-type="image/png" properties="cover-image"/></manifest></package>
        """.utf8).write(to: work.appending(path: "OEBPS/content.opf"))
        try FileManager.default.createDirectory(at: work.appending(path: "OEBPS/img"), withIntermediateDirectories: true)
        try Data("kaft".utf8).write(to: work.appending(path: "OEBPS/img/kaft 1.png"))
        let target = (folder ?? downloads).appending(path: name)
        let zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/zip")
        zip.currentDirectoryURL = work
        zip.arguments = ["-q", "-r", target.path, "mimetype", "META-INF", "OEBPS"]
        try zip.run(); zip.waitUntilExit()
        return target
    }

    func database(_ sql: String) {
        var db: OpaquePointer?
        sqlite3_open(kobo.appending(path: ".kobo/KoboReader.sqlite").path, &db)
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
    }
}

let schema = "CREATE TABLE content (ContentID TEXT, ContentType TEXT, Title TEXT, Attribution TEXT, ReadStatus INTEGER, ___PercentRead INTEGER, Accessibility INTEGER, IsDownloaded TEXT);"

@Test func readsMetadataAndCover() throws {
    let box = try Sandbox()
    let url = try box.epub("x.epub", title: "De  Hobbit", author: "Tolkien, J.R.R.", extra: """
    <meta name="calibre:series" content="Midden-aarde"/><meta name="calibre:series_index" content="1.0"/>
    """)
    let m = try Epub.metadata(of: url)
    #expect(m.title == "De Hobbit")
    #expect(m.author == "J.R.R. Tolkien")
    #expect(m.series == "Midden-aarde")
    #expect(m.seriesIndex == "1")
    #expect(Epub.coverData(of: url) == Data("kaft".utf8))
}

@Test func ignoresTranslatorsAsAuthor() throws {
    let box = try Sandbox()
    let url = try box.epub("x.epub", title: "T", author: "Echte Auteur", extra: #"<dc:creator opf:role="trl">Vertaler</dc:creator>"#)
    #expect(try Epub.metadata(of: url).author == "Echte Auteur")
}

@Test func fileNamesAreSafe() {
    #expect(BookNaming.fileName(title: "Wie? Wat: waar/hoe", author: "A. B, C. D") == "A. B - Wie Wat waar hoe.epub")
    #expect(BookNaming.fileName(title: "...", author: "") == "Naamloos boek.epub")
    #expect(BookNaming.fileName(title: String(repeating: "é", count: 500), author: "x").utf8.count < 255)
    #expect(BookNaming.key(title: "Één!", author: "Jan de Wit") == BookNaming.key(title: "een", author: "Wit, Jan de"))
}

@Test func recognisesCodesPosingAsTitles() throws {
    for title in ["9789025316884_01", "978-90-253-1688-4", "boek_def_v2"] { #expect(BookNaming.isUnclear(title)) }
    for title in ["1984", "Max Havelaar", "2001: A Space Odyssey", "11/22/63"] { #expect(!BookNaming.isUnclear(title)) }
    let box = try Sandbox()
    #expect(try Epub.metadata(of: box.epub("12345.epub", title: "", author: "A")).title == "12345")
}

@Test func damagedFilesThrowInsteadOfCrash() throws {
    let box = try Sandbox()
    let good = try Data(contentsOf: try box.epub("x.epub", title: "T", author: "A"))
    let url = box.root.appending(path: "kapot.epub")
    var random = SystemRandomNumberGenerator()
    for round in 0..<400 {
        var bytes = [UInt8](good)
        if round % 2 == 0 { bytes = Array(bytes.prefix(Int.random(in: 0..<bytes.count, using: &random))) }
        for _ in 0..<8 where !bytes.isEmpty { bytes[Int.random(in: 0..<bytes.count)] = .random(in: 0...255) }
        try Data(bytes).write(to: url)
        _ = try? Epub.metadata(of: url)
        _ = Epub.coverData(of: url)
    }
}

@Test func importMovesRenamesAndKeepsDuplicatesAndBrokenFiles() async throws {
    let box = try Sandbox()
    let first = try box.epub("download(1).epub", title: "Max Havelaar", author: "Multatuli")
    let twin = try box.epub("download(2).epub", title: "Max Havelaar", author: "Multatuli")
    let broken = box.downloads.appending(path: "kapot.epub")
    try Data("geen zip".utf8).write(to: broken)

    let result = try await Library(folder: box.library).importFiles([first, twin, broken], move: true)
    #expect(result.imported == [ImportedBook(id: "Multatuli - Max Havelaar.epub", title: "Max Havelaar", originalName: "download(1).epub")])
    #expect(result.duplicates == ["Max Havelaar"])
    #expect(result.failed == ["kapot.epub"])
    let files = FileManager.default
    #expect(!files.fileExists(atPath: first.path))
    #expect(files.fileExists(atPath: twin.path) && files.fileExists(atPath: broken.path))
    #expect(files.fileExists(atPath: box.library.appending(path: "Multatuli - Max Havelaar.epub").path))
}

@Test func editsSurviveRestartAndRenamingInFinder() async throws {
    let box = try Sandbox()
    let library = Library(folder: box.library)
    _ = try await library.importFiles([try box.epub("a.epub", title: "hvlr", author: "M")], move: true)
    try await library.edit("M - hvlr.epub", title: "Max Havelaar", author: "Multatuli")
    let edited = box.library.appending(path: "Multatuli - Max Havelaar.epub")
    #expect(FileManager.default.fileExists(atPath: edited.path))
    try FileManager.default.moveItem(at: edited, to: box.library.appending(path: "anders.epub"))

    let books = try await Library(folder: box.library).books()
    #expect(books.map(\.id) == ["anders.epub"])
    #expect(books.first?.title == "Max Havelaar")
}

@Test func keepsEditsFromVersionsThatStoredAGenre() async throws {
    let box = try Sandbox()
    try FileManager.default.createDirectory(at: box.library, withIntermediateDirectories: true)
    try box.epub("a.epub", title: "x", author: "y", in: box.library)
    try Data(#"{"books":{"a.epub":{"key":"x|y","title":"Mijn titel","author":"y","genre":"Fantasy","reading":{},"isProtected":false,"added":0}},"readers":{"N1":"Anton"}}"#.utf8)
        .write(to: box.library.appending(path: ".ebieb.json"))
    let library = Library(folder: box.library)
    #expect(try await library.books().first?.title == "Mijn titel")
    #expect(try await library.readers().map(\.name) == ["Anton"])
}

@Test func copiesToKoboAndBackAndDeletes() async throws {
    let box = try Sandbox()
    box.database(schema)
    let library = Library(folder: box.library)
    _ = try await library.importFiles([try box.epub("a.epub", title: "Een", author: "A")], move: true)
    let kobo = try #require(Kobo(volume: box.kobo))
    let book = try #require(try await library.books().first)
    try await kobo.add(book)

    let onKobo = await kobo.books()
    #expect(onKobo.map(\.id) == ["ebieb/A - Een.epub"])
    #expect(onKobo.first?.key == book.key)
    #expect(try Data(contentsOf: try #require(onKobo.first?.url)) == Data(contentsOf: try #require(book.url)))
    #expect(try FileManager.default.contentsOfDirectory(atPath: box.kobo.appending(path: "ebieb").path) == ["A - Een.epub"])

    let other = Library(folder: box.root.appending(path: "Andere"))
    #expect(try await other.importFiles(onKobo.compactMap(\.url), move: false).imported.map(\.title) == ["Een"])
    #expect(await kobo.books().count == 1)
    try await kobo.delete(onKobo[0])
    #expect(await kobo.books().isEmpty)
}

@Test func readsStatusWithoutChangingTheDatabase() async throws {
    let box = try Sandbox()
    try box.epub("Één.epub", title: "Een", author: "A", in: box.kobo)
    box.database(schema + """
    INSERT INTO content VALUES ('file:///mnt/onboard/Één.epub','6','Een','A',1,42,-1,'true');
    INSERT INTO content VALUES ('1234-uuid','6','Gekocht boek','B',2,100,1,'true');
    INSERT INTO content VALUES ('5678-uuid','6','Aanbeveling','C',0,0,6,'false');
    """)
    let databaseURL = box.kobo.appending(path: ".kobo/KoboReader.sqlite")
    let before = try Data(contentsOf: databaseURL)
    let kobo = try #require(Kobo(volume: box.kobo))
    let books = await kobo.books()
    #expect(books.count == 2)
    #expect(books.first { $0.title == "Een" }?.reading.status == .reading)
    #expect(books.first { $0.title == "Een" }?.reading.progress == 42)
    #expect(books.first { $0.title == "Gekocht boek" }?.url == nil)
    #expect(try Data(contentsOf: databaseURL) == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: box.kobo.appending(path: ".kobo").path) == ["KoboReader.sqlite"])

    let library = Library(folder: box.library)
    _ = try await library.importFiles(books.compactMap(\.url), move: false)
    try await library.applyStatus(from: books, reader: "kobo-1")
    let later = Library(folder: box.library) // Still known when unplugged, and only for this reader.
    #expect(try await later.books(readBy: "kobo-1").first?.reading.progress == 42)
    #expect(try await later.books(readBy: "kobo-2").first?.reading.status == .unread)
}

@Test func tellsTwoKobosApartBySerialNumber() async throws {
    let box = try Sandbox()
    try Data("N111,4.9.77,4.38\n".utf8).write(to: box.kobo.appending(path: ".kobo/version"))
    #expect(Kobo(volume: box.kobo)?.id == "N111")
    let library = Library(folder: box.library)
    try await library.nameReader("N222", "Bea")
    try await library.nameReader("N111", "Anton")
    #expect(try await Library(folder: box.library).readers() == [Reader(id: "N111", name: "Anton"), Reader(id: "N222", name: "Bea")])
}

@Test func freshCopyDoesNotEraseKnownStatus() async throws {
    let box = try Sandbox()
    box.database(schema)
    let library = Library(folder: box.library)
    _ = try await library.importFiles([try box.epub("a.epub", title: "Een", author: "A")], move: true)
    var read = try #require(try await library.books().first)
    read.reading = ReadingState(status: .finished, progress: 100); read.isReadingKnown = true
    try await library.applyStatus(from: [read], reader: "r")
    let kobo = try #require(Kobo(volume: box.kobo))
    try await kobo.add(read) // On the Kobo again, but not yet in its database.
    try await library.applyStatus(from: await kobo.books(), reader: "r")
    #expect(try await library.books(readBy: "r").first?.reading.status == .finished)
}

@Test func readsReleasesAndComparesVersions() throws {
    let json = #"{"tag_name":"v1.10.0","assets":[{"name":"ebieb.zip","browser_download_url":"https://example.com/ebieb.zip","digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}]}"#
    let release = try #require(Release(github: Data(json.utf8)))
    #expect(release.version == "1.10.0")
    #expect(release.isNewer(than: "1.9.9") && release.isNewer(than: "1.10") == false && !release.isNewer(than: "2"))
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("abc".utf8).write(to: file)
    #expect(release.matches(file))
    try Data("abd".utf8).write(to: file)
    #expect(!release.matches(file))
    #expect(Release(github: Data(#"{"tag_name":"v2","assets":[]}"#.utf8)) == nil)
}

@Test func filtersCombine() {
    func book(_ title: String, _ status: ReadStatus) -> Book {
        Book(id: title, url: nil, key: title, title: title, author: "Auteur",
             reading: ReadingState(status: status), isReadingKnown: true, isProtected: false, added: .now)
    }
    let books = [book("Café", .unread), book("Boek 10", .finished), book("Boek 2", .unread)]
    var filter = BookFilter()
    #expect(filter.apply(to: books, otherKeys: []).map(\.title) == ["Boek 2", "Boek 10", "Café"])
    filter.search = "cafe auteur"
    #expect(filter.apply(to: books, otherKeys: []).map(\.title) == ["Café"])
    filter = BookFilter(); filter.onlyMissing = true; filter.statuses = [.unread]
    #expect(filter.apply(to: books, otherKeys: ["Café"]).map(\.title) == ["Boek 2"])
}
