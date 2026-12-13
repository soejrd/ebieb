import Foundation

/// What ebieb makes of one file, in words meant for whoever is helping out.
public struct FileCheck: Identifiable, Sendable, Equatable {
    public enum Outcome: String, Sendable { case problem = "PROBLEEM", note = "LET OP", ok = "GOED" }
    public let id: String
    public let name: String
    public let place: String
    public let outcome: Outcome
    public let message: String
    public let details: [String]
    public let url: URL
    /// Another readable copy of this book is in the library, so this one can go.
    public var isDouble = false
    /// Only for files on the Mac that ebieb doesn't use.
    public var canTrash = false
}

/// Checks every place ebieb looks in, and says why a book isn't picked up. Leaves every book as it is.
public struct Diagnosis: Sendable {
    public var checks: [FileCheck] = []
    /// About folders rather than files, such as missing access.
    public var remarks: [String] = []
    public var hasFolderProblem = false

    public var doubles: [FileCheck] { checks.filter { $0.isDouble && $0.canTrash } }

    public var problems: Int { checks.count { $0.outcome == .problem } + (hasFolderProblem ? 1 : 0) }

    public static func run(downloads: URL, library: Library, kobo: Kobo?) async -> Diagnosis {
        var result = Diagnosis()
        _ = try? await library.books() // Makes sure the list is up to date first.
        for (url, isNested) in result.list(downloads, name: "Downloads", nested: true) {
            if let check = await checkDownload(url, isNested: isNested, library: library) { result.checks.append(check) }
        }
        let known = await library.indexedNames
        let extra = await library.doubles()
        for (url, _) in result.list(library.folder, name: "Bibliotheek", nested: false) {
            guard isBookLike(url) else { continue }
            let (metadata, message, details) = inspect(url)
            if metadata == nil { result.add(url, "Bibliotheek", .problem, message, details, canTrash: true) }
            else if let twin = extra[url.lastPathComponent] {
                result.add(url, "Bibliotheek", .note, "Staat dubbel in de bibliotheek, ook als ‘\(twin)’.", details, isDouble: true, canTrash: true)
            }
            else if known.contains(url.lastPathComponent) { result.add(url, "Bibliotheek", .ok, "Staat in de lijst.", details) }
            else { result.add(url, "Bibliotheek", .problem, "Is leesbaar, maar staat niet in de lijst. Sleep het bestand in het venster van ebieb.", details) }
        }
        if let kobo {
            let books = await kobo.books()
            result.remarks.append("Kobo: aangesloten, \(books.count) boeken gevonden, leesstatus \(await kobo.canReadDatabase ? "leesbaar" : "NIET leesbaar").")
            for book in books {
                guard let url = book.url else { continue }
                let (metadata, message, details) = inspect(url)
                result.add(url, "Kobo", metadata == nil ? .problem : .ok, metadata == nil ? message : "Staat in de lijst.", details)
            }
        } else { result.remarks.append("Kobo: niet aangesloten.") }
        result.checks.sort { $0.outcome.rank < $1.outcome.rank }
        return result
    }

    /// One file picked by hand, wherever it is.
    public static func check(_ url: URL, library: Library) async -> FileCheck {
        await checkDownload(url, isNested: false, library: library, place: "Gekozen bestand")
            ?? FileCheck(id: url.path, name: url.lastPathComponent, place: "Gekozen bestand", outcome: .problem,
                         message: "Dit is geen ePub.", details: facts(url), url: url)
    }

    public func report(version: String) -> String {
        var lines = ["ebieb \(version) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", Date().formatted(.iso8601), ""]
        lines += remarks
        for check in checks {
            lines += ["", "[\(check.outcome.rawValue)] \(check.place): \(check.name)", "  \(check.message)"]
            lines += check.details.map { "  - " + $0 }
        }
        return lines.joined(separator: "\n").replacingOccurrences(of: NSHomeDirectory(), with: "~") + "\n"
    }

    // MARK: - Details

