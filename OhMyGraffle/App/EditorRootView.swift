import SwiftUI
import AppKit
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
    @State private var toastTask: Task<Void, Never>?

    enum ActiveSheet: String, Identifiable {
        case layers, search, shortcuts, export
        var id: String { rawValue }
    }

    var body: some View {
        // SwiftUI 的根内容已经位于工具栏下方安全区；画布视图自身 clipsToBounds，不会画到工具栏后面。
        mainContent
            .toolbar { toolbarContent }
        .toolbarBackground(.visible, for: .windowToolbar)
        .toolbarBackground(Color(nsColor: .windowBackgroundColor), for: .windowToolbar)
        .sheet(item: $activeSheet) { sheet in
            sheetContent(sheet)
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
        case .connectorLabel(_, let position): return "编辑连接线文字标签（\(position.title)）"
        }
    }
}


// MARK: - Tool mode bar (顶部工具栏居中，保留原图标 + 文字)

extension ToolMode {
    /// 五个模式对应的快捷键命令。
    var shortcutCommand: ShortcutCommand {
        switch self {
        case .select: return .toolSelect
        case .shape: return .toolShape
        case .connector: return .toolConnector
        case .text: return .toolText
        case .hand: return .toolHand
        }
    }
}

/// 五个模式（选择 / 形状 / 连接线 / 文字 / 抓手）只能用快捷键「按住 → 进入 → 松开回到选择」切换。
/// 鼠标点击按钮不会切换模式，而是弹出提示说明如何按住快捷键使用。
struct ToolModeBar: View {
    @Bindable var model: EditorModel
    @State private var showModeHint = false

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
        .popover(isPresented: $showModeHint, arrowEdge: .bottom) {
            modeHintPopover
        }
    }

    private func modeButton(_ mode: ToolMode) -> some View {
        Button {
            showModeHint.toggle()
        } label: {
            modeLabel(title: mode.title, symbol: mode.symbol, active: model.tool == mode)
        }
        .buttonStyle(.plain)
        .help("按住 \(shortcutDisplay(for: mode)) 使用「\(mode.title)」模式，松开回到选择模式")
        .accessibilityLabel(mode.title)
    }

    /// 形状模式按钮：与其它模式一样，点击不切换模式，只提示按住快捷键；
    /// 按住快捷键进入形状模式后显示当前形状种类、蓝色高亮与上下箭头（↑ ↓ 切换种类）。
    private var shapeModeButton: some View {
        Button {
            showModeHint.toggle()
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
              ? "形状模式：当前「\(model.shapeToolKind.title)」，按 ↑ ↓ 切换形状种类；松开快捷键回到选择模式"
              : "按住 \(shortcutDisplay(for: .shape)) 使用形状模式（松开回到选择模式），形状模式下按 ↑ ↓ 切换种类")
        .accessibilityLabel("形状")
    }

    private var modeHintPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "keyboard")
                Text("按住快捷键使用模式")
                    .font(.headline)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ToolMode.allCases) { mode in
                    HStack(spacing: 8) {
                        Image(systemName: mode.symbol)
                            .frame(width: 18)
                        Text(mode.title)
                        if mode == .shape {
                            Text("按住后按 ↑ ↓ 切换形状")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 16)
                        Text(shortcutDisplay(for: mode))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(mode == model.tool ? Color.accentColor : Color.primary)
                }
            }
            Divider()
            Text("按住快捷键进入对应模式，松开后回到选择模式。鼠标点击按钮不会切换模式。\n快捷键可在「⋯ › 快捷键设置…」中自定义。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 300)
    }

    private func shortcutDisplay(for mode: ToolMode) -> String {
        let key = model.shortcuts.key(for: mode.shortcutCommand)
        return key.display.isEmpty ? "—" : key.display
    }

    private func modeLabel(title: String, symbol: String, active: Bool, showsChevron: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 13))
            Text(title)
                .font(.system(size: 12))
            if showsChevron {
                // 形状模式下的上下箭头：提示可用 ↑ ↓ 切换形状种类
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
