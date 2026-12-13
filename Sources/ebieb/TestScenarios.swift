import AppKit
import SwiftUI

/// The "Test" menu. Only there when the app runs on a test folder (scripts/demo.sh), so it can
/// never touch real books and never shows up for the people who use the app.
struct TestScenarios {
    let root: URL
    let model: AppModel

    init?(model: AppModel) {
        guard let path = ProcessInfo.processInfo.environment["EBIEB_TESTMAP"] else { return nil }
        root = URL(filePath: path, directoryHint: .isDirectory)
        self.model = model
    }

    /// Sample downloads made by scripts/demo.sh, grouped by the first part of their folder.
    private func download(_ kind: String, count: Int = 1) {
        let source = root.appending(path: "Voorraad/\(kind)")
        let files = ((try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { model.message = "Test: voorraad op. Start scripts/demo.sh opnieuw."; return }
        for file in files.prefix(count) {
            try? FileManager.default.moveItem(at: file, to: root.appending(path: "Downloads/\(file.lastPathComponent)"))
        }
    }

    private func later(_ kind: String) {
        model.message = "Test: over 5 seconden komt er een download binnen. Ga nu naar een ander programma."
        Task {
            try? await Task.sleep(for: .seconds(5))
            download(kind)
        }
    }

    /// Pretends to plug in or unplug by hiding the folder that stands in for the Kobo.
    static func setConnected(_ connected: Bool, volume: URL) {
        let hidden = hiddenURL(volume)
        try? FileManager.default.moveItem(at: connected ? hidden : volume, to: connected ? volume : hidden)
    }

    private static func hiddenURL(_ volume: URL) -> URL {
        volume.deletingLastPathComponent().appending(path: "los-" + volume.lastPathComponent)
    }

    private func koboToggle(_ title: String, folder: String) -> some View {
        let volume = root.appending(path: folder)
        return Toggle(title, isOn: Binding(
            get: { model.kobos.contains { $0.root.lastPathComponent == folder } },
            set: { Self.setConnected($0, volume: volume); model.refreshSoon() }))
    }

    @ViewBuilder var menu: some View {
        Section("Download in Downloads") {
            Button("Nieuw boek met onleesbare bestandsnaam") { download("nieuw") }
            Button("Drie nieuwe boeken tegelijk") { download("nieuw", count: 3) }
            Button("Boek zonder goede titel") { download("titelloos") }
            Button("Boek dat je al hebt") { download("dubbel") }
            Button("Beschadigd boek") { download("kapot") }
        }
        Section("Terwijl je iets anders doet") {
            Button("Nieuw boek over 5 seconden") { later("nieuw") }
        }
        Section("Nieuwe versie") {
            Button("Toon de updateknop") {
                model.updater.available = .init(version: "99.0", download: root, sha256: "")
            }
        }
        Section("Kobo’s") {
            koboToggle("Eerste Kobo aangesloten", folder: "KOBOeReader")
            koboToggle("Tweede Kobo aangesloten", folder: "KOBOeReader 1")
        }
    }
}
