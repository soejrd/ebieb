import Compression
import Foundation

public enum ZipError: Error { case notAZip, unsupported, encrypted, corrupt, entryMissing, tooLarge }

/// Minimal read-only zip reader: just enough to pull single files out of an ePub
/// without reading the whole archive (which matters over USB).
/// Every offset comes from an untrusted file, so all reads are bounds-checked.
struct ZipReader {
    struct Entry { let method: UInt16; let isEncrypted: Bool; let compressed: Int; let size: Int; let offset: Int }

    private static let maxEntrySize = 64 * 1024 * 1024
    private let handle: FileHandle
    private let fileSize: Int
    let entries: [String: Entry]
    /// Sloppy ePubs mix up upper and lower case, backslashes and leading slashes.
    private let looseNames: [String: String]

    private static func loose(_ name: String) -> String {
        name.replacing("\\", with: "/").split(separator: "/").filter { $0 != "." }.joined(separator: "/").lowercased()
    }

    private func entry(_ name: String) -> Entry? { entries[name] ?? looseNames[Self.loose(name)].flatMap { entries[$0] } }

    func contains(_ name: String) -> Bool { entry(name) != nil }

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        fileSize = Int(try handle.seekToEnd())
        guard fileSize >= 22 else { throw ZipError.notAZip }

        let tailSize = min(fileSize, 22 + 65535)
        let tail = try Self.read(handle, at: fileSize - tailSize, count: tailSize)
        guard let end = stride(from: tail.count - 22, through: 0, by: -1)
            .first(where: { tail.u32($0) == 0x0605_4b50 }) else { throw ZipError.notAZip }

        let count = Int(tail.u16(end + 10)), dirSize = Int(tail.u32(end + 12)), dirOffset = Int(tail.u32(end + 16))
        guard dirOffset != 0xFFFF_FFFF, count != 0xFFFF else { throw ZipError.unsupported }
        let endOffset = fileSize - tailSize + end
        guard dirSize <= endOffset, dirSize <= Self.maxEntrySize else { throw ZipError.corrupt }
        // Extra bytes in front of the zip shift every offset by the same amount.
        let shift = max(0, endOffset - dirSize - dirOffset)
        guard dirOffset + shift + dirSize <= fileSize else { throw ZipError.corrupt }

        let dir = try Self.read(handle, at: dirOffset + shift, count: dirSize)
        var found: [String: Entry] = [:]
        var p = 0
        while p + 46 <= dir.count, dir.u32(p) == 0x0201_4b50 {
            let nameLength = Int(dir.u16(p + 28))
            let next = p + 46 + nameLength + Int(dir.u16(p + 30)) + Int(dir.u16(p + 32))
            guard next <= dir.count else { throw ZipError.corrupt }
            let name = String(decoding: dir[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            found[name] = Entry(method: dir.u16(p + 10), isEncrypted: dir.u16(p + 8) & 1 == 1, compressed: Int(dir.u32(p + 20)),
                                size: Int(dir.u32(p + 24)), offset: Int(dir.u32(p + 42)) + shift)
            p = next
        }
        entries = found
        looseNames = Dictionary(found.keys.map { (Self.loose($0), $0) }) { first, _ in first }
    }

    func data(for name: String) throws -> Data {
        guard let entry = entry(name) else { throw ZipError.entryMissing }
        guard !entry.isEncrypted else { throw ZipError.encrypted }
        guard entry.size <= Self.maxEntrySize, entry.compressed <= Self.maxEntrySize else { throw ZipError.tooLarge }
        guard entry.offset + 30 <= fileSize else { throw ZipError.corrupt }
        let header = try Self.read(handle, at: entry.offset, count: 30)
        guard header.u32(0) == 0x0403_4b50 else { throw ZipError.corrupt }
        let start = entry.offset + 30 + Int(header.u16(26)) + Int(header.u16(28))
        guard start + entry.compressed <= fileSize else { throw ZipError.corrupt }
        guard entry.size > 0 else { return Data() }
        let raw = try Self.read(handle, at: start, count: entry.compressed)

        switch entry.method {
        case 0: return Data(raw)
        case 8:
            var output = [UInt8](repeating: 0, count: entry.size)
            let written = raw.withUnsafeBytes { source in
                compression_decode_buffer(&output, entry.size, source.bindMemory(to: UInt8.self).baseAddress!,
                                          raw.count, nil, COMPRESSION_ZLIB)
            }
            guard written == entry.size else { throw ZipError.corrupt }
            return Data(output)
        default: throw ZipError.unsupported
        }
    }

    /// Reads exactly `count` bytes.
    private static func read(_ handle: FileHandle, at offset: Int, count: Int) throws -> [UInt8] {
        try handle.seek(toOffset: UInt64(offset))
        var result: [UInt8] = []
        while result.count < count {
            guard let part = try handle.read(upToCount: count - result.count), !part.isEmpty else { throw ZipError.corrupt }
            result.append(contentsOf: part)
        }
        return result
    }
}

private extension [UInt8] {
    func u16(_ i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
}
