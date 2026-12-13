import AppKit
import EbiebCore
import SwiftUI

/// Where the app reads and writes. EBIEB_TESTMAP points everything at a throwaway folder,
/// so development never touches real books.
struct Locations {
    let downloads: URL, library: URL, testVolumes: [URL]?

    static let current: Locations = {
        if let test = ProcessInfo.processInfo.environment["EBIEB_TESTMAP"] {
            let root = URL(filePath: test, directoryHint: .isDirectory)
            return Locations(downloads: root.appending(path: "Downloads"), library: root.appending(path: "Bibliotheek"),
                             testVolumes: ["KOBOeReader", "KOBOeReader 1"].map { root.appending(path: $0) })
        }
        return Locations(downloads: .downloadsDirectory, library: .documentsDirectory.appending(path: "ebieb"), testVolumes: nil)
    }()

    func findKobos() -> [Kobo] { testVolumes?.compactMap { Kobo(volume: $0) } ?? Kobo.connected() }
}

enum Side { case library, kobo }

@Observable
final class AppModel {
    static let shared = AppModel()

    let updater = Updater()
    var libraryBooks: [Book] = []
    var koboBooks: [Book] = []
    /// All connected Kobos, and the one shown on the right.
    var kobos: [Kobo] = []
    var kobo: Kobo?
    /// Every Kobo that has been given a name, connected or not.
    var readers: [Reader] = []
    /// Whose reading status the library shows. Follows the Kobo on the right.
    var activeReader: String? { didSet { UserDefaults.standard.set(activeReader, forKey: "activeReader") } }
    /// Kobo that needs a name.
    var naming: Reader?
    var isLoading = true
    /// What's being done right now, e.g. "3 boeken kopiëren…".
    var activity: String?
    /// Result of the last action, shown in the bar at the bottom.
    var message: String?
    var errorMessage: String?

    var libraryFilter = BookFilter()
    var koboFilter = BookFilter()
    var librarySelection: Set<String> = []
    var koboSelection: Set<String> = []
    var editing: Book?
    var announcement: Announcement?
    var isDiagnosing = false
    /// nil while the check is running.
    var diagnosis: Diagnosis?
    var deleting: [Book] = []

    private let locations = Locations.current
    @ObservationIgnored private lazy var library = Library(folder: locations.library)
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var askedName: Set<String> = []
    /// Duplicates and broken files stay in Downloads; mention each only once. A file that has changed since,
    /// or a newer ebieb that may read it after all, counts as new.
    @ObservationIgnored private var mentionedUnreadable: Set<String> = []
    @ObservationIgnored private lazy var alreadyMentioned = Set(
        locations.testVolumes == nil ? UserDefaults.standard.stringArray(forKey: "alreadyMentioned") ?? [] : [])

    var libraryKeys: Set<String> { Set(libraryBooks.map(\.key)) }
    var koboKeys: Set<String> { Set(koboBooks.map(\.key)) }
    var visibleLibrary: [Book] { libraryFilter.apply(to: libraryBooks, otherKeys: koboKeys) }
    var visibleKobo: [Book] { koboFilter.apply(to: koboBooks, otherKeys: libraryKeys) }

    // MARK: - Keeping up to date

