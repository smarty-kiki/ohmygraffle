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
        // SwiftUI 的根内容已经位于工具栏下方安全区；画布视图自身 clipsToBounds，不会画到工具栏后面。
        mainContent
            .toolbar { toolbarContent }
        .toolbarBackground(.visible, for: .windowToolbar)
        .toolbarBackground(Color(nsColor: .windowBackgroundColor), for: .windowToolbar)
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

    private var mainContent: some View {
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
                        .padding(.bottom, 12)
                }
            }

            if let status = model.statusMessage {
                VStack {
                    Spacer()
                    toast(status)
                        .padding(.bottom, 28)
                }
                .transition(.opacity)
            }

            if let target = model.textEditTarget {
                VStack {
                    TextEditOverlay(model: model, target: target)
                        .frame(maxWidth: 440)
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
    }

    // MARK: Toolbar (A4 filename title is provided by DocumentGroup)

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // 五个工具模式（选择 / 形状 / 连接线 / 文字 / 抓手）：放在顶部工具栏居中位置。
        // 去掉系统给工具栏项套的外层大胶囊，只显示五个圆角按钮本身。
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .principal) {
                ToolModeBar(model: model)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) {
                ToolModeBar(model: model)
            }
        }

        ToolbarItemGroup(placement: .navigation) {
            Menu {
                Section {
                    Button {
                        model.undo()
                    } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                    }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canUndo)
                    Button {
                        model.undoStep()
                    } label: {
                        Label("逐步撤销", systemImage: "arrow.uturn.backward.circle")
                    }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(!model.canUndoStep)
                }
                Section {
                    Button {
                        model.redo()
                    } label: {
                        Label("重做", systemImage: "arrow.uturn.forward")
                    }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo)
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .accessibilityLabel("撤销与重做")

            Menu {
                Button { model.zoomIn() } label: { Label("放大", systemImage: "plus.magnifyingglass") }
                    .keyboardShortcut("+", modifiers: .command)
                Button { model.zoomOut() } label: { Label("缩小", systemImage: "minus.magnifyingglass") }
                    .keyboardShortcut("-", modifiers: .command)
                Button { model.zoomActualSize() } label: { Label("实际大小（100%）", systemImage: "1.magnifyingglass") }
                    .keyboardShortcut("0", modifiers: .command)
                Button { model.zoomToFit() } label: { Label("适应内容", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .keyboardShortcut("1", modifiers: .command)
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .accessibilityLabel("缩放")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                showImageImporter = true
            } label: {
                Image(systemName: "plus")
            }
            .help("插入图片")
            .accessibilityLabel("插入图片")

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
                Section("对齐与分布") {
                    Button { model.alignSelection(.left) } label: { Label("左对齐", systemImage: "align.horizontal.left") }
                    Button { model.alignSelection(.centerX) } label: { Label("水平居中", systemImage: "align.horizontal.center") }
                    Button { model.alignSelection(.right) } label: { Label("右对齐", systemImage: "align.horizontal.right") }
                    Button { model.alignSelection(.top) } label: { Label("顶对齐", systemImage: "align.vertical.top") }
                    Button { model.alignSelection(.centerY) } label: { Label("垂直居中", systemImage: "align.vertical.center") }
                    Button { model.alignSelection(.bottom) } label: { Label("底对齐", systemImage: "align.vertical.bottom") }
                    Button { model.distributeSelection(.horizontal) } label: { Label("水平等距分布", systemImage: "distribute.horizontal.center") }
                    Button { model.distributeSelection(.vertical) } label: { Label("垂直等距分布", systemImage: "distribute.vertical.center") }
                }
                Section("层级与组合") {
                    Button { model.reorderSelection(.bringToFront) } label: { Label("置顶", systemImage: "square.3.layers.3d.top.filled") }
                    Button { model.reorderSelection(.bringForward) } label: { Label("上移一层", systemImage: "arrow.up.square") }
                    Button { model.reorderSelection(.sendBackward) } label: { Label("下移一层", systemImage: "arrow.down.square") }
                    Button { model.reorderSelection(.sendToBack) } label: { Label("置底", systemImage: "square.3.layers.3d.bottom.filled") }
                    Button { model.groupSelection() } label: { Label("创建分组", systemImage: "square.on.square.dashed") }
                    if model.canUngroup {
                        Button { model.ungroupSelection() } label: { Label("解散分组", systemImage: "square.on.square") }
                    }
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


// MARK: - Tool mode bar (顶部工具栏居中，保留原图标 + 文字)

struct ToolModeBar: View {
    @Bindable var model: EditorModel
    @State private var showShapeMenu = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ToolMode.allCases) { mode in
                if mode == .shape {
                    shapeModeButton
                } else {
                    modeButton(mode)
                }
            }
        }
        .fixedSize()
    }

    private func modeButton(_ mode: ToolMode) -> some View {
        Button {
            model.tool = mode
        } label: {
            modeLabel(title: mode.title, symbol: mode.symbol, active: model.tool == mode)
        }
        .buttonStyle(.plain)
        .help(mode.title)
        .accessibilityLabel(mode.title)
    }

    /// 形状模式按钮与形状种类选择合二为一：
    /// 未处于形状模式时点击进入形状模式；已处于形状模式时再次点击弹出形状种类列表。
    /// 选中态使用与其它模式按钮完全一致的蓝色高亮（Button + plain 样式，避免 Menu 样式吞掉高亮）。
    private var shapeModeButton: some View {
        Button {
            if model.tool == .shape {
                showShapeMenu.toggle()
            } else {
                model.tool = .shape
            }
        } label: {
            modeLabel(
                title: "形状",
                symbol: model.tool == .shape ? model.shapeToolKind.symbol : "square.on.square",
                active: model.tool == .shape,
                showsChevron: model.tool == .shape
            )
        }
        .buttonStyle(.plain)
        .help(model.tool == .shape
              ? "形状模式：当前「\(model.shapeToolKind.title)」；再次点击选择形状种类（也可按 ↑ ↓ 切换）"
              : "形状模式")
        .accessibilityLabel("形状")
        .popover(isPresented: $showShapeMenu, arrowEdge: .bottom) {
            shapeKindMenu
        }
    }

    private var shapeKindMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(ShapeToolKind.allCases) { kind in
                Button {
                    model.shapeToolKind = kind
                    model.tool = .shape
                    showShapeMenu = false
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kind.symbol)
                            .frame(width: 18)
                        Text(kind.title)
                        Spacer(minLength: 16)
                        if kind == model.shapeToolKind {
                            Image(systemName: "checkmark")
                                .font(.caption.bold())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(width: 170, alignment: .leading)
                    .contentShape(Rectangle())
                    .background(
                        kind == model.shapeToolKind ? Color.accentColor.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
    }

    private func modeLabel(title: String, symbol: String, active: Bool, showsChevron: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 13))
            Text(title)
                .font(.system(size: 12))
            if showsChevron {
                // 形状模式下的上下箭头：提示可用 ↑ ↓ 切换形状种类（点击也可弹出种类菜单）
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .opacity(0.75)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .foregroundStyle(active ? Color.accentColor : Color.primary)
        .background(
            active ? Color.accentColor.opacity(0.16) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
    }
}
