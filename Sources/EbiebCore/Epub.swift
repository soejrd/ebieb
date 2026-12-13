import Foundation

public enum EpubError: Error { case noPackageDocument }

/// What an ePub says about itself.
public struct EpubMetadata: Codable, Sendable, Equatable {
    public var title: String
    public var author: String
    public var series: String?
    public var seriesIndex: String?
    public var language: String?
    public var subjects: [String] = []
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
            language: package.language, subjects: package.subjects,
            isProtected: zip.entries["META-INF/rights.xml"] != nil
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
        let container = ContainerParser()
        container.parse(try zip.data(for: "META-INF/container.xml"))
        guard let path = container.path else { throw EpubError.noPackageDocument }
        let package = PackageParser()
        package.parse(try zip.data(for: path))
        return (package, path)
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
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        parser.parse() // Sloppy ePubs fail halfway; whatever was read by then is still useful.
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

    var titles: [String] = [], authors: [String] = [], subjects: [String] = []
    var language: String?, series: String?, seriesIndex: String?, coverID: String?
    var items: [Item] = []

    private var text = "", attributes: [String: String] = [:]
    private var creators: [(id: String?, name: String, role: String?)] = []
    private var roles: [String: String] = [:]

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
        if namespaceURI == "http://purl.org/dc/elements/1.1/" {
            switch name {
            case "title": titles.append(value)
            case "creator":
                let role = attributes.first { $0.key == "role" || $0.key.hasSuffix(":role") }?.value
                creators.append((attributes["id"], value, role))
            case "subject": subjects.append(value)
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
