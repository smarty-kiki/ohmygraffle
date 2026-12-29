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

/// `.graffle` 原生文件格式（A1，与 OmniGraffle 同后缀；文件内容为本应用自己的 JSON 容器）。
/// 单文件 JSON：`{ "format": "ohmygraffle.omnidraft", "version": 1, "document": { ... } }`
public enum OmnidraftFile {
    public static let fileExtension = "graffle"
    public static let utiIdentifier = "com.omnigroup.omnigraffle.graffle"
    public static let formatIdentifier = "ohmygraffle.omnidraft"
    public static let currentVersion = 1

    private struct Container: Codable {
        var format: String
        var version: Int
        var document: OmniDocument
    }

    /// Encode a document to `.graffle` bytes (deterministic, human-readable JSON).
    public static func encode(_ document: OmniDocument) throws -> Data {
        let container = Container(format: formatIdentifier, version: currentVersion, document: document)
        let encoder = JSONEncoder()
        // Sorted keys + pretty printing => byte-for-byte deterministic output.
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(container)
    }

    /// Decode & validate `.graffle` bytes.
    public static func decode(_ data: Data) throws -> OmniDocument {
        guard !data.isEmpty else {
            throw OmnidraftError.invalidData("空文件")
        }

        let container: Container
        do {
            container = try JSONDecoder().decode(Container.self, from: data)
        } catch let error as DecodingError {
            throw OmnidraftError.malformedJSON(String(describing: error))
        } catch {
            throw OmnidraftError.malformedJSON(String(describing: error))
        }

        guard container.format == formatIdentifier else {
            throw OmnidraftError.invalidData("format=\(container.format)")
        }
        guard container.version >= 1 else {
            throw OmnidraftError.invalidData("version=\(container.version)")
        }
        guard container.version <= currentVersion else {
            throw OmnidraftError.unsupportedVersion(container.version)
        }
        return container.document
    }
}
