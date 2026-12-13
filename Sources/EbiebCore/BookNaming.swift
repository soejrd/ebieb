import Foundation

public enum BookNaming {
    /// "Tolkien, J.R.R." -> "J.R.R. Tolkien"
    static func naturalName(_ name: String) -> String {
        let parts = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count == 2 ? "\(parts[1]) \(parts[0])" : name
    }

    /// Identifies the same book in the library and on the Kobo, whatever the file is called.
    public static func key(title: String, author: String) -> String {
        func words(_ text: String) -> [String] {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        return words(title).joined(separator: " ") + "|" + words(author).sorted().joined(separator: " ")
    }

    /// True for titles that are really a code, like "9789025316884_01".
    /// Short numeric titles such as "1984" are real.
    public static func isUnclear(_ title: String) -> Bool {
        let letters = title.filter(\.isLetter).count, digits = title.filter(\.isNumber).count
        return title.contains("_") || (digits >= 8 && digits > letters)
    }

    /// "Auteur - Titel.epub", safe on both APFS and the FAT32 disk of a Kobo.
    public static func fileName(title: String, author: String) -> String {
        let firstAuthor = author.split(separator: ",").first.map(String.init) ?? ""
        let full = firstAuthor.isEmpty ? title : "\(firstAuthor) - \(title)"
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var clean = full.precomposedStringWithCanonicalMapping.components(separatedBy: forbidden).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        clean = String(clean.prefix(120)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        while clean.utf8.count > 200 { clean.removeLast() }
        return (clean.isEmpty ? "Naamloos boek" : clean) + ".epub"
    }

    /// Adds " 2", " 3", ... until the name is free.
    static func freeURL(for name: String, in folder: URL) -> URL {
        let base = String(name.dropLast(".epub".count))
        var candidate = folder.appending(path: name), number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: "\(base) \(number).epub")
            number += 1
        }
        return candidate
    }
}

/// Turns the free-form subjects in ePubs into a short, fixed list of Dutch genres.
public enum Genre {
    /// Order matters: the first match wins, so specific genres come before broad ones.
    private static let rules: [(name: String, words: [String])] = [
        ("Kinder- en jeugdboeken", ["juvenile", "children", "kinder", "jeugd", "young adult"]),
        ("Sciencefiction", ["science fiction", "sciencefiction", "sci-fi", "dystopi"]),
        ("Fantasy", ["fantasy", "fantasie", "magic"]),
        ("Thriller en misdaad", ["thriller", "crime", "misdaad", "detective", "mystery", "suspense", "spanning"]),
        ("Horror", ["horror", "ghost"]),
        ("Romantiek", ["romance", "romantiek", "romantisch", "love stories", "liefde"]),
        ("Historische roman", ["historical fiction", "fiction / historical", "historische roman"]),
        ("Biografie", ["biograph", "biografi", "memoir"]),
        ("Koken", ["cooking", "cookbook", "koken", "kook", "recipes"]),
        ("Gezondheid en psychologie", ["psycholog", "self-help", "zelfhulp", "health", "gezondheid"]),
        ("Literatuur", ["fiction", "fictie", "literatuur", "literary", "novel", "roman", "poetry", "poëzie"]),
        ("Geschiedenis", ["history", "geschiedenis"]),
        ("Non-fictie", ["science", "wetenschap", "business", "economi", "politic", "politiek", "philosoph",
                        "filosofie", "travel", "reizen", "computers", "nature", "natuur", "religi"]),
    ]

    public static let all = rules.map(\.name).sorted()

    public static func guess(from subjects: [String]) -> String? {
        let text = subjects.joined(separator: "; ").lowercased()
        if text.contains("nonfiction") || text.contains("non-fiction") || text.contains("non-fictie") {
            let specific = ["Biografie", "Koken", "Gezondheid en psychologie", "Geschiedenis"]
            return rules.first { rule in specific.contains(rule.name) && rule.words.contains(where: text.contains) }?.name
                ?? "Non-fictie"
        }
        return rules.first { $0.words.contains(where: text.contains) }?.name
    }
}
