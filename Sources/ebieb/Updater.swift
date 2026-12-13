import AppKit
import EbiebCore
import SwiftUI

/// Looks for a newer version on GitHub and, when asked, replaces this app with it.
@Observable
final class Updater {
    enum Failure: Error { case notInstalled, download, invalid }

    var available: Release?
    var isInstalling = false

    private static let latest = URL(string: "https://api.github.com/repos/soejrd/ebieb/releases/latest")!
    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// Now and every six hours, for as long as the app runs.
    func start() {
        Task {
            while !Task.isCancelled {
                await check()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    /// Silent when it fails: no internet isn't worth bothering anyone about.
    func check() async {
        var request = URLRequest(url: Self.latest, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("ebieb", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = Release(github: data) else { return }
        available = release.isNewer(than: Self.currentVersion) ? release : nil
    }

    /// Puts the new version in place of the running one. The old one keeps running until `relaunch`.
    func install(_ release: Release) async throws {
        isInstalling = true
        defer { isInstalling = false }
        let app = Bundle.main.bundleURL
        // macOS runs a freshly downloaded app from a read-only copy until it's moved to Programma's.
        guard !app.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw Failure.notInstalled }
        guard let (file, response) = try? await URLSession.shared.download(from: release.download),
              (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.download }
        try await Self.replace(app, with: file, release: release, identifier: Bundle.main.bundleIdentifier ?? "")
    }

    @concurrent private static func replace(_ app: URL, with zip: URL, release: Release, identifier: String) async throws {
        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder); try? files.removeItem(at: zip) }
        guard release.matches(zip) else { throw Failure.invalid }
        try run("/usr/bin/ditto", "-x", "-k", zip.path, folder.path)
        let new = folder.appending(path: "ebieb.app")
        let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == identifier,
              info?["CFBundleShortVersionString"] as? String == release.version else { throw Failure.invalid }
        try run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path)
        _ = try files.replaceItemAt(app, withItemAt: new)
    }

    nonisolated private static func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.invalid }
    }

    func relaunch() {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$1\"",
                             String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }
}
