import SwiftUI
import UniformTypeIdentifiers
import OhMyGraffleCore

extension UTType {
    /// 应用在 Info.plist 中导出的 `.graffle` 类型：不依赖本机是否安装 OmniGraffle。
    static let graffleDocument: UTType = {
        if let own = UTType("com.ohmygraffle.graffle") { return own }
        return UTType(tag: "graffle", tagClass: .filenameExtension, conformingTo: .data)
            ?? UTType(filenameExtension: "graffle")
            ?? .data
    }()

    /// OmniGraffle 的 `.graffle` 类型（仅当系统已注册时可用），用于打开真实 OmniGraffle 文件。
    static let omniGraffleDocument: UTType? = {
        guard let type = UTType("com.omnigroup.omnigraffle.graffle"), type != .graffleDocument else { return nil }
        return type
    }()
}

/// `.graffle` 的 FileDocument 包装：DocumentGroup 负责新建 / 打开 / 自动保存 / 文档标题菜单（A1、A3、A4）。
struct OmnidraftDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        var types: [UTType] = [.graffleDocument]
        if let omni = UTType.omniGraffleDocument { types.append(omni) }
        return types
    }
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
