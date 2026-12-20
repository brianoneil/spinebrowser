import Compression
import Foundation

/// Reads the files out of a ZIP archive: stored and deflated entries, which is all a Chrome
/// extension package holds. No encryption and no ZIP64. Nothing here runs a tool, so it works
/// inside the sandbox and on iOS.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let offset: Int
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    enum Failure: Error, CustomStringConvertible {
        case notAZip
        case unsupported(String)
        case corrupt(String)

        var description: String {
            switch self {
            case .notAZip: "not a ZIP archive"
            case .unsupported(let what): "unsupported ZIP feature: \(what)"
            case .corrupt(let what): "corrupt ZIP archive: \(what)"
            }
        }
    }

    private let data: Data
    let entries: [Entry]

    init(_ source: Data) throws {
        // A fresh copy, so offsets count from zero whatever slice the caller passed.
        let data = Data(source)
        self.data = data
        guard data.count >= 22 else { throw Failure.notAZip }

        // The end-of-central-directory record sits at the very end, behind an optional comment.
        var end = -1
        var position = data.count - 22
        let floor = max(0, data.count - 22 - 65_535)
        while position >= floor {
            if Self.u32(data, position) == 0x0605_4B50 { end = position; break }
            position -= 1
        }
        guard end >= 0 else { throw Failure.notAZip }

        let count = Int(Self.u16(data, end + 10))
        let directoryOffset = Int(Self.u32(data, end + 16))
        if count == 0xFFFF || directoryOffset == 0xFFFF_FFFF { throw Failure.unsupported("ZIP64") }

        var entries: [Entry] = []
        var cursor = directoryOffset
        for _ in 0..<count {
            guard cursor + 46 <= data.count, Self.u32(data, cursor) == 0x0201_4B50 else {
                throw Failure.corrupt("central directory")
            }
            let flags = Self.u16(data, cursor + 8)
            if flags & 1 != 0 { throw Failure.unsupported("encryption") }
            let method = Self.u16(data, cursor + 10)
            let compressed = Int(Self.u32(data, cursor + 20))
            let size = Int(Self.u32(data, cursor + 24))
            let nameLength = Int(Self.u16(data, cursor + 28))
            let extraLength = Int(Self.u16(data, cursor + 30))
            let commentLength = Int(Self.u16(data, cursor + 32))
            let offset = Int(Self.u32(data, cursor + 42))
            guard cursor + 46 + nameLength <= data.count else { throw Failure.corrupt("entry name") }
            let nameBytes = data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength))
            let name = String(decoding: nameBytes, as: UTF8.self)
            entries.append(Entry(name: name, method: method, compressedSize: compressed, size: size, offset: offset))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        self.entries = entries
    }

    /// The bytes of one entry.
    func contents(of entry: Entry) throws -> Data {
        let header = entry.offset
        guard header + 30 <= data.count, Self.u32(data, header) == 0x0403_4B50 else { throw Failure.corrupt("local header of \(entry.name)") }
        let start = header + 30 + Int(Self.u16(data, header + 26)) + Int(Self.u16(data, header + 28))
        guard start + entry.compressedSize <= data.count else { throw Failure.corrupt("data of \(entry.name)") }
        let packed = data.subdata(in: start..<(start + entry.compressedSize))

        switch entry.method {
        case 0:
            return packed
        case 8:
            if entry.size == 0 { return Data() }
            var output = Data(count: entry.size)
            let written = output.withUnsafeMutableBytes { destination in
                packed.withUnsafeBytes { source in
                    compression_decode_buffer(
                        destination.bindMemory(to: UInt8.self).baseAddress!, entry.size,
                        source.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                        nil, COMPRESSION_ZLIB
                    )
                }
            }
            guard written == entry.size else { throw Failure.corrupt("deflated data of \(entry.name)") }
            return output
        default:
            throw Failure.unsupported("compression method \(entry.method)")
        }
    }

    /// Writes every file under `folder`. A name that would land outside it is skipped.
    func extract(to folder: URL) throws {
        let fileManager = FileManager.default
        let root = folder.standardizedFileURL.path
        for entry in entries {
            let parts = entry.name.split(separator: "/", omittingEmptySubsequences: true)
            guard !parts.isEmpty, !entry.name.hasPrefix("/"), !entry.name.contains("\\"), !parts.contains("..") else { continue }
            let target = folder.appendingPathComponent(parts.joined(separator: "/"), isDirectory: entry.isDirectory)
            guard target.standardizedFileURL.path.hasPrefix(root + "/") else { continue }
            if entry.isDirectory {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents(of: entry).write(to: target, options: .atomic)
            }
        }
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) | UInt32(data[offset + 1]) << 8 | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
    }
}
