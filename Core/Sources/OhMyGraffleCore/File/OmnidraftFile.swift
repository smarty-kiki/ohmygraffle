import Foundation

public enum OmnidraftError: Error, Equatable, LocalizedError {
    case invalidData(String)
    case malformedJSON(String)
    case unsupportedVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidData(let detail): return "不是有效的 ohmygraffle 文件：\(detail)"
        case .malformedJSON(let detail): return "文件内容损坏：\(detail)"
        case .unsupportedVersion(let v): return "不支持的文档版本：\(v)"
        }
    }
}

/// `.graffle` 文件格式（与 OmniGraffle 兼容）。
///
/// 文件是一个 ZIP 包，包含 OmniGraffle 标准的 `data.plist`（二进制 plist）、`preview.jpeg` 预览图、
/// 可选的内嵌图片 `image<N>.png`；此外附带一个 `ohmygraffle.json` 快照条目，用于让本应用的全部
/// 自定义模型（图层、自动走线、标签、泳道等）无损往返。OmniGraffle 会忽略这个额外条目；
/// 由 OmniGraffle 保存的文件没有该快照，则从 `data.plist` 尽力导入（不支持的属性/对象忽略）。
/// 同时兼容旧版本 ohmygraffle 写出的纯 JSON 容器。
public enum OmnidraftFile {
    public static let fileExtension = "graffle"
    public static let utiIdentifier = "com.omnigroup.omnigraffle.graffle"
    public static let formatIdentifier = "ohmygraffle.omnidraft"
    public static let currentVersion = 1

    private struct Snapshot: Codable {
        var format: String
        var version: Int
        var document: OmniDocument
    }

    /// Encode a document to `.graffle` bytes (OmniGraffle-compatible ZIP package).
    public static func encode(_ document: OmniDocument) throws -> Data {
        let snapshot = Snapshot(format: formatIdentifier, version: currentVersion, document: document)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let snapshotData = try encoder.encode(snapshot)

        var images: [String: Data] = [:]
        let plistData = try OmniGraffleArchive.encodePlist(document: document, images: &images)

        var entries: [ZipEntry] = [ZipEntry(name: OmniGraffleArchive.dataEntryName, data: plistData)]
        if let preview = OmniGraffleArchive.previewJPEG(document: document) {
            entries.append(ZipEntry(name: OmniGraffleArchive.previewEntryName, data: preview))
        }
        for name in images.keys.sorted() {
            if let data = images[name] {
                entries.append(ZipEntry(name: name, data: data))
            }
        }
        entries.append(ZipEntry(name: OmniGraffleArchive.snapshotEntryName, data: snapshotData))
        return ZipArchive.archive(entries: entries)
    }

    /// Decode `.graffle` bytes: our snapshot (lossless), or an OmniGraffle `data.plist` (best effort),
    /// or a legacy ohmygraffle JSON container.
    public static func decode(_ data: Data) throws -> OmniDocument {
        guard !data.isEmpty else {
            throw OmnidraftError.invalidData("空文件")
        }

        // Legacy ohmygraffle JSON container (plain JSON text).
        if looksLikeJSON(data) {
            return try decodeLegacyJSON(data)
        }

        // ZIP archive (.graffle).
        let entries: [ZipEntry]
        do {
            entries = try ZipArchive.unarchive(data)
        } catch let error as ZipArchiveError {
            throw OmnidraftError.malformedJSON("压缩包无效：\(error)")
        } catch {
            throw OmnidraftError.malformedJSON(String(describing: error))
        }

        var entryMap: [String: Data] = [:]
        for entry in entries {
            entryMap[entry.name] = entry.data
        }

        // 1) Lossless snapshot written by ohmygraffle.
        if let snapshotData = entryMap[OmniGraffleArchive.snapshotEntryName] {
            if let snapshot = try? JSONDecoder().decode(Snapshot.self, from: snapshotData),
               snapshot.format == formatIdentifier,
               snapshot.version >= 1,
               snapshot.version <= currentVersion {
                return snapshot.document
            }
        }

        // 2) OmniGraffle data.plist (best effort).
        guard let plistData = entryMap[OmniGraffleArchive.dataEntryName] else {
            throw OmnidraftError.invalidData("缺少 data.plist")
        }
        return try OmniGraffleArchive.decodePlist(plistData, entries: entryMap)
    }

    private static func looksLikeJSON(_ data: Data) -> Bool {
        for byte in data.prefix(16) {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0xEF || byte == 0xBB || byte == 0xBF {
                continue
            }
            return byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[")
        }
        return false
    }

    private static func decodeLegacyJSON(_ data: Data) throws -> OmniDocument {
        let snapshot: Snapshot
        do {
            snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        } catch {
            throw OmnidraftError.malformedJSON(String(describing: error))
        }
        guard snapshot.format == formatIdentifier else {
            throw OmnidraftError.invalidData("format=\(snapshot.format)")
        }
        guard snapshot.version >= 1 else {
            throw OmnidraftError.invalidData("version=\(snapshot.version)")
        }
        guard snapshot.version <= currentVersion else {
            throw OmnidraftError.unsupportedVersion(snapshot.version)
        }
        return snapshot.document
    }
}
