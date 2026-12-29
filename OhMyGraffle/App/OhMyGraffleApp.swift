import SwiftUI
import UniformTypeIdentifiers
import OhMyGraffleCore

extension UTType {
    /// `.graffle` 原生文档类型（与 Config/Info.plist 中的 UTExportedTypeDeclarations 对应；与 OmniGraffle 同后缀）。
    static let graffleDocument = UTType(exportedAs: "com.ohmygraffle.graffle")
}

/// `.graffle` 的 FileDocument 包装：DocumentGroup 负责新建 / 打开 / 自动保存 / 文档标题菜单（A1、A3、A4）。
struct OmnidraftDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        var types: [UTType] = [.graffleDocument]
        // 与 OmniGraffle 共用 .graffle 后缀：同时接受系统按后缀解析出的类型，保证打开面板能选到自己的文件。
        if let systemGraffle = UTType(filenameExtension: "graffle"), systemGraffle != .graffleDocument {
            types.append(systemGraffle)
        }
        return types
    }

    var document: OmniDocument

    init(document: OmniDocument = .newDocument()) {
        self.document = document
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw OmnidraftError.invalidData("无法读取文件内容")
        }
        self.document = try OmnidraftFile.decode(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = try OmnidraftFile.encode(document)
        return FileWrapper(regularFileWithContents: data)
    }
}

@main
struct OhMyGraffleApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: OmnidraftDocument()) { file in
            EditorRootView(document: file.$document)
        }
    }
}
