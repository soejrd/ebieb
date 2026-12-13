import AppKit
import EbiebCore
import SwiftUI
import UniformTypeIdentifiers

/// Help › Controleer boeken…: shows per file what ebieb makes of it, with a report to send along.
struct DiagnosisSheet: View {
    let model: AppModel
    @State private var isCopied = false
    /// Waiting for a yes.
    @State private var trashing: [FileCheck] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Boeken controleren").font(.title2.bold())
            if let diagnosis = model.diagnosis { results(diagnosis) }
            else { ProgressView("Bezig met controleren…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            HStack {
                Button("Controleer een bestand…", action: chooseFile)
                Button(isCopied ? "Gekopieerd" : "Kopieer rapport") {
                    NSPasteboard.general.clearContents()
                    isCopied = NSPasteboard.general.setString(report, forType: .string)
                }
                Button("Bewaar rapport…", action: save)
                Spacer()
                Button("Sluit") { model.isDiagnosing = false }.keyboardShortcut(.cancelAction)
            }
            .disabled(model.diagnosis == nil)
        }
        .padding(20)
        .frame(width: 720, height: 540)
        .onChange(of: model.diagnosis?.checks) { isCopied = false }
        .confirmationDialog(trashing.count == 1 ? "‘\(trashing[0].name)’ naar de prullenmand?" : "\(trashing.count) dubbele bestanden naar de prullenmand?",
                            isPresented: .init(get: { !trashing.isEmpty }, set: { if !$0 { trashing = [] } })) {
            let checks = trashing
            Button("Naar prullenmand", role: .destructive) { model.trash(checks) }
            Button("Annuleer", role: .cancel) {}
        } message: {
            Text(trashing.allSatisfy(\.isDouble) ? "Van elk boek blijft één exemplaar in je bibliotheek staan. Je kunt dit terugdraaien via de prullenmand."
                 : "Je kunt dit terugdraaien via de prullenmand.")
        }
    }

    @ViewBuilder private func results(_ diagnosis: Diagnosis) -> some View {
        Text(diagnosis.problems == 0 ? "Geen problemen gevonden. Dit controleert Downloads, de bibliotheek en de aangesloten Kobo."
             : diagnosis.problems == 1 ? "1 probleem gevonden." : "\(diagnosis.problems) problemen gevonden.")
        if !diagnosis.doubles.isEmpty {
            Button(diagnosis.doubles.count == 1 ? "Ruim 1 dubbel bestand op…" : "Ruim \(diagnosis.doubles.count) dubbele bestanden op…") { trashing = diagnosis.doubles }
                .buttonStyle(.borderedProminent)
        }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(diagnosis.remarks, id: \.self) { Text($0) }
        }
        .font(.callout).foregroundStyle(.secondary)
        List(diagnosis.checks) { check in
            DisclosureGroup {
                Text(check.details.joined(separator: "\n"))
                    .font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: check.outcome.symbol).foregroundStyle(check.outcome.color).accessibilityLabel(check.outcome.rawValue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(check.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        Text("\(check.place): \(check.message)").fixedSize(horizontal: false, vertical: true)
                    }
                    if check.canTrash {
                        Spacer()
                        Button("Naar prullenmand…") { trashing = [check] }.controlSize(.small)
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .listStyle(.bordered)
    }

    private var report: String { model.diagnosis?.report(version: Updater.currentVersion) ?? "" }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true // An ePub can be a folder.
        panel.prompt = "Controleer"
        if panel.runModal() == .OK { model.diagnose(panel.urls) }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "ebieb-rapport.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try report.write(to: url, atomically: true, encoding: .utf8) }
        catch { model.errorMessage = "Het rapport kon niet worden bewaard." }
    }
}

private extension FileCheck.Outcome {
    var symbol: String {
        switch self { case .problem: "xmark.octagon.fill"; case .note: "exclamationmark.triangle.fill"; case .ok: "checkmark.circle.fill" }
    }
    var color: Color {
        switch self { case .problem: .red; case .note: .orange; case .ok: .green }
    }
}
