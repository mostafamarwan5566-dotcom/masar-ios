import Compression
import Foundation

enum ZipWriterError: LocalizedError {
    case emptySelection
    case tooLarge
    case cannotRead(String)
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .emptySelection: return "مفيش ملفات مطلوب ضغطها."
        case .tooLarge: return "الملفات كبيرة جدًا لإنشاء أرشيف ZIP (الحد 4 جيجابايت)."
        case .cannotRead(let name): return "تعذّر قراءة «\(name)»."
        case .writeFailed: return "تعذّر إنشاء ملف الـ ZIP."
        }
    }
}

enum ZipWriter {
    private struct PendingItem {
        let sourceURL: URL
        let archivePath: String
        let isDirectory: Bool
        let size: Int64
        let modified: Date
    }

    private struct CentralRecord {
        let nameData: Data
        let flags: UInt16
        let method: UInt16
        let dosTime: UInt16
        let dosDate: UInt16
        let crc: UInt32
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localOffset: UInt32
        let externalAttributes: UInt32
    }

    private static let maxDeflateSize: Int64 = 16 * 1024 * 1024

    static func zip(items: [URL], to zipURL: URL, password: String? = nil, progress: ((Double) -> Void)? = nil) throws {
        let fm = FileManager.default
        let pending = try collect(items: items)
        guard !pending.isEmpty else { throw ZipWriterError.emptySelection }
        let passwordValue: String? = (password?.isEmpty == false) ? password : nil
        if fm.fileExists(atPath: zipURL.path) {
            try? fm.removeItem(at: zipURL)
        }
        guard fm.createFile(atPath: zipURL.path, contents: nil) else {
            throw ZipWriterError.writeFailed
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: zipURL)
        } catch {
            throw ZipWriterError.writeFailed
        }
        defer { try? handle.close() }

        var offset: UInt64 = 0
        var records: [CentralRecord] = []
        let total = pending.count
        var processed = 0

        for item in pending {
            defer {
                processed += 1
                progress?(Double(processed) / Double(max(1, total)))
            }
            let nameData = Data(item.archivePath.utf8)
            if nameData.count > Int(UInt16.max) {
                throw ZipWriterError.tooLarge
            }
            let (dosTime, dosDate) = dosDateTime(item.modified)
            let external: UInt32 = item.isDirectory
                ? (UInt32(0o040755) << 16 | 0x10)
                : (UInt32(0o100644) << 16)
            if offset > UInt64(UInt32.max) {
                throw ZipWriterError.tooLarge
            }
            let localOffset = UInt32(offset)

            if item.isDirectory {
                let header = localHeader(nameData: nameData, flags: 0x0800, method: 0, dosTime: dosTime, dosDate: dosDate, crc: 0, compressedSize: 0, uncompressedSize: 0)
                try write(header, to: handle, offset: &offset)
                try write(nameData, to: handle, offset: &offset)
                records.append(CentralRecord(
                    nameData: nameData, flags: 0x0800, method: 0, dosTime: dosTime, dosDate: dosDate,
                    crc: 0, compressedSize: 0, uncompressedSize: 0,
                    localOffset: localOffset, externalAttributes: external
                ))
                continue
            }

            if item.size > Int64(UInt32.max) {
                throw ZipWriterError.tooLarge
            }
            if item.size <= maxDeflateSize {
                let data: Data
                do {
                    data = try Data(contentsOf: item.sourceURL)
                } catch {
                    throw ZipWriterError.cannotRead(item.archivePath)
                }
                let crc = crc32(data)
                var method: UInt16 = 0
                var payload = data
                if !data.isEmpty, let deflated = deflate(data), deflated.count < data.count {
                    method = 8
                    payload = deflated
                }
                var flags: UInt16 = 0x0800
                if let pw = passwordValue {
                    let checkByte = UInt8((crc >> 24) & 0xFF)
                    payload = ZipEncryption.encryptZipCrypto(payload, password: pw, checkByte: checkByte)
                    flags = 0x0801
                }
                let compressedSize = UInt32(payload.count)
                let uncompressedSize = UInt32(data.count)
                let header = localHeader(nameData: nameData, flags: flags, method: method, dosTime: dosTime, dosDate: dosDate, crc: crc, compressedSize: compressedSize, uncompressedSize: uncompressedSize)
                try write(header, to: handle, offset: &offset)
                try write(nameData, to: handle, offset: &offset)
                try write(payload, to: handle, offset: &offset)
                records.append(CentralRecord(
                    nameData: nameData, flags: flags, method: method, dosTime: dosTime, dosDate: dosDate,
                    crc: crc, compressedSize: compressedSize, uncompressedSize: uncompressedSize,
                    localOffset: localOffset, externalAttributes: external
                ))
            } else {
                let crc: UInt32
                do {
                    crc = try crc32File(item.sourceURL)
                } catch {
                    throw ZipWriterError.cannotRead(item.archivePath)
                }
                let size32 = UInt32(item.size)
                var flags: UInt16 = 0x0800
                var compressedSize = size32
                var encryptedHeader = Data()
                var cryptoState: ZipEncryption.ZipCryptoState?
                if let pw = passwordValue {
                    let checkByte = UInt8((crc >> 24) & 0xFF)
                    var state = ZipEncryption.ZipCryptoState(password: pw)
                    encryptedHeader = ZipEncryption.zipCryptoHeader(checkByte: checkByte, state: &state)
                    cryptoState = state
                    flags = 0x0801
                    compressedSize = size32 + UInt32(encryptedHeader.count)
                }
                let header = localHeader(nameData: nameData, flags: flags, method: 0, dosTime: dosTime, dosDate: dosDate, crc: crc, compressedSize: compressedSize, uncompressedSize: size32)
                try write(header, to: handle, offset: &offset)
                try write(nameData, to: handle, offset: &offset)
                if let state = cryptoState {
                    try write(encryptedHeader, to: handle, offset: &offset)
                    try streamEncryptedFile(item.sourceURL, state: state, to: handle, offset: &offset)
                } else {
                    try streamFile(item.sourceURL, to: handle, offset: &offset)
                }
                records.append(CentralRecord(
                    nameData: nameData, flags: flags, method: 0, dosTime: dosTime, dosDate: dosDate,
                    crc: crc, compressedSize: compressedSize, uncompressedSize: size32,
                    localOffset: localOffset, externalAttributes: external
                ))
            }
        }

