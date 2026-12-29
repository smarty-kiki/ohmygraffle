import SwiftUI
import UniformTypeIdentifiers
import OhMyGraffleCore

// MARK: - A2 导出 PNG

struct PNGFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ExportSheet: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    /// 0 = 整图（按内容裁切），1 = 仅选中对象
    @State private var areaSelection = 0
    @State private var whiteBackground = false
    @State private var exporting = false
    @State private var exportDocument: PNGFileDocument?
    @State private var errorMessage: String?

    private var hasSelection: Bool { !model.selection.isEmpty }

    private var exportArea: PNGExportOptions.Area {
        if areaSelection == 1 && hasSelection {
            return .selection(model.selection)
        }
        return .allContent
    }

    private var background: PNGExportOptions.Background {
        whiteBackground ? .white : .transparent
    }

    private var previewImage: UIImage? {
        guard let cg = model.exportPreviewCGImage(area: exportArea, background: background) else { return nil }
        return UIImage(cgImage: cg)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("导出范围", selection: $areaSelection) {
                        Text("整图（按内容裁切）").tag(0)
                        Text("仅选中对象").tag(1)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if !hasSelection {
                        Text("当前未选中任何对象，将按整图导出。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("范围")
                }

                Section {
                    Picker("背景", selection: $whiteBackground) {
                        Text("透明").tag(false)
                        Text("白色").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } header: {
                    Text("背景（默认透明）")
                }

                Section {
                    LabeledContent("导出倍率", value: "2x（固定，不可选）")
                        .font(.footnote)
                }

                Section("预览") {
                    ZStack {
                        CheckerboardBackground()
                        if let previewImage {
                            Image(uiImage: previewImage)
                                .resizable()
                                .scaledToFit()
                                .padding(4)
                        } else {
                            Text("没有可导出的内容")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                }

                Section {
                    Button {
                        performExport()
                    } label: {
                        Label("导出 PNG…", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(previewImage == nil)
                }
            }
            .navigationTitle("导出 PNG")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .png, defaultFilename: "ohmygraffle") { result in
                switch result {
                case .success:
                    dismiss()
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .alert(
                "导出失败",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.large])
    }

    private func performExport() {
        guard let data = model.exportPNGData(area: exportArea, background: background) else {
            errorMessage = "没有可导出的内容"
            return
        }
        exportDocument = PNGFileDocument(data: data)
        exporting = true
    }
}

struct CheckerboardBackground: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 8
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = 0
                let row = Int(y / cell)
                while x < size.width {
                    let col = Int(x / cell)
                    let light = (row + col) % 2 == 0
                    context.fill(
                        Path(CGRect(x: x, y: y, width: cell, height: cell)),
                        with: .color(light ? Color(white: 0.96) : Color(white: 0.86))
                    )
                    x += cell
                }
                y += cell
            }
        }
        .background(Color.white)
    }
}
