import Foundation

public enum EpubError: Error { case noPackageDocument }

/// What an ePub says about itself.
public struct EpubMetadata: Codable, Sendable, Equatable {
    public var title: String
    public var author: String
    public var series: String?
    public var seriesIndex: String?
    public var language: String?
    /// Protected with Adobe DRM; opens only on an authorised device.
    public var isProtected = false
}

public enum Epub {
    public static func metadata(of url: URL) throws -> EpubMetadata {
        let zip = try ZipReader(url: url)
        let (package, _) = try readPackage(zip)
        let title = package.titles.first ?? url.deletingPathExtension().lastPathComponent
        return EpubMetadata(
            title: title,
            author: package.authors.map(BookNaming.naturalName).joined(separator: ", "),
            series: package.series, seriesIndex: package.seriesIndex,
            language: package.language,
            isProtected: zip.contains("META-INF/rights.xml")
        )
    }

    public static func coverData(of url: URL) -> Data? {
        guard let zip = try? ZipReader(url: url), let (package, path) = try? readPackage(zip) else { return nil }
        let item = package.items.first { $0.properties.contains("cover-image") }
            ?? package.items.first { $0.id == package.coverID && $0.type.hasPrefix("image/") }
            ?? package.items.first { $0.type.hasPrefix("image/") && $0.id.lowercased().contains("cover") }
        guard let item else { return nil }
        return try? zip.data(for: resolve(item.href, relativeTo: path))
    }

    private static func readPackage(_ zip: ZipReader) throws -> (PackageParser, String) {
        let path = try packagePath(zip)
        let package = PackageParser()
        package.parse(try zip.data(for: path))
        return (package, path)
    }

    private static func packagePath(_ zip: ZipReader) throws -> String {
        let container = ContainerParser()
        if let data = try? zip.data(for: "META-INF/container.xml") { container.parse(data) }
        if let path = container.path {
            for candidate in [path, path.removingPercentEncoding ?? path] where zip.contains(candidate) { return candidate }
        }
        // The pointer is missing or wrong, but the package document itself may well be there.
        if let found = zip.entries.keys.filter({ $0.lowercased().hasSuffix(".opf") }).min(by: { $0.count < $1.count }) { return found }
        // A password is a different problem than missing data.
        if zip.entries.values.contains(where: \.isEncrypted) { throw ZipError.encrypted }
        throw EpubError.noPackageDocument
    }

    /// For the check tool.
    static func structure(of url: URL) throws -> [String] {
        let zip = try ZipReader(url: url)
        var facts = ["Inhoud: \(zip.entries.count) onderdelen", "container.xml: \(zip.contains("META-INF/container.xml") ? "aanwezig" : "ONTBREEKT")"]
        if let path = try? packagePath(zip) { facts.append("Boekgegevens: \(path)") }
        if zip.contains("META-INF/encryption.xml") { facts.append("Bevat versleutelde onderdelen (encryption.xml)") }
        return facts
    }

    static func resolve(_ href: String, relativeTo opf: String) -> String {
        var parts = opf.split(separator: "/").dropLast().map(String.init)
        for part in (href.removingPercentEncoding ?? href).split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }
}

private class SimpleParser: NSObject, XMLParserDelegate {
    func parse(_ data: Data) {
        // Sloppy ePubs fail halfway. Try once more with the usual mistakes repaired;
        // whatever was read by then is still useful.
        if !run(data) { reset(); _ = run(Self.repaired(data)) }
    }

    func reset() {}

    private func run(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        return parser.parse()
    }

    /// Fixes stray "&" signs, HTML names such as "&eacute;" and broken characters.
    private static func repaired(_ data: Data) -> Data {
        var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
        text = text.replacing(/^\s*<\?xml[^>]*\?>/, with: "")
        let letters = ["eacute": "é", "egrave": "è", "euml": "ë", "ecirc": "ê", "iuml": "ï", "ouml": "ö", "uuml": "ü", "auml": "ä",
                       "aacute": "á", "agrave": "à", "oacute": "ó", "ccedil": "ç", "ntilde": "ñ", "nbsp": " ", "ndash": "–",
                       "mdash": "—", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "hellip": "…", "copy": "©"]
        text = text.replacing(/&([A-Za-z]+);/) { match in
            let name = String(match.1)
            return ["amp", "lt", "gt", "quot", "apos"].contains(name) ? String(match.0) : letters[name] ?? ""
        }
        text = text.replacing(/&(?!#?[A-Za-z0-9]+;)/, with: "&amp;")
        return Data(text.utf8)
    }

    // Declared here so the subclasses' overrides are visible to XMLParser.
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {}
    func parser(_ parser: XMLParser, foundCharacters string: String) {}
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {}
}

private final class ContainerParser: SimpleParser {
    var path: String?
    override func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "rootfile", path == nil { path = attributes["full-path"] }
    }
}

private final class PackageParser: SimpleParser {
    struct Item { let id, href, type: String; let properties: [Substring] }

    var titles: [String] = [], authors: [String] = []
    var language: String?, series: String?, seriesIndex: String?, coverID: String?
    var items: [Item] = []

    private var text = "", attributes: [String: String] = [:]
    private var creators: [(id: String?, name: String, role: String?)] = []
    private var roles: [String: String] = [:]

    override func reset() {
        titles = []; creators = []; roles = [:]; items = []
        language = nil; series = nil; seriesIndex = nil; coverID = nil
    }

    override func parse(_ data: Data) {
        super.parse(data)
        let known = creators.map { ($0.name, $0.role ?? $0.id.flatMap { roles[$0] }) }
        let writers = known.filter { $0.1 == nil || $0.1 == "aut" }
        authors = (writers.isEmpty ? known : writers).map(\.0)
    }

    override func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        text = ""
        self.attributes = attributes
        switch name {
        case "item":
            items.append(Item(id: attributes["id"] ?? "", href: attributes["href"] ?? "",
                              type: attributes["media-type"] ?? "",
                              properties: (attributes["properties"] ?? "").split(separator: " ")))
        case "meta":
            guard let content = attributes["content"], !content.isEmpty else { break }
            switch attributes["name"] {
            case "cover": coverID = content
            case "calibre:series": series = content
            case "calibre:series_index": seriesIndex = content.hasSuffix(".0") ? String(content.dropLast(2)) : content
            default: break
            }
        default: break
        }
    }

    override func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    override func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        defer { text = "" }
        guard !value.isEmpty else { return }
        // Old ePubs write "dc:Title", and some forget to declare what "dc" means.
        if namespaceURI?.hasPrefix("http://purl.org/dc/elements/") == true || (qualifiedName ?? name).lowercased().hasPrefix("dc:") {
            switch name.lowercased().replacing("dc:", with: "") {
            case "title": titles.append(value)
            case "creator":
                let role = attributes.first { $0.key == "role" || $0.key.hasSuffix(":role") }?.value
                creators.append((attributes["id"], value, role))
            case "language": if language == nil { language = value }
            default: break
            }
        } else if name == "meta" {
            switch attributes["property"] {
            case "role":
                if let id = attributes["refines"] { roles[id.replacing("#", with: "")] = value }
            case "belongs-to-collection": if series == nil { series = value }
            case "group-position": if seriesIndex == nil { seriesIndex = value }
            default: break
            }
        }
    }
}