    private mutating func list(_ folder: URL, name: String, nested: Bool) -> [(URL, Bool)] {
        do {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
            remarks.append("\(name): toegang in orde, \(files.count) onderdelen.")
            guard nested else { return files.map { ($0, false) } }
            return files.flatMap { file -> [(URL, Bool)] in
                let isFolder = (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard isFolder, EpubSource(file) == nil else { return [(file, false)] }
                let inside = (try? FileManager.default.contentsOfDirectory(at: file, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
                return [(file, false)] + inside.map { ($0, true) }
            }
        } catch {
            hasFolderProblem = true
            remarks.append("\(name): GEEN TOEGANG (\(error.localizedDescription)). Zet dit aan in Systeeminstellingen › Privacy en beveiliging › Bestanden en mappen.")
            return []
        }
    }

    private mutating func add(_ url: URL, _ place: String, _ outcome: FileCheck.Outcome, _ message: String, _ details: [String],
                              isDouble: Bool = false, canTrash: Bool = false) {
        checks.append(FileCheck(id: url.path, name: url.lastPathComponent, place: place, outcome: outcome, message: message, details: details,
                                url: url, isDouble: isDouble, canTrash: canTrash))
    }

    /// nil for files that have nothing to do with books, so a report doesn't list someone's whole Downloads folder.
    private static func checkDownload(_ url: URL, isNested: Bool, library: Library, place: String = "Downloads") async -> FileCheck? {
        let isInDownloads = place == "Downloads"
        func make(_ outcome: FileCheck.Outcome, _ message: String, _ details: [String], isDouble: Bool = false) -> FileCheck {
            FileCheck(id: url.path, name: url.lastPathComponent, place: isNested ? "Downloads › \(url.deletingLastPathComponent().lastPathComponent)" : place,
                      outcome: outcome, message: message, details: details, url: url, isDouble: isDouble,
                      canTrash: isInDownloads && (isDouble || outcome == .problem) && !isNested)
        }
        let name = url.lastPathComponent.lowercased()
        if EpubSource(url) == nil {
            if let reason = otherFormats.first(where: { name.hasSuffix($0.suffix) })?.reason { return make(.note, reason, facts(url)) }
            return name.contains("epub") ? make(.problem, "Lijkt een ePub te zijn, maar is het niet.", inspect(url).details) : nil
        }
        let (metadata, message, details) = inspect(url)
        guard let metadata else { return make(.problem, message, details) }
        if isNested { return make(.problem, "Staat in een submap. ebieb kijkt alleen in Downloads zelf. Sleep het bestand in het venster van ebieb.", details) }
        if let twin = await library.readableTwin(ofKey: BookNaming.key(title: metadata.title, author: metadata.author)), twin.url.path != url.path {
            let isSame = FileManager.default.contentsEqual(atPath: url.path, andPath: twin.url.path)
            return make(.note, "Dubbel: ‘\(twin.title)’ staat al in de bibliotheek. \(isSame ? "Het is precies hetzelfde bestand." : "Zelfde titel en auteur, maar een ander bestand.")",
                        details, isDouble: true)
        }
        return make(.ok, "Is goed leesbaar en kan worden toegevoegd.", details)
    }

    private static let otherFormats: [(suffix: String, reason: String)] = [
        (".acsm", "Geen boek, maar een Adobe-bon waarmee je het boek nog moet ophalen. Open dit bestand met Adobe Digital Editions."),
        (".crdownload", "Download is nog niet klaar of is afgebroken."), (".part", "Download is nog niet klaar of is afgebroken."),
        (".download", "Download is nog niet klaar of is afgebroken."),
        (".mobi", "Kindle-formaat. ebieb leest alleen ePub."), (".azw3", "Kindle-formaat. ebieb leest alleen ePub."),
        (".azw", "Kindle-formaat. ebieb leest alleen ePub."),
    ]

    private static func isBookLike(_ url: URL) -> Bool {
        EpubSource(url) != nil || url.lastPathComponent.lowercased().contains("epub")
    }

    private static func facts(_ url: URL) -> [String] {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .contentModificationDateKey])
        var facts = [values?.isDirectory == true ? "Soort: map" : "Grootte: \(values?.fileSize ?? 0) bytes"]
        if let date = values?.contentModificationDate { facts.append("Gewijzigd: \(date.formatted(.iso8601))") }
        if values?.isDirectory != true {
            do {
                let handle = try FileHandle(forReadingFrom: url)
                let start = try handle.read(upToCount: 8) ?? Data()
                facts.append("Begint met: \(start.map { String(format: "%02x", $0) }.joined(separator: " "))")
            } catch { facts.append("Kan niet worden geopend: \(error.localizedDescription)") }
        }
        return facts
    }

    private static func inspect(_ url: URL) -> (metadata: EpubMetadata?, message: String, details: [String]) {
        var details = facts(url)
        do {
            var file = url
            if EpubSource(url) == .folder {
                file = FileManager.default.temporaryDirectory.appending(path: "ebieb-\(UUID().uuidString).epub")
                try EpubSource.pack(url, into: file)
            }
            defer { if file != url { try? FileManager.default.removeItem(at: file) } }
            details += (try? Epub.structure(of: file)) ?? []
            let metadata = try Epub.metadata(of: file)
            details.append("Titel: \(metadata.title)")
            details.append("Auteur: \(metadata.author.isEmpty ? "(geen)" : metadata.author)")
            if metadata.isProtected { details.append("Beveiligd met Adobe DRM") }
            return (metadata, "", details)
        } catch {
            details.append("Technische fout: \(error)")
            details += secondOpinion(url)
            return (nil, explain(error, url: url), details)
        }
    }

    /// What macOS's own unzip says, to tell a damaged file from one that only ebieb can't read.
    private static func secondOpinion(_ url: URL) -> [String] {
        guard EpubSource(url) != .folder else { return [] }
        var facts: [String] = []
        if let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd(), size > 0 {
            try? handle.seek(toOffset: size - min(size, 32))
            let end = (try? handle.readToEnd()) ?? Data()
            facts.append(end.allSatisfy { $0 == 0 } ? "Eindigt met: alleen nullen (download niet afgemaakt)"
                         : "Eindigt met: \(end.map { String(format: "%02x", $0) }.joined(separator: " "))")
        }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/unzip")
        process.arguments = ["-tqq", "-P", "", url.path] // An empty password, so it never waits for one.
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return facts }
        let output = String(decoding: (try? pipe.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
        process.waitUntilExit()
        facts.append(process.terminationStatus == 0 ? "Controle door macOS: bestand is heel" : "Controle door macOS: fout \(process.terminationStatus)")
        facts += output.split(separator: "\n").prefix(4).map { "  " + $0.trimmingCharacters(in: .whitespaces).prefix(200) }
        return facts
    }

    private static func explain(_ error: Error, url: URL) -> String {
        let start = (try? FileHandle(forReadingFrom: url).read(upToCount: 200)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self).lowercased() } ?? ""
        switch error {
        case _ where start.contains("<html") || start.contains("<!doctype"): return "Dit is een webpagina, geen boek. De download is mislukt."
        case ZipError.notAZip where start.isEmpty: return "Het bestand is leeg of kan niet worden gelezen."
        case ZipError.notAZip, ZipError.corrupt: return "Het bestand is beschadigd of niet helemaal binnengekomen."
        case ZipError.encrypted: return "Het bestand is met een wachtwoord beveiligd."
        case ZipError.unsupported, ZipError.tooLarge: return "Het bestand is op een manier ingepakt die ebieb niet kent."
        case ZipError.entryMissing, EpubError.noPackageDocument: return "Het bestand mist de gegevens die een ePub hoort te hebben."
        default: return "Het bestand kan niet worden gelezen."
        }
    }
}

private extension FileCheck.Outcome {
    var rank: Int { switch self { case .problem: 0; case .note: 1; case .ok: 2 } }
}
