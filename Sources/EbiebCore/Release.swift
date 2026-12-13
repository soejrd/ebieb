import CryptoKit
import Foundation

/// A published version on GitHub.
public struct Release: Sendable, Equatable {
    public let version: String
    public let download: URL
    /// SHA-256 of the download as GitHub reports it.
    public let sha256: String

    public init(version: String, download: URL, sha256: String) {
        self.version = version; self.download = download; self.sha256 = sha256
    }

    /// Reads GitHub's "latest release" answer. nil if it has no usable download.
    public init?(github data: Data) {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL; let digest: String? }
            let tag_name: String
            let assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let asset = answer.assets.first(where: { $0.name == "ebieb.zip" }),
              asset.browser_download_url.scheme == "https",
              let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
        version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        download = asset.browser_download_url
        sha256 = String(digest.dropFirst("sha256:".count))
    }

    public func isNewer(than current: String) -> Bool {
        func numbers(_ text: String) -> [Int] { text.split(separator: ".").map { Int($0) ?? 0 } }
        let new = numbers(version), old = numbers(current)
        for i in 0..<max(new.count, old.count) {
            let a = i < new.count ? new[i] : 0, b = i < old.count ? old[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    public func matches(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256.lowercased()
    }
}
