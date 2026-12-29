import Foundation
import zlib

/// One entry inside a ZIP archive.
public struct ZipEntry: Equatable {
    public let name: String
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

public enum ZipArchiveError: Error, Equatable {
    case invalidArchive(String)
    case unsupportedCompression(UInt16)
    case uncompressionFailed
}

/// Minimal ZIP reader/writer (stored + raw deflate), enough for OmniGraffle `.graffle` packages.
public enum ZipArchive {

    // MARK: - Writing

    /// Build a ZIP archive (deflate compression, fallback to stored). Deterministic: fixed DOS timestamp.
    public static func archive(entries: [ZipEntry]) -> Data {
        var output: [UInt8] = []
        output.reserveCapacity(entries.reduce(0) { $0 + $1.data.count / 2 + 128 })
        struct CentralRecord {
            let nameBytes: [UInt8]
            let method: UInt16
            let crc: UInt32
            let compressedSize: UInt32
            let uncompressedSize: UInt32
            let localHeaderOffset: UInt32
        }
        var records: [CentralRecord] = []

        for entry in entries {
            let nameBytes = Array(entry.name.utf8)
            let raw = [UInt8](entry.data)
            let crc = crc32Value(raw)
            let compressed = deflateRaw(entry.data)
            let method: UInt16
            let payload: [UInt8]
            if let compressed, compressed.count < raw.count {
                method = 8
                payload = [UInt8](compressed)
            } else {
                method = 0
                payload = raw
            }
            let localOffset = UInt32(output.count)
            // Local file header
            appendU32(&output, 0x04034b50)
            appendU16(&output, 20)               // version needed
            appendU16(&output, 0x0800)           // UTF-8 names
            appendU16(&output, method)
            appendU16(&output, dosTime)          // fixed time
            appendU16(&output, dosDate)          // fixed date (1980-01-01)
            appendU32(&output, crc)
            appendU32(&output, UInt32(payload.count))
            appendU32(&output, UInt32(raw.count))
            appendU16(&output, UInt16(nameBytes.count))
            appendU16(&output, 0)                // extra length
            output.append(contentsOf: nameBytes)
            output.append(contentsOf: payload)
            records.append(CentralRecord(
                nameBytes: nameBytes,
                method: method,
                crc: crc,
                compressedSize: UInt32(payload.count),
                uncompressedSize: UInt32(raw.count),
                localHeaderOffset: localOffset
            ))
        }

        let centralOffset = UInt32(output.count)
        for record in records {
            appendU32(&output, 0x02014b50)
            appendU16(&output, 0x031E)           // version made by (Unix, 3.0)
            appendU16(&output, 20)               // version needed
            appendU16(&output, 0x0800)
            appendU16(&output, record.method)
            appendU16(&output, dosTime)
            appendU16(&output, dosDate)
            appendU32(&output, record.crc)
            appendU32(&output, record.compressedSize)
            appendU32(&output, record.uncompressedSize)
            appendU16(&output, UInt16(record.nameBytes.count))
            appendU16(&output, 0)                // extra
            appendU16(&output, 0)                // comment
            appendU16(&output, 0)                // disk start
            appendU16(&output, 0)                // internal attrs
            appendU32(&output, 0)                // external attrs
            appendU32(&output, record.localHeaderOffset)
            output.append(contentsOf: record.nameBytes)
        }
        let centralSize = UInt32(output.count) - centralOffset

        // End of central directory
        appendU32(&output, 0x06054b50)
        appendU16(&output, 0)
        appendU16(&output, 0)
        appendU16(&output, UInt16(records.count))
        appendU16(&output, UInt16(records.count))
        appendU32(&output, centralSize)
        appendU32(&output, centralOffset)
        appendU16(&output, 0)
        return Data(output)
    }

    // MARK: - Reading

