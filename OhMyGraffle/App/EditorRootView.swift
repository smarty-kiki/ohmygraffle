import SwiftUI
import AppKit
import UniformTypeIdentifiers
import OhMyGraffleCore

// MARK: - Root (connects FileDocument binding to EditorModel)

struct EditorRootView: View {
    @Binding var document: OmnidraftDocument
    @State private var model: EditorModel?

    var body: some View {
        Group {
            if let model {
                DocumentScreen(model: model)
            } else {
                Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            }
        }
        .onAppear {
            if model == nil {
                let editorModel = EditorModel(document: document.document)
                editorModel.onDocumentChange = { newValue in
                    if document.document != newValue {
                        document = OmnidraftDocument(document: newValue)
                    }
                }
                model = editorModel
            }
        }
    }
}

// MARK: - Document screen

struct DocumentScreen: View {
    @Bindable var model: EditorModel

    @State private var showInspector: Bool = true
    @State private var activeSheet: ActiveSheet?
    @State private var showImageImporter = false
    @State private var toastTask: Task<Void, Never>?

    enum ActiveSheet: String, Identifiable {
        case layers, search, shortcuts, export
        var id: String { rawValue }
    }

    static let iconNames = ["star.fill", "checkmark.circle.fill", "exclamationmark.triangle.fill", "flag.fill", "lightbulb.fill", "bell.fill", "heart.fill", "bolt.fill"]

    var body: some View {
        ZStack {
            CanvasContainer(
                model: model,
                shortcutRevision: model.shortcuts.revision,
                editingActive: model.textEditTarget != nil
            )

            if model.eyedropperActive {
                VStack {
                    eyedropperBanner
                    Spacer()
                }
                .padding(.top, 8)
            } else if !model.groupStack.isEmpty {
                VStack {
                    groupBanner
                    Spacer()
                }
                .padding(.top, 8)
            }

            // Minimap (B7)
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    MinimapView(model: model)
                        .padding(.trailing, 10)
                        .padding(.bottom, 78)
                }
            }

            // Floating tool bar
            VStack {
                Spacer()
                bottomToolbar
                    .padding(.bottom, 8)
            }

            if let status = model.statusMessage {
                VStack {
                    Spacer()
                    toast(status)
                        .padding(.bottom, 138)
                }
                .transition(.opacity)
            }

            if let target = model.textEditTarget {
                VStack {
                    TextEditOverlay(model: model, target: target)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
        }
        .overlay(alignment: .trailing) {
            if showInspector {
                InspectorPanel(model: model)
                    .frame(width: 312)
                    .frame(maxHeight: .infinity)
                    .background(.regularMaterial)
                    .overlay(alignment: .leading) { Divider() }
                    .transition(.move(edge: .trailing))
            }
        }
        .toolbar { toolbarContent }
        .sheet(item: $activeSheet) { sheet in
            sheetContent(sheet)
        }
        .fileImporter(isPresented: $showImageImporter, allowedContentTypes: [.image]) { result in
            handleImageImport(result)
        }
        .onChange(of: model.statusMessage) { _, newValue in
            scheduleStatusClear(newValue)
        }
    }

