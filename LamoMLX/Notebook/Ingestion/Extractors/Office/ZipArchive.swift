import Compression
import Foundation

/// Reads a ZIP container: Word, PowerPoint, Excel, OpenDocument and EPUB files
/// are ZIP archives of XML. Only what those formats use is supported: stored
/// and deflated entries, no encryption, no ZIP64.
nonisolated struct ZipArchive {
    nonisolated enum Failure: Error, Equatable {
        case notAnArchive
        case unsupported
        case tooLarge
        case damaged
    }

    private nonisolated struct Entry {
        var method: UInt16
        var isEncrypted: Bool
        var compressedSize: Int
        var size: Int
        var headerOffset: Int
    }

    /// Largest unpacked entry. A file may claim any size, and a small archive
    /// can unpack to gigabytes.
    static let maxEntryBytes = 96 * 1024 * 1024

    private let data: Data
    private var entries: [String: Entry] = [:]
    /// In the order of the archive.
    private(set) var names: [String] = []

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    init(data: Data) throws {
        // A slice would keep the indices of its parent.
        self.data = data.startIndex == 0 ? data : Data(data)
        guard let end = endOfCentralDirectory() else { throw Failure.notAnArchive }
        let count = Int(u16(end + 10))
        var offset = Int(u32(end + 16))
        guard offset != 0xFFFF_FFFF else { throw Failure.unsupported }
        for _ in 0..<count {
            guard offset + 46 <= self.data.count, u32(offset) == 0x0201_4B50 else {
                throw Failure.damaged
            }
            let nameLength = Int(u16(offset + 28))
            let extraLength = Int(u16(offset + 30))
            let commentLength = Int(u16(offset + 32))
            guard offset + 46 + nameLength <= self.data.count else { throw Failure.damaged }
            let name = String(
                decoding: self.data[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
            entries[name] = Entry(
                method: u16(offset + 10), isEncrypted: u16(offset + 8) & 1 == 1,
                compressedSize: Int(u32(offset + 20)), size: Int(u32(offset + 24)),
                headerOffset: Int(u32(offset + 42)))
            names.append(name)
            offset += 46 + nameLength + extraLength + commentLength
        }
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    /// Nil when there is no such entry.
    func contents(of name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        guard !entry.isEncrypted else { throw Failure.unsupported }
        guard entry.size <= Self.maxEntryBytes else { throw Failure.tooLarge }
        let header = entry.headerOffset
        guard header + 30 <= data.count, u32(header) == 0x0403_4B50 else { throw Failure.damaged }
        // The local header has its own name and extra field lengths.
        let start = header + 30 + Int(u16(header + 26)) + Int(u16(header + 28))
        let end = start + entry.compressedSize
        guard start <= end, end <= data.count else { throw Failure.damaged }
        switch entry.method {
        case 0:
            return Data(data[start..<end])
        case 8:
            return try inflate(start..<end, size: entry.size)
        default:
            throw Failure.unsupported
        }
    }

    // MARK: - Bytes

    private func inflate(_ range: Range<Int>, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { source -> Int in
                guard let target = target.bindMemory(to: UInt8.self).baseAddress,
                    let base = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                // COMPRESSION_ZLIB is the raw DEFLATE stream ZIP uses.
                return compression_decode_buffer(
                    target, size, base + range.lowerBound, range.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw Failure.damaged }
        return output
    }

    /// The record sits at the end, before a comment of up to 64 KB.
    private func endOfCentralDirectory() -> Int? {
        guard data.count >= 22 else { return nil }
        let lowest = max(0, data.count - 22 - 65_535)
        var offset = data.count - 22
        while offset >= lowest {
            if u32(offset) == 0x0605_4B50 { return offset }
            offset -= 1
        }
        return nil
    }

    private func u16(_ offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private func u32(_ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(u16(offset)) | UInt32(u16(offset + 2)) << 16
    }
}
