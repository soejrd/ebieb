import EbiebCore
import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase


    private enum Dialog: Identifiable {
        case edit(Book), name(Reader), announcement
        var id: String {
            switch self {
            case .edit(let book): "edit-" + book.id
            case .name(let reader): "name-" + reader.id
            case .announcement: "announcement"
            }
        }
    }

    /// One window shows one dialog at a time; the others wait their turn.
    private var dialog: Binding<Dialog?> {
        Binding(
            get: { model.editing.map(Dialog.edit) ?? model.naming.map(Dialog.name) ?? (model.announcement == nil ? nil : .announcement) },
            set: { _ in
                if model.editing != nil { model.editing = nil }
                else if model.naming != nil { model.naming = nil }
                else { model.announcement = nil }
            })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                BookPanel(model: model, side: .library).frame(maxWidth: .infinity)
                Divider()
                Group {
                    if model.kobo == nil { noKobo } else { BookPanel(model: model, side: .kobo) }
                }
                .frame(maxWidth: .infinity)
            }
            if let text = model.activity ?? model.message { statusBar(text) }
        }
        .frame(minWidth: 820, minHeight: 480)
        .onChange(of: scenePhase) { if scenePhase == .active { model.refreshSoon() } }
        .toolbar {
            if let release = model.updater.available {
                ToolbarItem(placement: .primaryAction) {
                    Button { model.installUpdate() } label: {
                        Label(model.updater.isInstalling ? "Bezig met bijwerken…" : "Nieuwe versie: werk bij", systemImage: "arrow.down.circle.fill")
                            .labelStyle(.titleAndIcon).font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.updater.isInstalling || model.activity != nil)
                    .help("Versie \(release.version) is klaar om te installeren")
                }
            }
        }
        .sheet(item: dialog) { dialog in
            switch dialog {
            case .edit(let book): EditSheet(model: model, book: book)
            case .name(let reader): NameSheet(model: model, reader: reader)
            case .announcement: if let news = model.announcement { AnnouncementSheet(model: model, announcement: news) }
            }
        }
        .alert("Er ging iets mis", isPresented: .init(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
        .confirmationDialog(deleteTitle, isPresented: .init(get: { !model.deleting.isEmpty }, set: { if !$0 { model.deleting = [] } })) {
            let books = model.deleting
            Button("Verwijder van Kobo", role: .destructive) { model.deleteFromKobo(books) }
            Button("Annuleer", role: .cancel) {}
        } message: { Text(deleteWarning) }
    }

    private var noKobo: some View {
        ContentUnavailableView("Sluit je Kobo aan", systemImage: "cable.connector",
                               description: Text("Gebruik de USB-kabel en tik op de Kobo op ‘Verbinden’. Je boeken verschijnen hier vanzelf."))
            .frame(maxHeight: .infinity)
    }

    private func statusBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            if model.activity != nil { ProgressView().controlSize(.small) }
            else { Image(systemName: "info.circle.fill").foregroundStyle(.tint).accessibilityHidden(true) }
            Text(text).lineLimit(1)
            Spacer()
            if model.activity == nil {
                Button("Sluit melding", systemImage: "xmark") { model.message = nil }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        }
        .font(.title3)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var deleteTitle: String {
        model.deleting.count == 1 ? "‘\(model.deleting[0].title)’ van je Kobo verwijderen?"
            : "\(model.deleting.count) boeken van je Kobo verwijderen?"
    }

    private var deleteWarning: String {
        let only = model.deleting.filter { !model.libraryKeys.contains($0.key) }.count
        if only == 0 { return "In je bibliotheek op de Mac blijft alles staan." }
        if model.deleting.count == 1 { return "Dit boek staat niet in je bibliotheek. Het is daarna voorgoed weg." }
        return "\(only) hiervan \(only == 1 ? "staat" : "staan") niet in je bibliotheek en \(only == 1 ? "is" : "zijn") daarna voorgoed weg."
    }
}

/// Asked once per Kobo, so two people can each have their own.
struct NameSheet: View {
    let model: AppModel
    let reader: Reader
    @State private var name: String

    init(model: AppModel, reader: Reader) {
        self.model = model
        self.reader = reader
        _name = State(initialValue: reader.name)
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            TextField("Naam", text: $name)
            Text("Zo weet ebieb wie welk boek al heeft gelezen. Dit hoeft maar één keer.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .top) { Text("Van wie is deze Kobo?").font(.headline).padding(.top, 16) }
        .frame(width: 380)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Later") { model.naming = nil } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Bewaar") { model.saveName(cleanName, for: reader.id); model.naming = nil }.disabled(cleanName.isEmpty)
            }
        }
    }
}

struct EditSheet: View {
    let model: AppModel
    let book: Book
    @State private var title: String
    @State private var author: String
    @State private var genre: String?

    init(model: AppModel, book: Book) {
        self.model = model
        self.book = book
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
        _genre = State(initialValue: book.genre)
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            TextField("Titel", text: $title)
            TextField("Auteur", text: $author)
            Picker("Genre", selection: $genre) {
                Text("Geen").tag(String?.none)
                ForEach(Genre.all, id: \.self) { Text($0).tag(Optional($0)) }
            }
            Text("Dit past de bibliotheek en de bestandsnaam aan. De Kobo zelf toont de titel die in het boek staat.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annuleer") { model.editing = nil } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Bewaar") {
                    model.saveEdit(of: book, title: cleanTitle, author: author.trimmingCharacters(in: .whitespacesAndNewlines), genre: genre)
                    model.editing = nil
                }
                .disabled(cleanTitle.isEmpty)
            }
        }
    }
}