    // MARK: Toolbar (A4 filename title is provided by DocumentGroup)

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Menu {
                Section {
                    Button {
                        model.undo()
                    } label: {
                        Label("撤销  ⌘Z", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!model.canUndo)
                    Button {
                        model.undoStep()
                    } label: {
                        Label("逐步撤销  ⌘⌥Z", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(!model.canUndoStep)
                }
                Section {
                    Button {
                        model.redo()
                    } label: {
                        Label("重做  ⌘⇧Z", systemImage: "arrow.uturn.forward")
                    }
                    .disabled(!model.canRedo)
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .accessibilityLabel("撤销与重做")

            Menu {
                Button { model.zoomIn() } label: { Label("放大  ⌘+", systemImage: "plus.magnifyingglass") }
                Button { model.zoomOut() } label: { Label("缩小  ⌘-", systemImage: "minus.magnifyingglass") }
                Button { model.zoomActualSize() } label: { Label("实际大小（100%）  ⌘0", systemImage: "1.magnifyingglass") }
                Button { model.zoomToFit() } label: { Label("适应内容  ⌘1", systemImage: "arrow.up.left.and.arrow.down.right") }
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .accessibilityLabel("缩放")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Section("插入形状") {
                    ForEach(ShapeToolKind.allCases) { kind in
                        Button {
                            insertShapeAtCenter(kind.shapeKind)
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                }
                Section("插入图片 / 图标") {
                    Button {
                        showImageImporter = true
                    } label: {
                        Label("图片…", systemImage: "photo")
                    }
                    Menu {
                        ForEach(Self.iconNames, id: \.self) { name in
                            Button {
                                insertIcon(name)
                            } label: {
                                Label(iconDisplayName(name), systemImage: name)
                            }
                        }
                    } label: {
                        Label("图标", systemImage: "star")
                    }
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("插入")

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
            }
            .accessibilityLabel("属性面板")

            Menu {
                Section {
                    Button { activeSheet = .layers } label: { Label("图层", systemImage: "square.3.layers.3d") }
                    Button { activeSheet = .search } label: { Label("搜索", systemImage: "magnifyingglass") }
                    Button { activeSheet = .export } label: { Label("导出 PNG…", systemImage: "photo.on.rectangle.angled") }
                }
                Section("自动布局") {
                    Button { model.autoLayoutHierarchical(direction: .topToBottom) } label: { Label("层级自动布局（向下）", systemImage: "square.grid.3x3.topleft.filled") }
                    Button { model.autoLayoutHierarchical(direction: .leftToRight) } label: { Label("层级自动布局（向右）", systemImage: "square.grid.3x3.topleft.filled") }
                    Button { model.autoLayoutRadial() } label: { Label("思维导图 / 径向布局", systemImage: "circle.grid.cross") }
                    Button { model.autoRouteAll() } label: { Label("一键自动走线", systemImage: "arrow.triangle.turn.up.right.diamond") }
                    Button { model.autoArrangeSelection() } label: { Label("自动对齐与等距分布", systemImage: "align.horizontal.center") }
                    Button { model.autoConnectSelection() } label: { Label("自动连线（选中形状串成流程）", systemImage: "link") }
                }
                Section {
                    Button { activeSheet = .shortcuts } label: { Label("快捷键设置…", systemImage: "keyboard") }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多")
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .layers:
            LayerPanel(model: model)
        case .search:
            SearchView(model: model)
        case .shortcuts:
            ShortcutsSettingsView(model: model)
        case .export:
            ExportSheet(model: model)
        }
    }

    // MARK: Bottom tool bar (I1)

    private var bottomToolbar: some View {
        HStack(spacing: 2) {
            ForEach(ToolMode.allCases) { mode in
                Button {
                    model.tool = mode
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: mode.symbol).font(.system(size: 17))
                        Text(mode.title).font(.system(size: 10))
                    }
                    .frame(width: 46, height: 42)
                    .foregroundStyle(model.tool == mode ? Color.accentColor : Color.primary)
                    .background(model.tool == mode ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
            }

            if model.tool == .shape {
                Menu {
                    ForEach(ShapeToolKind.allCases) { kind in
                        Button {
                            model.shapeToolKind = kind
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: model.shapeToolKind.symbol)
                        Text(model.shapeToolKind.title).font(.system(size: 11))
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 42)
                }
            }

            Divider().frame(height: 28)

            Menu {
                Section("对齐") {
                    Button { model.alignSelection(.left) } label: { Label("左对齐", systemImage: "align.horizontal.left") }
                    Button { model.alignSelection(.centerX) } label: { Label("水平居中", systemImage: "align.horizontal.center") }
                    Button { model.alignSelection(.right) } label: { Label("右对齐", systemImage: "align.horizontal.right") }
                    Button { model.alignSelection(.top) } label: { Label("顶对齐", systemImage: "align.vertical.top") }
                    Button { model.alignSelection(.centerY) } label: { Label("垂直居中", systemImage: "align.vertical.center") }
                    Button { model.alignSelection(.bottom) } label: { Label("底对齐", systemImage: "align.vertical.bottom") }
                }
                Section("分布") {
                    Button { model.distributeSelection(.horizontal) } label: { Label("水平等距分布", systemImage: "distribute.horizontal.center") }
                    Button { model.distributeSelection(.vertical) } label: { Label("垂直等距分布", systemImage: "distribute.vertical.center") }
                }
            } label: {
                Image(systemName: "align.horizontal.left")
                    .frame(width: 38, height: 42)
            }
            .accessibilityLabel("对齐与分布")

            Menu {
                Section("层级") {
                    Button { model.reorderSelection(.bringToFront) } label: { Label("置顶", systemImage: "square.3.layers.3d.top.filled") }
                    Button { model.reorderSelection(.bringForward) } label: { Label("上移一层", systemImage: "arrow.up.square") }
                    Button { model.reorderSelection(.sendBackward) } label: { Label("下移一层", systemImage: "arrow.down.square") }
                    Button { model.reorderSelection(.sendToBack) } label: { Label("置底", systemImage: "square.3.layers.3d.bottom.filled") }
                }
                Section("组合") {
                    Button { model.groupSelection() } label: { Label("创建分组", systemImage: "square.on.square.dashed") }
                    if model.canUngroup {
                        Button { model.ungroupSelection() } label: { Label("解散分组", systemImage: "square.on.square") }
                    }
                }
            } label: {
                Image(systemName: "square.3.layers.3d")
                    .frame(width: 38, height: 42)
            }
            .accessibilityLabel("层级与组合")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }

    // MARK: Banners / toast

    private var groupBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.on.square.dashed")
            Text("正在分组内编辑")
            Button("退出分组") {
                model.exitGroup()
            }
            .font(.footnote.bold())
        }
        .font(.footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.accentColor.opacity(0.4), lineWidth: 1))
    }

    private var eyedropperBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "eyedropper")
            Text("吸管：点选一个形状取样式")
            Button("取消") {
                model.eyedropperActive = false
            }
            .font(.footnote.bold())
        }
        .font(.footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.accentColor.opacity(0.4), lineWidth: 1))
    }

    private func toast(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }

    private func scheduleStatusClear(_ value: String?) {
        toastTask?.cancel()
        guard let value else { return }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if model.statusMessage == value {
                model.statusMessage = nil
            }
        }
    }

    // MARK: Insert helpers

    private func insertShapeAtCenter(_ kind: ShapeKind) {
        let center = CGPoint(x: model.visibleCanvasRect.midX, y: model.visibleCanvasRect.midY)
        let size: CGSize
        switch kind {
        case .swimlane: size = CGSize(width: 300, height: 200)
        case .textBlock: size = CGSize(width: 140, height: 36)
        default: size = CGSize(width: 160, height: 72)
        }
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        if let id = model.addShape(kind: kind, frame: rect), case .textBlock = kind {
            model.beginTextEditing(shapeID: id)
        }
    }

    private func insertIcon(_ name: String) {
        let config = NSImage.SymbolConfiguration(pointSize: 88, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let canvasSize = CGSize(width: 128, height: 128)
        let image = NSImage(size: canvasSize)
        image.lockFocus()
        let drawRect = CGRect(
            x: (canvasSize.width - symbol.size.width) / 2,
            y: (canvasSize.height - symbol.size.height) / 2,
            width: symbol.size.width,
            height: symbol.size.height
        )
        symbol.draw(in: drawRect)
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.setBlendMode(.sourceAtop)
            ctx.setFillColor(NSColor.systemBlue.cgColor)
            ctx.fill(CGRect(origin: .zero, size: canvasSize))
            ctx.setBlendMode(.normal)
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else { return }
        let center = CGPoint(x: model.visibleCanvasRect.midX, y: model.visibleCanvasRect.midY)
        model.addImage(data: data, frame: CGRect(x: center.x - 64, y: center.y - 64, width: 128, height: 128))
    }

    private func iconDisplayName(_ name: String) -> String {
        switch name {
        case "star.fill": return "星标"
        case "checkmark.circle.fill": return "完成"
        case "exclamationmark.triangle.fill": return "警告"
        case "flag.fill": return "旗帜"
        case "lightbulb.fill": return "想法"
        case "bell.fill": return "提醒"
        case "heart.fill": return "收藏"
        case "bolt.fill": return "闪电"
        default: return name
        }
    }

    private func handleImageImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let image = NSImage(data: data) else { return }
        let maxSide: CGFloat = 240
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: max(40, image.size.width * scale), height: max(40, image.size.height * scale))
        let center = CGPoint(x: model.visibleCanvasRect.midX, y: model.visibleCanvasRect.midY)
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        model.addImage(data: data, frame: rect)
    }
}

// MARK: - Text editing overlay (D8 / E7)

struct TextEditOverlay: View {
    @Bindable var model: EditorModel
    let target: TextEditTarget
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.subheadline).bold()
                Spacer()
                Button("取消") {
                    model.cancelTextEditing()
                }
                Button("完成") {
                    model.commitTextEditing()
                }
                .bold()
            }
            TextEditor(text: $model.textEditBuffer)
                .font(.body)
                .frame(minHeight: 72, maxHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3), lineWidth: 1))
                .focused($focused)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focused = true
            }
        }
    }

    private var title: String {
        switch target {
        case .shape: return "编辑文字"
        case .connectorLabel: return "编辑连接线文字标签"
        }
    }
}
