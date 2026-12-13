import Foundation

/// Search text and tags at the top of a panel.
public struct BookFilter: Hashable, Sendable {
    public var search = ""
    /// Only books that aren't in the other panel.
    public var onlyMissing = false
    /// Empty means every status.
    public var statuses: Set<ReadStatus> = []
    public init() {}

    public var isActive: Bool { self != BookFilter() }

    public func apply(to books: [Book], otherKeys: Set<String>) -> [Book] {
        let words = Self.fold(search).split(separator: " ")
        return books.filter { book in
            if onlyMissing && otherKeys.contains(book.key) { return false }
            if !statuses.isEmpty && !statuses.contains(book.reading.status) { return false }
            let text = Self.fold("\(book.title) \(book.author) \(book.series ?? "") \(book.genre ?? "")")
            return words.allSatisfy(text.contains)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }
}
