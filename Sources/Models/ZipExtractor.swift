import Compression
import Foundation

/// Minimal ZIP extractor for extension packages (stored + deflate entries,
/// regular files and directories). Uses only Foundation + Compression, so it
/// works on iOS without third-party dependencies.
enum ZipExtractor {
    enum ZipError: LocalizedError {
        case notAZip
        case corrupt
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notAZip: return "الملف ده مش zip صالح."
            case .corrupt: return "ملف الـ zip فيه بيانات تالفة."
            case .tooLarge: return "ملف الـ zip كبير جدًا."
            }
        }
    }

    private struct Entry {
        let name: String
        let method: Int
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    static func extract(zipURL: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let data: Data
        do {
            data = try Data(contentsOf: zipURL, options: [.mappedIfSafe])
        } catch {
            throw ZipError.corrupt
        }
        let entries = try readCentralDirectory(data)
        if entries.isEmpty {
            throw ZipError.notAZip
        }
        let maxTotal: Int64 = 512 * 1024 * 1024
        var totalWritten: Int64 = 0

        for entry in entries {
            let cleanName = entry.name.replacingOccurrences(of: "\\", with: "/")
            let isDirectory = cleanName.hasSuffix("/")
            let components = cleanName.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
            if components.isEmpty { continue }
            if components.contains("..") || cleanName.hasPrefix("/") || cleanName.hasPrefix("__MACOSX/") || components.last == ".DS_Store" {
                continue
            }
            guard let fileData = try payload(for: entry, in: data) else { continue }
            // Components are validated above (no "..", no leading slash), so
            // appending them keeps every write strictly inside `destination`.
            // (Avoid `standardizedFileURL` prefix checks: on iOS they can
            // resolve existing directories differently from new files.)
            let target = components.reduce(destination) { $0.appendingPathComponent($1) }
            if isDirectory {
                try? fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            totalWritten += Int64(fileData.count)
            if totalWritten > maxTotal { throw ZipError.tooLarge }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileData.write(to: target, options: .atomic)
        }
    }

    private static func readCentralDirectory(_ data: Data) throws -> [Entry] {
        let count = data.count
        guard count >= 22 else { throw ZipError.notAZip }
        let eocdSignature: UInt32 = 0x06054b50
        var eocdOffset: Int?
        let searchStart = max(0, count - 22 - 65535)
        var i = count - 22
        while i >= searchStart {
            if data.uint32LE(at: i) == eocdSignature {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset else { throw ZipError.notAZip }
        let entryCount = Int(data.uint16LE(at: eocd + 10))
        let cdOffset = Int(data.uint32LE(at: eocd + 16))
        guard cdOffset >= 0, cdOffset <= count, entryCount >= 0, entryCount < 100_000 else {
            throw ZipError.corrupt
        }

        var entries: [Entry] = []
        var cursor = cdOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= count, data.uint32LE(at: cursor) == 0x02014b50 else {
                throw ZipError.corrupt
            }
            let flags = data.uint16LE(at: cursor + 8)
            let method = Int(data.uint16LE(at: cursor + 10))
            let compressedSize = Int(data.uint32LE(at: cursor + 20))
            let uncompressedSize = Int(data.uint32LE(at: cursor + 24))
            let nameLength = Int(data.uint16LE(at: cursor + 28))
            let extraLength = Int(data.uint16LE(at: cursor + 30))
            let commentLength = Int(data.uint16LE(at: cursor + 32))
            let localOffset = Int(data.uint32LE(at: cursor + 42))
            let nameStart = cursor + 46
            guard nameStart + nameLength <= count else { throw ZipError.corrupt }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            let name: String
            if flags & 0x800 != 0 {
                name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            } else if let utf8 = String(data: nameData, encoding: .utf8) {
                name = utf8
            } else {
                name = String(data: nameData, encoding: .isoLatin1) ?? String(decoding: nameData, as: UTF8.self)
            }
            entries.append(Entry(
                name: name,
                method: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localOffset
            ))
            cursor = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    private static func payload(for entry: Entry, in data: Data) throws -> Data? {
        let count = data.count
        let offset = entry.localHeaderOffset
        guard offset >= 0, offset + 30 <= count, data.uint32LE(at: offset) == 0x04034b50 else {
            throw ZipError.corrupt
        }
        let nameLength = Int(data.uint16LE(at: offset + 26))
        let extraLength = Int(data.uint16LE(at: offset + 28))
        let dataStart = offset + 30 + nameLength + extraLength
        let dataEnd = dataStart + entry.compressedSize
        guard dataStart >= 0, dataEnd <= count else { throw ZipError.corrupt }
        let compressed = data.subdata(in: dataStart..<dataEnd)

        switch entry.method {
        case 0:
            return compressed
        case 8:
            return inflateRaw(compressed, expectedSize: entry.uncompressedSize)
        default:
            // Unsupported compression method for this entry: skip it.
            return nil
        }
    }

    private static func inflateRaw(_ compressed: Data, expectedSize: Int) -> Data? {
        if expectedSize == 0 { return Data() }
        if expectedSize > 256 * 1024 * 1024 { return nil }
        var output = Data(count: expectedSize)
        let decoded: Int = output.withUnsafeMutableBytes { outPtr -> Int in
            compressed.withUnsafeBytes { inPtr -> Int in
                guard let outBase = outPtr.bindMemory(to: UInt8.self).baseAddress,
                      let inBase = inPtr.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(outBase, expectedSize, inBase, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        if decoded == 0 && expectedSize > 0 {
            // Some encoders pad the stream; try again with a slightly larger buffer.
            let larger = expectedSize + 1024
            var out2 = Data(count: larger)
            let decoded2: Int = out2.withUnsafeMutableBytes { outPtr -> Int in
                compressed.withUnsafeBytes { inPtr -> Int in
                    guard let outBase = outPtr.bindMemory(to: UInt8.self).baseAddress,
                          let inBase = inPtr.bindMemory(to: UInt8.self).baseAddress else {
                        return 0
                    }
                    return compression_decode_buffer(outBase, larger, inBase, compressed.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard decoded2 >= expectedSize else { return nil }
            return out2.prefix(expectedSize)
        }
        guard decoded == expectedSize else {
            if decoded > 0 && decoded <= expectedSize {
                return output.prefix(decoded)
            }
            return nil
        }
        return output
    }
}

private extension Data {
    func uint16LE(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        let base = startIndex + offset
        return UInt16(self[base]) | (UInt16(self[base + 1]) << 8)
    }

    func uint32LE(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        let base = startIndex + offset
        return UInt32(self[base])
            | (UInt32(self[base + 1]) << 8)
            | (UInt32(self[base + 2]) << 16)
            | (UInt32(self[base + 3]) << 24)
    }
}
