import SwiftUI
import UniformTypeIdentifiers
import OhMyGraffleCore

extension UTType {
    /// `.graffle` 文档类型：直接使用系统对 .graffle 后缀解析出的类型（OmniGraffle document），
    /// 保存面板中只显示一个文件格式；若系统未注册 .graffle 则按后缀动态构造。
    static let graffleDocument: UTType = UTType(filenameExtension: "graffle")
        ?? UTType(tag: "graffle", tagClass: .filenameExtension, conformingTo: .data)
        ?? .data
}

/// `.graffle` 的 FileDocument 包装：DocumentGroup 负责新建 / 打开 / 自动保存 / 文档标题菜单（A1、A3、A4）。
struct OmnidraftDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.graffleDocument] }
    static var writableContentTypes: [UTType] { [.graffleDocument] }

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
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        DocumentGroup(newDocument: OmnidraftDocument()) { file in
            EditorRootView(document: file.$document)
        }
        .commands {
            OhMyGraffleCommands()
        }
    }
}