    /// Parse a ZIP archive into its entries.
    public static func unarchive(_ data: Data) throws -> [ZipEntry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else {
            throw ZipArchiveError.invalidArchive("文件过短")
        }
        // Locate End Of Central Directory record (scan backwards; comment may follow).
        let maxScan = min(bytes.count, 22 + 65535)
        var eocdOffset: Int?
        var i = bytes.count - 22
        let minOffset = bytes.count - maxScan
        while i >= minOffset {
            if readU32(bytes, i) == 0x06054b50 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset else {
            throw ZipArchiveError.invalidArchive("找不到 ZIP 目录结尾")
        }
        let entryCount = Int(readU16(bytes, eocd + 10))
        let centralSize = Int(readU32(bytes, eocd + 12))
        let centralOffset = Int(readU32(bytes, eocd + 16))
        guard centralOffset >= 0, centralSize >= 0, centralOffset + centralSize <= bytes.count else {
            throw ZipArchiveError.invalidArchive("ZIP 目录越界")
        }

        var entries: [ZipEntry] = []
        var cursor = centralOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= bytes.count, readU32(bytes, cursor) == 0x02014b50 else {
                throw ZipArchiveError.invalidArchive("ZIP 目录项损坏")
            }
            let method = readU16(bytes, cursor + 10)
            let compressedSize = Int(readU32(bytes, cursor + 20))
            let uncompressedSize = Int(readU32(bytes, cursor + 24))
            let nameLen = Int(readU16(bytes, cursor + 28))
            let extraLen = Int(readU16(bytes, cursor + 30))
            let commentLen = Int(readU16(bytes, cursor + 32))
            let localOffset = Int(readU32(bytes, cursor + 42))
            guard cursor + 46 + nameLen <= bytes.count else {
                throw ZipArchiveError.invalidArchive("ZIP 文件名越界")
            }
            let nameBytes = Array(bytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            cursor += 46 + nameLen + extraLen + commentLen

            guard localOffset + 30 <= bytes.count, readU32(bytes, localOffset) == 0x04034b50 else {
                throw ZipArchiveError.invalidArchive("ZIP 本地文件头损坏")
            }
            let localNameLen = Int(readU16(bytes, localOffset + 26))
            let localExtraLen = Int(readU16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            guard dataStart + compressedSize <= bytes.count else {
                throw ZipArchiveError.invalidArchive("ZIP 数据越界：\(name)")
            }
            let payload = Data(bytes[dataStart..<(dataStart + compressedSize)])
            let content: Data
            switch method {
            case 0:
                content = payload
            case 8:
                guard let inflated = inflateRaw(payload, expectedSize: uncompressedSize) else {
                    throw ZipArchiveError.uncompressionFailed
                }
                content = inflated
            default:
                throw ZipArchiveError.unsupportedCompression(method)
            }
            entries.append(ZipEntry(name: name, data: content))
        }
        return entries
    }

    // MARK: - zlib helpers

    private static let dosTime: UInt16 = 0
    private static let dosDate: UInt16 = (0 << 9) | (1 << 5) | 1 // 1980-01-01

    private static func appendU16(_ out: inout [UInt8], _ value: UInt16) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendU32(_ out: inout [UInt8], _ value: UInt32) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 24) & 0xFF))
    }

    private static func readU16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func crc32Value(_ bytes: [UInt8]) -> UInt32 {
        guard !bytes.isEmpty else { return 0 }
        let value = bytes.withUnsafeBufferPointer { buffer -> uLong in
            crc32(0, buffer.baseAddress, uInt(buffer.count))
        }
        return UInt32(truncatingIfNeeded: value)
    }

    /// Raw DEFLATE compression (ZIP method 8).
    private static func deflateRaw(_ input: Data) -> Data? {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunk = 32 * 1024
        let result: Data? = input.withUnsafeBytes { raw -> Data? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return Data() }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(input.count)
            var outBuffer = [UInt8](repeating: 0, count: chunk)
            while true {
                let status: Int32 = outBuffer.withUnsafeMutableBufferPointer { outPtr -> Int32 in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(chunk)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunk - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: outBuffer[0..<produced])
                }
                if status == Z_STREAM_END { return output }
                if status != Z_OK && status != Z_BUF_ERROR { return nil }
                if produced == 0 && stream.avail_in == 0 { return nil }
            }
        }
        return result
    }

    /// Raw DEFLATE decompression (ZIP method 8).
    private static func inflateRaw(_ input: Data, expectedSize: Int) -> Data? {
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        if expectedSize > 0 { output.reserveCapacity(expectedSize) }
        let chunk = 32 * 1024
        let result: Data? = input.withUnsafeBytes { raw -> Data? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return Data() }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(input.count)
            var outBuffer = [UInt8](repeating: 0, count: chunk)
            while true {
                let status: Int32 = outBuffer.withUnsafeMutableBufferPointer { outPtr -> Int32 in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(chunk)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunk - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: outBuffer[0..<produced])
                }
                if status == Z_STREAM_END { return output }
                if status != Z_OK && status != Z_BUF_ERROR { return nil }
                if produced == 0 && stream.avail_in == 0 { return nil }
            }
        }
        return result
    }
}