    func start() {
        if locations.testVolumes == nil { updater.start() }
        activeReader = UserDefaults.standard.string(forKey: "activeReader")
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            }
        }
        watchDownloads()
        refreshSoon()
    }

    private func watchDownloads() {
        let descriptor = open(locations.downloads.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refreshSoon(after: .seconds(1)) } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    func refreshSoon(after delay: Duration = .milliseconds(100)) {
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // Not a child of this task: a newer request must not cancel work in progress.
            Task { await refresh() }
        }
    }

    func refresh() async {
        guard !isRefreshing else { refreshAgain = true; return }
        isRefreshing = true
        repeat {
            refreshAgain = false
            do {
                let result = try await importDownloads()
                readers = try await library.readers()
                if kobo == nil, !readers.contains(where: { $0.id == activeReader }) { activeReader = readers.first?.id }
                libraryBooks = try await library.books(readBy: activeReader)
                let unreadable = await library.unreadable
                if !unreadable.subtracting(mentionedUnreadable).isEmpty {
                    message = "\(Self.count(unreadable.count)) in je bibliotheekmap niet leesbaar. Kies Help › Controleer boeken… voor uitleg."
                }
                mentionedUnreadable = unreadable
                if let result { announce(result) }
            } catch {
                errorMessage = "De bibliotheek kan niet worden geopend. Controleer in Systeeminstellingen › Privacy en beveiliging › Bestanden en mappen of ebieb toegang heeft."
            }
            isLoading = false
            await reloadKobo()
        } while refreshAgain
        isRefreshing = false
    }

    private func importDownloads() async throws -> ImportResult? {
        if watcher == nil { watchDownloads() } // Failed before, for example because access wasn't allowed yet.
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: locations.downloads, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        } catch {
            message = "ebieb kan niet in Downloads kijken. Kies Help › Controleer boeken… voor uitleg."
            return nil
        }
        var isStillArriving = false
        let epubs = files.filter { file in
            guard EpubSource(file) != nil, !alreadyMentioned.contains(Self.fingerprint(file)) else { return false }
            let values = try? file.resourceValues(forKeys: keys)
            // An empty file is a placeholder for a download still in progress, and a fresh one may still be growing.
            if values?.isDirectory != true, values?.fileSize ?? 0 == 0 { return false }
            let age = -(values?.contentModificationDate?.timeIntervalSinceNow ?? -60)
            if (0..<3).contains(age) { isStillArriving = true; return false }
            return true
        }
        if isStillArriving { refreshSoon(after: .seconds(3)) }
        guard !epubs.isEmpty else { return nil }
        let result = try await library.importFiles(epubs, move: true)
        for url in epubs where FileManager.default.fileExists(atPath: url.path) { alreadyMentioned.insert(Self.fingerprint(url)) }
        if locations.testVolumes == nil {
            alreadyMentioned.formIntersection(files.map(Self.fingerprint)) // Forget files that are gone.
            UserDefaults.standard.set(Array(alreadyMentioned), forKey: "alreadyMentioned")
        }
        return result
    }

    private static func fingerprint(_ url: URL) -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(attributes?[.size] as? Int ?? 0)|\(modified)|\(Updater.currentVersion)"
    }

    // MARK: - Checking books

    func startDiagnosis() {
        diagnosis = nil
        isDiagnosing = true
        AppDelegate.showWindow()
        Task { diagnosis = await Diagnosis.run(downloads: locations.downloads, library: library, kobo: kobo) }
    }

    /// To the trash, so a mistake can be undone.
    func trashDownloads(_ urls: [URL]) {
        var done = 0
        for url in urls {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil); done += 1 }
            catch { errorMessage = "‘\(url.lastPathComponent)’ kon niet naar de prullenmand." }
        }
        if done > 0 { message = "\(done == 1 ? "1 bestand" : "\(done) bestanden") naar de prullenmand verplaatst." }
    }

    func trash(_ checks: [FileCheck]) {
        let checks = checks.filter(\.canTrash)
        let inLibrary = checks.filter { $0.url.deletingLastPathComponent().path == locations.library.path }
        let elsewhere = checks.filter { check in !inLibrary.contains { $0.id == check.id } }
        Task {
            do { try await library.trash(inLibrary.map(\.url.lastPathComponent)) }
            catch { errorMessage = "Verwijderen uit de bibliotheek is niet gelukt." }
            trashDownloads(elsewhere.map(\.url))
            await refresh()
            diagnosis = await Diagnosis.run(downloads: locations.downloads, library: library, kobo: kobo)
        }
    }

    func diagnose(_ urls: [URL]) {
        Task {
            for url in urls {
                let check = await Diagnosis.check(url, library: library)
                diagnosis?.checks.removeAll { $0.id == check.id }
                diagnosis?.checks.insert(check, at: 0)
            }
        }
    }

    /// Adds to a message that's still open, so nothing goes by unseen.
    private func announce(_ result: ImportResult) {
        var next = announcement ?? Announcement()
        next.found += result.imported.compactMap { new in
            libraryBooks.first { $0.id == new.id }.map { .init(book: $0, originalName: new.originalName) }
        }
        next.duplicates += result.duplicates
        next.duplicateFiles += result.duplicateFiles
        next.failed += result.failed
        guard !next.isEmpty else { return }
        announcement = next
        AppDelegate.notify(next)
    }

    private func reloadKobo() async {
        // Keep known instances: they remember what they've already read from the disk.
        kobos = locations.findKobos().map { found in
            kobos.first { $0.id == found.id && $0.root == found.root } ?? found
        }
        if !kobos.contains(where: { $0 === kobo }) { show(kobos.first) }
        guard let kobo else { return }
        let books = await kobo.books()
        guard kobo === self.kobo else { refreshAgain = true; return } // Switched while reading.
        koboBooks = books
        if !readers.contains(where: { $0.id == kobo.id }), askedName.insert(kobo.id).inserted {
            naming = Reader(id: kobo.id, name: "")
        }
        do {
            try await library.applyStatus(from: books, reader: kobo.id)
            libraryBooks = try await library.books(readBy: activeReader)
        } catch { errorMessage = "De leesstatus kon niet worden bewaard." }
    }

    private func show(_ next: Kobo?) {
        kobo = next
        koboBooks = []
        koboSelection = []
        koboFilter = BookFilter()
        if let next { activeReader = next.id } else { libraryFilter.onlyMissing = false }
    }

    func select(_ next: Kobo) {
        guard next !== kobo, activity == nil else { return }
        show(next)
        refreshSoon()
    }

    func name(of kobo: Kobo) -> String {
        readers.first { $0.id == kobo.id }.map { "Kobo van \($0.name)" } ?? "Kobo"
    }

    func saveName(_ name: String, for id: String) {
        Task {
            do { try await library.nameReader(id, name) }
            catch { errorMessage = "De naam kon niet worden bewaard." }
            await refresh()
        }
    }

    // MARK: - Actions

    func copyToKobo(_ books: [Book]) {
        guard let kobo, activity == nil else { return }
        let present = koboKeys
        let new = books.filter { $0.url != nil && !present.contains($0.key) }
        guard !new.isEmpty else {
            message = books.count == 1 ? "Dit boek staat al op je Kobo." : "Deze boeken staan al op je Kobo."
            return
        }
        Task {
            var done = 0
            for book in new {
                activity = new.count == 1 ? "‘\(book.title)’ kopiëren…" : "Boek \(done + 1) van \(new.count) kopiëren…"
                do { try await kobo.add(book); done += 1 }
                catch KoboError.notEnoughSpace { errorMessage = "Er is niet genoeg ruimte op je Kobo voor ‘\(book.title)’."; break }
                catch { errorMessage = "‘\(book.title)’ kon niet naar je Kobo worden gekopieerd. Is hij nog aangesloten?"; break }
            }
            activity = nil
            if done > 0 { message = "\(Self.count(done)) op de \(name(of: kobo)) gezet." }
            await refresh()
        }
    }

    func addToLibrary(_ urls: [URL]) {
        let epubs = urls.filter { EpubSource($0) != nil }
        guard !epubs.isEmpty, activity == nil else { return }
        Task {
            activity = "\(Self.count(epubs.count)) toevoegen…"
            do { message = Self.describe(try await library.importFiles(epubs, move: false)) }
            catch { errorMessage = "Toevoegen aan de bibliotheek is niet gelukt." }
            activity = nil
            await refresh()
        }
    }

    /// Handles anything dropped on a panel: books from the other panel, or ePubs from Finder.
    func drop(_ urls: [URL], on side: Side) -> Bool {
        let paths = Set(urls.map { $0.resolvingSymlinksInPath().path })
        func matching(_ books: [Book]) -> [Book] {
            books.filter { $0.url.map { paths.contains($0.resolvingSymlinksInPath().path) } ?? false }
        }
        let own = side == .library ? matching(libraryBooks) : matching(koboBooks)
        guard own.isEmpty else { return false } // Dropped back where it came from.
        switch side {
        case .library:
            guard urls.contains(where: { EpubSource($0) != nil }) else {
                message = "Dit is geen ePub. Kies Help › Controleer boeken… voor uitleg."
                return false
            }
            addToLibrary(urls)
        case .kobo:
            let books = matching(libraryBooks)
            guard kobo != nil else { return false }
            guard !books.isEmpty else {
                message = "Sleep nieuwe bestanden eerst naar je bibliotheek."
                return false
            }
            copyToKobo(books)
        }
        return true
    }

    func saveEdit(of book: Book, title: String, author: String) {
        Task {
            do { try await library.edit(book.id, title: title, author: author) }
            catch { errorMessage = "De wijziging kon niet worden bewaard." }
            librarySelection = []
            await refresh()
        }
    }

    func moveToTrash(_ books: [Book]) {
        Task {
            do {
                try await library.trash(books.map(\.id))
                message = "\(Self.count(books.count)) naar de prullenmand verplaatst."
            } catch { errorMessage = "Verwijderen is niet gelukt." }
            librarySelection = []
            await refresh()
        }
    }

    func deleteFromKobo(_ books: [Book]) {
        guard let kobo else { return }
        Task {
            do {
                for book in books { try await kobo.delete(book) }
                message = "\(Self.count(books.count)) van je Kobo verwijderd."
            } catch { errorMessage = "Verwijderen van je Kobo is niet gelukt." }
            koboSelection = []
            await refresh()
        }
    }

    func ejectKobo() {
        guard let kobo, activity == nil else { return }
        guard locations.testVolumes == nil else {
            TestScenarios.setConnected(false, volume: kobo.root)
            message = "Je kunt de Kobo nu loskoppelen."
            refreshSoon()
            return
        }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: kobo.root)
            message = "Je kunt de Kobo nu loskoppelen."
        } catch { errorMessage = "De Kobo kon niet worden uitgeworpen. Sluit andere programma’s die hem gebruiken en probeer het opnieuw." }
    }

    func renameKobo(_ kobo: Kobo) {
        naming = readers.first { $0.id == kobo.id } ?? Reader(id: kobo.id, name: "")
    }

    func installUpdate() {
        guard let release = updater.available, activity == nil, !updater.isInstalling else { return }
        guard locations.testVolumes == nil else { updater.available = nil; message = "Test: hier zou ebieb zichzelf bijwerken en opnieuw openen."; return }
        Task {
            do {
                try await updater.install(release)
                updater.relaunch()
            } catch Updater.Failure.notInstalled {
                errorMessage = "Sleep ebieb eerst naar de map Programma’s en open het daar. Daarna kun je bijwerken."
            } catch Updater.Failure.download {
                errorMessage = "De nieuwe versie kon niet worden opgehaald. Controleer je internetverbinding en probeer het opnieuw."
            } catch {
                errorMessage = "Bijwerken is niet gelukt. Je huidige versie blijft gewoon werken."
            }
        }
    }

    func showLibraryInFinder() { NSWorkspace.shared.open(locations.library) }

    // MARK: - Wording

    static func count(_ n: Int) -> String { n == 1 ? "1 boek" : "\(n) boeken" }

    private static func describe(_ result: ImportResult) -> String {
        var parts: [String] = []
        if result.imported.count == 1 { parts.append("‘\(result.imported[0].title)’ toegevoegd aan je bibliotheek.") }
        else if result.imported.count > 1 { parts.append("\(count(result.imported.count)) toegevoegd aan je bibliotheek.") }
        if !result.duplicates.isEmpty { parts.append("\(count(result.duplicates.count)) overgeslagen: al in je bibliotheek.") }
        if !result.failed.isEmpty { parts.append("\(count(result.failed.count)) niet leesbaar.") }
        return parts.joined(separator: " ")
    }
}
