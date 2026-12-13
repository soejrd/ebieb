import EbiebCore
import SwiftUI

/// One half of the window. Both halves work the same way; only the wording and actions differ.
struct BookPanel: View {
    @Bindable var model: AppModel
    let side: Side
    @State private var isTargeted = false

    private var isLibrary: Bool { side == .library }
    private var all: [Book] { isLibrary ? model.libraryBooks : model.koboBooks }
    private var visible: [Book] { isLibrary ? model.visibleLibrary : model.visibleKobo }
    private var otherKeys: Set<String> { isLibrary ? model.koboKeys : model.libraryKeys }
    private var filter: Binding<BookFilter> { isLibrary ? $model.libraryFilter : $model.koboFilter }
    private var selection: Binding<Set<String>> { isLibrary ? $model.librarySelection : $model.koboSelection }

    var body: some View {
        let books = visible, keys = otherKeys
        VStack(spacing: 0) {
            header(shown: books.count)
            list(books, otherKeys: keys)
        }
        .dropDestination(for: URL.self) { urls, _ in model.drop(urls, on: side) } isTargeted: { isTargeted = $0 }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4).allowsHitTesting(false)
            }
        }
    }

    // MARK: - Header

    private func header(shown: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !isLibrary, model.kobos.count > 1 { koboSwitcher }
            HStack(spacing: 12) {
                if isLibrary { LibraryIcon() } else { ReaderIcon() }
                VStack(alignment: .leading, spacing: 1) {
                    title
                    Text(subtitle(shown: shown)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer()
                if isLibrary, model.kobo == nil, model.readers.count > 1 { readerPicker }
                if !isLibrary {
                    if model.kobos.count > 1 {
                        Button("Wijzig naam…") { if let kobo = model.kobo { model.renameKobo(kobo) } }
                    }
                    Button("Werp uit", systemImage: "eject.fill") { model.ejectKobo() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Kobo veilig loskoppelen")
                        .disabled(model.activity != nil)
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Zoek op titel of auteur", text: filter.search).textFieldStyle(.plain)
                if !filter.wrappedValue.search.isEmpty {
                    Button("Wis zoekopdracht", systemImage: "xmark.circle.fill") { filter.wrappedValue.search = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
            tags
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
    }

    private var title: some View {
        Text(isLibrary ? "Bibliotheek" : model.kobo.map(model.name) ?? "Kobo").font(.title2.bold()).lineLimit(1)
    }

    /// Only with two Kobos connected; normally there's one and nothing to choose.
    private var koboSwitcher: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Er zijn \(model.kobos.count) Kobo’s aangesloten. Kies welke je wilt zien:")
            HStack(spacing: 8) {
                ForEach(model.kobos, id: \.id) { other in
                    let isCurrent = other === model.kobo
                    Button { model.select(other) } label: {
                        Label(model.name(of: other), systemImage: isCurrent ? "checkmark.circle.fill" : "circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(isCurrent ? .accentColor : nil)
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                }
            }
            .controlSize(.large).lineLimit(1)
            .disabled(model.activity != nil)
        }
    }

    /// Without a Kobo connected there's no telling whose status to show, so let the user pick.
    private var readerPicker: some View {
        Picker("Gelezen door", selection: Binding(
            get: { model.activeReader },
            set: { model.activeReader = $0; model.refreshSoon() })) {
            ForEach(model.readers) { Text($0.name).tag(Optional($0.id)) }
        }
        .fixedSize().controlSize(.small)
    }

    private func subtitle(shown: Int) -> String {
        let count = shown == all.count ? AppModel.count(shown) : "\(shown) van \(all.count)"
        guard !isLibrary, let kobo = model.kobo else { return count }
        return "\(count) · \(kobo.freeSpace.formatted(.byteCount(style: .file).locale(Locale(identifier: "nl_NL")))) vrij"
    }

    private var tags: some View {
        HStack(spacing: 6) {
            TagButton(isLibrary ? "Niet op Kobo" : "Niet in bibliotheek", isOn: filter.onlyMissing)
                .disabled(isLibrary && model.kobo == nil)
            ForEach(ReadStatus.allCases, id: \.self) { status in
                TagButton(status.label, isOn: Binding(
                    get: { filter.wrappedValue.statuses.contains(status) },
                    set: { if $0 { filter.wrappedValue.statuses.insert(status) } else { filter.wrappedValue.statuses.remove(status) } }))
            }
        }
        .lineLimit(1)
    }

    // MARK: - List

    private func list(_ books: [Book], otherKeys: Set<String>) -> some View {
        List(selection: selection) {
            ForEach(books) { book in
                BookRow(book: book, isInOther: otherKeys.contains(book.key), side: side,
                        canCopy: book.url != nil && model.kobo != nil) { copy([book]) }
                    .itemProvider { book.url.map { NSItemProvider(object: $0 as NSURL) } }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        // A fresh list when the Kobo, filter or number of books changes: otherwise the old scroll position can hide the first books.
        .id(ListIdentity(kobo: isLibrary ? nil : model.kobo?.id, filter: filter.wrappedValue, count: all.count))
        .contextMenu(forSelectionType: String.self) { ids in menu(for: all.filter { ids.contains($0.id) }) }
        .onDeleteCommand { delete(all.filter { selection.wrappedValue.contains($0.id) }) }
        .overlay { if books.isEmpty { emptyState } }
    }

    @ViewBuilder private var emptyState: some View {
        if model.isLoading {
            ProgressView()
        } else if !all.isEmpty {
            ContentUnavailableView {
                Label("Geen boeken gevonden", systemImage: "magnifyingglass")
            } actions: {
                Button("Wis filters") { filter.wrappedValue = BookFilter() }
            }
        } else if isLibrary {
            ContentUnavailableView("Nog geen boeken", systemImage: "books.vertical",
                                   description: Text("Download een ePub en hij verschijnt hier vanzelf. Je kunt bestanden ook hierheen slepen."))
        } else {
            ContentUnavailableView("Nog geen boeken op je Kobo", systemImage: "book.closed",
                                   description: Text("Sleep boeken uit je bibliotheek hierheen."))
        }
    }

    @ViewBuilder private func menu(for books: [Book]) -> some View {
        if !books.isEmpty {
            Button(isLibrary ? "Zet op Kobo" : "Zet in bibliotheek") { copy(books) }
                .disabled(model.kobo == nil || books.allSatisfy { $0.url == nil })
            if isLibrary, books.count == 1 { Button("Wijzig…") { model.editing = books[0] } }
            let urls = books.compactMap(\.url)
            Button("Toon in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }.disabled(urls.isEmpty)
            Divider()
            Button(isLibrary ? "Verplaats naar prullenmand" : "Verwijder van Kobo…", role: .destructive) { delete(books) }
                .disabled(urls.isEmpty)
        }
    }

    private func copy(_ books: [Book]) {
        if isLibrary { model.copyToKobo(books) } else { model.addToLibrary(books.compactMap(\.url)) }
    }

    private func delete(_ books: [Book]) {
        let books = books.filter { $0.url != nil }
        guard !books.isEmpty else { return }
        if isLibrary { model.moveToTrash(books) } else { model.deleting = books }
    }
}

private struct ListIdentity: Hashable {
    let kobo: String?
    let filter: BookFilter
    let count: Int
}

extension ReadStatus {
    var label: String {
        switch self {
        case .unread: "Ongelezen"
        case .reading: "Bezig"
        case .finished: "Uitgelezen"
        }
    }
}

private struct TagButton: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) { self.title = title; _isOn = isOn }

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.button).buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
            .fixedSize()
    }
}

private struct BookRow: View {
    let book: Book
    let isInOther: Bool
    let side: Side
    let canCopy: Bool
    let copy: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            CoverView(book: book)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.headline).lineLimit(1)
                Text(book.author.isEmpty ? "Onbekende auteur" : book.author).foregroundStyle(.secondary).lineLimit(1)
                Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if isInOther {
                Label(side == .library ? "Op Kobo" : "In bibliotheek", systemImage: "checkmark")
                    .font(.callout).foregroundStyle(.secondary).fixedSize()
                    .help(side == .library ? "Dit boek staat ook op de Kobo" : "Dit boek staat ook in je bibliotheek")
            } else if book.url == nil {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    .help("Gekocht bij Kobo: dit boek blijft op de e-reader")
                    .accessibilityLabel("Gekocht bij Kobo: dit boek blijft op de e-reader")
            } else if canCopy {
                Button(side == .library ? "Zet op Kobo" : "Zet in bibliotheek",
                       systemImage: side == .library ? "arrow.right.circle" : "arrow.left.circle", action: copy)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).imageScale(.large)
                    .help(side == .library ? "Zet op Kobo" : "Zet in bibliotheek")
                    .opacity(isHovering ? 1 : 0.35)
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 48 } // Where the title starts.
    }

    private var details: String {
        var parts = [book.reading.status == .reading && book.reading.progress > 0 ? "Bezig, \(book.reading.progress)%" : book.reading.status.label]
        if let genre = book.genre { parts.append(genre) }
        if let series = book.series { parts.append(book.seriesIndex.map { "\(series) \($0)" } ?? series) }
        if book.isProtected && book.url != nil { parts.append("Beveiligd (DRM)") }
        return parts.joined(separator: " · ")
    }
}

struct CoverView: View {
    let book: Book
    let width: CGFloat
    @State private var image: NSImage?
    private static let cache = NSCache<NSString, NSImage>()

    init(book: Book, width: CGFloat = 36) {
        self.book = book
        self.width = width
        _image = State(initialValue: book.url.flatMap { Self.cache.object(forKey: $0.path as NSString) })
    }

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else {
                Rectangle().fill(.quaternary)
                Image(systemName: "book.closed").foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
        .task(id: book.url) { await load() }
    }

    private func load() async {
        guard let url = book.url else { return }
        let key = url.path as NSString
        if let hit = Self.cache.object(forKey: key) { image = hit; return }
        guard let thumbnail = await Self.thumbnail(url) else { return }
        let loaded = NSImage(cgImage: thumbnail, size: .zero)
        Self.cache.setObject(loaded, forKey: key)
        image = loaded
    }

    @concurrent private static func thumbnail(_ url: URL) async -> CGImage? {
        guard let data = Epub.coverData(of: url), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 330,
        ] as CFDictionary)
    }
}