        guard records.count <= Int(UInt16.max) else { throw ZipWriterError.tooLarge }
        let cdStart = offset
        if cdStart > UInt64(UInt32.max) { throw ZipWriterError.tooLarge }
        var cdData = Data()
        for record in records {
            cdData.appendLE(uint32: 0x02014b50)
            cdData.appendLE(uint16: 0x031E)
            cdData.appendLE(uint16: 20)
            cdData.appendLE(uint16: record.flags)
            cdData.appendLE(uint16: record.method)
            cdData.appendLE(uint16: record.dosTime)
            cdData.appendLE(uint16: record.dosDate)
            cdData.appendLE(uint32: record.crc)
            cdData.appendLE(uint32: record.compressedSize)
            cdData.appendLE(uint32: record.uncompressedSize)
            cdData.appendLE(uint16: UInt16(record.nameData.count))
            cdData.appendLE(uint16: 0)
            cdData.appendLE(uint16: 0)
            cdData.appendLE(uint16: 0)
            cdData.appendLE(uint16: 0)
            cdData.appendLE(uint32: record.externalAttributes)
            cdData.appendLE(uint32: record.localOffset)
            cdData.append(record.nameData)
        }
        if cdData.count > Int(UInt32.max) { throw ZipWriterError.tooLarge }
        try write(cdData, to: handle, offset: &offset)

