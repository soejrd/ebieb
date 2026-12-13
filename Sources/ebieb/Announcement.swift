import EbiebCore
import SwiftUI

/// What was found in Downloads, waiting to be shown in a large message.
struct Announcement {
    struct Found: Identifiable {
        let book: Book
        /// What the download was called, so people recognise the file they just fetched.
        let originalName: String
        var id: String { book.id }
    }
    var found: [Found] = []
    var duplicates: [String] = []
    var duplicateFiles: [URL] = []
    var failed: [String] = []

    var isEmpty: Bool { found.isEmpty && duplicates.isEmpty && failed.isEmpty }

    var title: String {
        if found.count == 1 { return "Nieuw boek gevonden!" }
        if found.count > 1 { return "\(found.count) nieuwe boeken gevonden!" }
        if !duplicates.isEmpty { return duplicates.count == 1 ? "Dit boek had je al" : "Deze boeken had je al" }
        return failed.count == 1 ? "Dit boek kan niet worden geopend" : "Deze boeken kunnen niet worden geopend"
    }

    var summary: String {
        if found.count == 1 { return "‘\(found[0].book.title)’ is toegevoegd aan je bibliotheek." }
        if found.count > 1 { return "Ze zijn toegevoegd aan je bibliotheek." }
        if duplicates.count == 1 { return "‘\(duplicates[0])’ staat al in je bibliotheek. Je hoeft niets te doen." }
        if duplicates.count > 1 { return "Ze staan al in je bibliotheek. Je hoeft niets te doen." }
        return "Het bestand is beschadigd of niet helemaal binnengekomen. Probeer het opnieuw te downloaden."
    }
}

struct AnnouncementSheet: View {
    let model: AppModel
    let announcement: Announcement

    private var books: [Book] { announcement.found.map(\.book) }

    var body: some View {
        VStack(spacing: 20) {
            if announcement.found.count == 1 { CoverView(book: books[0], width: 110) }
            else {
                Image(systemName: announcement.found.isEmpty ? (announcement.duplicates.isEmpty ? "exclamationmark.triangle" : "checkmark.circle") : "books.vertical.fill")
                    .font(.system(size: 52)).foregroundStyle(.tint).accessibilityHidden(true)
            }
            VStack(spacing: 8) {
                Text(announcement.title).font(.title.bold())
                Text(announcement.summary).font(.title3)
            }
            .multilineTextAlignment(.center)

            details
            buttons
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(28)
        .frame(width: 500)
    }

    @ViewBuilder private var details: some View {
        if announcement.found.count == 1 {
            let found = announcement.found[0]
            VStack(spacing: 6) {
                if !found.book.author.isEmpty { Text("Van \(found.book.author)") }
                if BookNaming.isUnclear(found.book.title) {
                    Text("De titel is niet goed te lezen. Klik op ‘Wijzig…’ om zelf een titel in te vullen.")
                }
                Text("Gedownload als \(found.originalName)").font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .multilineTextAlignment(.center)
        } else if announcement.found.count > 1 {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(announcement.found) { found in
                        HStack(spacing: 12) {
                            CoverView(book: found.book)
                            VStack(alignment: .leading) {
                                Text(found.book.title).font(.headline)
                                Text(found.book.author.isEmpty ? "Onbekende auteur" : found.book.author).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(CGFloat(announcement.found.count) * 64, 260))
        }
        if !announcement.found.isEmpty {
            if !announcement.duplicates.isEmpty { Text("\(AppModel.count(announcement.duplicates.count)) had je al.").foregroundStyle(.secondary) }
            if !announcement.failed.isEmpty { Text("\(AppModel.count(announcement.failed.count)) kon niet worden geopend. Probeer opnieuw te downloaden.").foregroundStyle(.secondary) }
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if books.count == 1 {
                Button("Wijzig…") { model.announcement = nil; model.editing = books[0] }
            }
            if !books.isEmpty, let kobo = model.kobo {
                Button("Zet op \(model.name(of: kobo))") { model.announcement = nil; model.copyToKobo(books) }
            }
            if !announcement.duplicateFiles.isEmpty {
                Button(announcement.duplicateFiles.count == 1 ? "Gooi dubbele download weg" : "Gooi dubbele downloads weg") {
                    model.announcement = nil
                    model.trashDownloads(announcement.duplicateFiles)
                }
            }
            Button("Oké") { model.announcement = nil }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .lineLimit(1)
    }
}
