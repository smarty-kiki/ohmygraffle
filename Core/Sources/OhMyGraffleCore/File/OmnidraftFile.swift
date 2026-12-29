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

/// `.omnidraft` 原生文件格式（A1）。
/// 单文件 JSON：`{ "format": "ohmygraffle.omnidraft", "version": 1, "document": { ... } }`
public enum OmnidraftFile {
    public static let fileExtension = "omnidraft"
    public static let utiIdentifier = "com.ohmygraffle.omnidraft"
    public static let formatIdentifier = "ohmygraffle.omnidraft"
    public static let currentVersion = 1

    private struct Container: Codable {
        var format: String
        var version: Int
        var document: OmniDocument
    }

    /// Encode a document to `.omnidraft` bytes (deterministic, human-readable JSON).
    public static func encode(_ document: OmniDocument) throws -> Data {
        fatalError("TODO: OmnidraftFile.encode")
    }

    /// Decode & validate `.omnidraft` bytes.
    public static func decode(_ data: Data) throws -> OmniDocument {
        fatalError("TODO: OmnidraftFile.decode")
    }
}