        var eocd = Data()
        eocd.appendLE(uint32: 0x06054b50)
        eocd.appendLE(uint16: 0)
        eocd.appendLE(uint16: 0)
        eocd.appendLE(uint16: UInt16(records.count))
        eocd.appendLE(uint16: UInt16(records.count))
        eocd.appendLE(uint32: UInt32(cdData.count))
        eocd.appendLE(uint32: UInt32(cdStart))
        eocd.appendLE(uint16: 0)
        try write(eocd, to: handle, offset: &offset)
        try? handle.synchronize()
    }

    // MARK: - Collecting items

    private static func collect(items: [URL]) throws -> [PendingItem] {
        var result: [PendingItem] = []
        for url in items {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDirectory = values?.isDirectory ?? false
            let modified = values?.contentModificationDate ?? Date()
            let name = url.lastPathComponent
            if name.isEmpty { continue }
            if isDirectory {
                result.append(PendingItem(sourceURL: url, archivePath: name + "/", isDirectory: true, size: 0, modified: modified))
                let children = collectDirectory(url)
                for (child, relative) in children {
                    let childValues = try? child.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
                    let childIsDirectory = childValues?.isDirectory ?? false
                    let childSize = Int64(childValues?.fileSize ?? 0)
                    let childModified = childValues?.contentModificationDate ?? modified
                    result.append(PendingItem(
                        sourceURL: child,
                        archivePath: name + "/" + relative + (childIsDirectory ? "/" : ""),
                        isDirectory: childIsDirectory,
                        size: childIsDirectory ? 0 : childSize,
                        modified: childModified
                    ))
                }
            } else {
                result.append(PendingItem(
                    sourceURL: url,
                    archivePath: name,
                    isDirectory: false,
                    size: Int64(values?.fileSize ?? 0),
                    modified: modified
                ))
            }
        }
        return result
    }

    private static func collectDirectory(_ root: URL) -> [(URL, String)] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles],
            errorHandler: nil
        ) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var items: [(URL, String)] = []
        for case let url as URL in enumerator {
            let standardized = url.standardizedFileURL.path
            guard standardized.hasPrefix(rootPath + "/") else { continue }
            let relative = String(standardized.dropFirst(rootPath.count + 1))
            items.append((url, relative))
        }
        items.sort { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
        return items
    }

    // MARK: - Binary helpers

    private static func localHeader(nameData: Data, flags: UInt16, method: UInt16, dosTime: UInt16, dosDate: UInt16, crc: UInt32, compressedSize: UInt32, uncompressedSize: UInt32) -> Data {
        var header = Data()
        header.appendLE(uint32: 0x04034b50)
        header.appendLE(uint16: 20)
        header.appendLE(uint16: flags)
        header.appendLE(uint16: method)
        header.appendLE(uint16: dosTime)
        header.appendLE(uint16: dosDate)
        header.appendLE(uint32: crc)
        header.appendLE(uint32: compressedSize)
        header.appendLE(uint32: uncompressedSize)
        header.appendLE(uint16: UInt16(nameData.count))
        header.appendLE(uint16: 0)
        return header
    }

    private static func write(_ data: Data, to handle: FileHandle, offset: inout UInt64) throws {
        do {
            try handle.write(contentsOf: data)
            offset += UInt64(data.count)
        } catch {
            throw ZipWriterError.writeFailed
        }
    }

    private static func streamFile(_ url: URL, to handle: FileHandle, offset: inout UInt64) throws {
        let source: FileHandle
        do {
            source = try FileHandle(forReadingFrom: url)
        } catch {
            throw ZipWriterError.cannotRead(url.lastPathComponent)
        }
        defer { try? source.close() }
        while true {
            let chunk: Data?
            do {
                chunk = try source.read(upToCount: 1024 * 1024)
            } catch {
                throw ZipWriterError.cannotRead(url.lastPathComponent)
            }
            guard let chunk = chunk, !chunk.isEmpty else { break }
            try write(chunk, to: handle, offset: &offset)
        }
    }

    private static func streamEncryptedFile(_ url: URL, state initial: ZipEncryption.ZipCryptoState, to handle: FileHandle, offset: inout UInt64) throws {
        let source: FileHandle
        do {
            source = try FileHandle(forReadingFrom: url)
        } catch {
            throw ZipWriterError.cannotRead(url.lastPathComponent)
        }
        defer { try? source.close() }
        var state = initial
        while true {
            let chunk: Data?
            do {
                chunk = try source.read(upToCount: 1024 * 1024)
            } catch {
                throw ZipWriterError.cannotRead(url.lastPathComponent)
            }
            guard let chunk = chunk, !chunk.isEmpty else { break }
            let encrypted = ZipEncryption.encryptZipCryptoChunk(chunk, state: &state)
            try write(encrypted, to: handle, offset: &offset)
        }
    }

    private static func deflate(_ data: Data) -> Data? {
        let capacity = data.count + data.count / 8 + 1024
        var output = Data(count: capacity)
        let encoded: Int = output.withUnsafeMutableBytes { outPtr -> Int in
            data.withUnsafeBytes { inPtr -> Int in
                guard let outBase = outPtr.bindMemory(to: UInt8.self).baseAddress,
                      let inBase = inPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(outBase, capacity, inBase, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard encoded > 0 else { return nil }
        return output.prefix(encoded)
    }

    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var value = UInt32(i)
            for _ in 0..<8 {
                if value & 1 != 0 {
                    value = 0xEDB88320 ^ (value >> 1)
                } else {
                    value >>= 1
                }
            }
            table[i] = value
        }
        return table
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func crc32File(_ url: URL) throws -> UInt32 {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ZipWriterError.cannotRead(url.lastPathComponent)
        }
        defer { try? handle.close() }
        var crc: UInt32 = 0xFFFFFFFF
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: 1024 * 1024)
            } catch {
                throw ZipWriterError.cannotRead(url.lastPathComponent)
            }
            guard let data = chunk, !data.isEmpty else { break }
            for byte in data {
                crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, comps.year ?? 2024))
        let month = max(1, min(12, comps.month ?? 1))
        let day = max(1, min(31, comps.day ?? 1))
        let hour = max(0, min(23, comps.hour ?? 0))
        let minute = max(0, min(59, comps.minute ?? 0))
        let second = max(0, min(59, comps.second ?? 0)) / 2
        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}

private extension Data {
    mutating func appendLE(uint16 value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendLE(uint32 value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
