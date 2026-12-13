import Foundation
import Testing
@testable import EbiebCore

private let container = #"<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>"#

private func opf(_ metadata: String, dc: String = #" xmlns:dc="http://purl.org/dc/elements/1.1/""#) -> String {
    #"<package xmlns="http://www.idpf.org/2007/opf"><metadata\#(dc)>\#(metadata)</metadata></package>"#
}

private let plain = opf("<dc:title>Titel</dc:title><dc:creator>Auteur</dc:creator>")

extension Sandbox {
    func folder(_ name: String, _ files: [String: Data]) throws -> URL {
        let folder = downloads.appending(path: name)
        for (path, data) in files {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return folder
    }

    func zipped(_ files: [String: String], options: [String] = []) throws -> URL {
        let work = try folder("werk-\(UUID().uuidString)", files.mapValues { Data($0.utf8) })
        let target = root.appending(path: "\(UUID().uuidString).epub")
        let zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/zip")
        zip.currentDirectoryURL = work
        zip.arguments = ["-q", "-r"] + options + [target.path, "."]
        try zip.run(); zip.waitUntilExit()
        try FileManager.default.removeItem(at: work)
        return target
    }
}

@Test(arguments: [
    ["META-INF/container.xml": container, "content.opf": plain],
    ["meta-inf/Container.xml": container, "Content.opf": plain],                        // wrong case
    ["content.opf": plain],                                                             // no container.xml
    ["META-INF/container.xml": container.replacing("content.opf", with: "weg.opf"), "OEBPS/boek.opf": plain], // wrong pointer
    ["META-INF/container.xml": container, "content.opf": opf("<dc:Title>Titel</dc:Title><dc:Creator>Auteur</dc:Creator>")],
    ["META-INF/container.xml": container, "content.opf": opf("<dc:title>Titel</dc:title><dc:creator>Auteur</dc:creator>", dc: "")],
    ["META-INF/container.xml": container, "content.opf": opf("<dc:publisher>A & B</dc:publisher><dc:title>Titel</dc:title><dc:creator>Auteur</dc:creator>")],
    ["META-INF/container.xml": container, "content.opf": "\u{FEFF}" + plain],
])
func readsSloppyEpubs(files: [String: String]) throws {
    let box = try Sandbox()
    let metadata = try Epub.metadata(of: box.zipped(files))
    #expect(metadata.title == "Titel")
    #expect(metadata.author == "Auteur")
}

@Test func repairsHTMLNamesInTitles() throws {
    let box = try Sandbox()
    let url = try box.zipped(["content.opf": opf("<dc:title>Caf&eacute; &amp; meer</dc:title><dc:creator>A</dc:creator>")])
    #expect(try Epub.metadata(of: url).title == "Café & meer")
}

@Test func readsZipWithBytesInFront() throws {
    let box = try Sandbox()
    let url = try box.zipped(["content.opf": plain])
    try (Data("rommel".utf8) + Data(contentsOf: url)).write(to: url)
    #expect(try Epub.metadata(of: url).title == "Titel")
}

@Test func importsFoldersAndZips() async throws {
    let box = try Sandbox()
    let folder = try box.folder("Boek.epub", ["mimetype": Data("application/epub+zip".utf8), "META-INF/container.xml": Data(container.utf8), "content.opf": Data(plain.utf8)])
    let zip = box.downloads.appending(path: "ander.epub.zip")
    try FileManager.default.moveItem(at: try box.epub("a.epub", title: "Zip", author: "B"), to: zip)
    #expect(EpubSource(box.downloads) == nil)

    let library = Library(folder: box.library)
    let result = try await library.importFiles([folder, zip], move: false)
    #expect(result.imported.map(\.title) == ["Titel", "Zip"])
    #expect(result.imported.first?.originalName == "Boek.epub")
    let packed = box.library.appending(path: "Auteur - Titel.epub")
    #expect(try Epub.metadata(of: packed).title == "Titel")
    #expect(try Data(contentsOf: packed).dropFirst(30).prefix(28) == Data("mimetypeapplication/epub+zip".utf8))
    #expect(FileManager.default.fileExists(atPath: folder.path))
}

@Test func diagnosisExplainsWhatIsSkipped() async throws {
    let box = try Sandbox()
    let library = Library(folder: box.library)
    _ = try await library.importFiles([try box.epub("a.epub", title: "Had ik al", author: "A")], move: true)
    try Data("rommel".utf8).write(to: box.library.appending(path: "kapot.epub"))
    _ = try await library.books()
    #expect(await library.unreadable == ["kapot.epub"])

    try box.epub("goed.epub", title: "Nieuw", author: "B")
    try box.epub("dubbel.epub", title: "Had ik al", author: "A")
    try Data("<!DOCTYPE html><html></html>".utf8).write(to: box.downloads.appending(path: "pagina.epub"))
    try Data("x".utf8).write(to: box.downloads.appending(path: "bon.acsm"))
    try Data("x".utf8).write(to: box.downloads.appending(path: "belasting.pdf"))
    try FileManager.default.createDirectory(at: box.downloads.appending(path: "map"), withIntermediateDirectories: true)
    try box.epub("diep.epub", title: "Diep", author: "C", in: box.downloads.appending(path: "map"))
    let secret = try box.zipped(["content.opf": plain], options: ["-P", "geheim"])
    try FileManager.default.moveItem(at: secret, to: box.downloads.appending(path: "slot.epub"))

    let before = try FileManager.default.subpathsOfDirectory(atPath: box.root.path).sorted()
    let result = await Diagnosis.run(downloads: box.downloads, library: library, kobo: nil)
    func check(_ name: String) -> FileCheck? { result.checks.first { $0.name == name } }
    #expect(check("goed.epub")?.outcome == .ok)
    #expect(check("dubbel.epub")?.message.contains("precies hetzelfde") == true)
    #expect(result.doubles.map(\.name) == ["dubbel.epub"])
    #expect(check("goed.epub")?.canTrash == false && check("bon.acsm")?.canTrash == false && check("diep.epub")?.canTrash == false)
    #expect(check("pagina.epub")?.details.contains { $0.hasPrefix("Controle door macOS: fout") } == true)
    #expect(check("pagina.epub")?.message.contains("webpagina") == true)
    #expect(check("bon.acsm")?.message.contains("Adobe") == true)
    #expect(check("diep.epub")?.message.contains("submap") == true)
    #expect(check("slot.epub")?.message.contains("wachtwoord") == true)
    #expect(check("kapot.epub")?.message.contains("beschadigd") == true)
    #expect(check("belasting.pdf") == nil) // Other people's files stay out of the report.
    #expect(result.problems == 4)
    #expect(!result.report(version: "1").contains("belasting"))
    #expect(try FileManager.default.subpathsOfDirectory(atPath: box.root.path).sorted() == before)

    let missing = await Diagnosis.run(downloads: box.root.appending(path: "bestaat-niet"), library: library, kobo: nil)
    #expect(missing.hasFolderProblem)
}

@Test func keepsOneReadableCopyOfEveryBook() async throws {
    let box = try Sandbox()
    let library = Library(folder: box.library)
    _ = try await library.importFiles([try box.epub("a.epub", title: "Boek", author: "A")], move: true)
    for name in ["kopie 1.epub", "kopie 2.epub"] { try box.epub(name, title: "Boek", author: "A", in: box.library) }
    try box.epub("los.epub", title: "Ander boek", author: "A", in: box.library)

    let result = await Diagnosis.run(downloads: box.downloads, library: library, kobo: nil)
    #expect(Set(result.doubles.map(\.name)) == ["kopie 1.epub", "kopie 2.epub"])
}

@Test func downloadReplacesADamagedLibraryCopy() async throws {
    let box = try Sandbox()
    let library = Library(folder: box.library)
    _ = try await library.importFiles([try box.epub("a.epub", title: "Boek", author: "A")], move: true)
    try Data("stuk".utf8).write(to: box.library.appending(path: "A - Boek.epub"))
    let again = try box.epub("b.epub", title: "Boek", author: "A")

    let result = await Diagnosis.run(downloads: box.downloads, library: library, kobo: nil)
    #expect(result.doubles.isEmpty) // The only good copy must never be offered for deletion.
    #expect(try await library.importFiles([again], move: true).imported.count == 1)
}

@Test func checkLoadsTheLibraryFirst() async throws {
    let box = try Sandbox()
    try FileManager.default.createDirectory(at: box.library, withIntermediateDirectories: true)
    for name in ["Boek 2.epub", "Boek.epub"] { try box.epub(name, title: "Boek", author: "A", in: box.library) }
    try box.epub("download.epub", title: "Boek", author: "A")
    let result = await Diagnosis.run(downloads: box.downloads, library: Library(folder: box.library), kobo: nil)
    #expect(Set(result.doubles.map(\.name)) == ["Boek 2.epub", "download.epub"])
}
