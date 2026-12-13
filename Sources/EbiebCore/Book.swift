import Foundation

public enum ReadStatus: Int, Codable, Sendable, CaseIterable {
    case unread = 0, reading = 1, finished = 2 // Same values as ReadStatus in the Kobo database.
}

public struct ReadingState: Codable, Sendable, Equatable {
    public var status: ReadStatus = .unread
    /// 0...100
    public var progress = 0
}

/// A Kobo the app has seen before, named after the person who reads on it.
public struct Reader: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// One book in either panel.
public struct Book: Identifiable, Sendable, Equatable {
    public var id: String
    /// nil for books bought from Kobo: those are encrypted and can't be copied.
    public var url: URL?
    /// Based on what the file itself says, so it survives edits made in the app.
    public var key: String
    public var title: String
    public var author: String
    public var series: String?
    public var seriesIndex: String?
    public var genre: String?
    public var reading: ReadingState
    /// False when the Kobo hasn't registered the file yet, so there's no status to learn from it.
    public var isReadingKnown: Bool
    public var isProtected: Bool
    public var added: Date
}
