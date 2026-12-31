import SwiftUI
import AppKit
import OhMyGraffleCore

// MARK: - Root (connects FileDocument binding to EditorModel)

struct EditorRootView: View {
    @Binding var document: OmnidraftDocument
    @Environment(\.documentConfiguration) private var documentConfiguration
    @State private var model: EditorModel?
    @State private var lockController: DocumentLockController?

    var body: some View {
        Group {
            if let model, let lockController {
                DocumentScreen(model: model, lockController: lockController)
            } else {
                Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            }
        }
        .onAppear {
            if model == nil {
                let editorModel = EditorModel(document: document.document)
                editorModel.onDocumentChange = { newValue in
                    guard editorModel.isEditable else { return }
                    if document.document != newValue {
                        document = OmnidraftDocument(document: newValue)
                    }
                }
                let controller = DocumentLockController(model: editorModel)
                let binding = $document
                controller.onBecomeEditable = {
                    let current = OmnidraftDocument(document: editorModel.document)
                    if binding.wrappedValue.document != current.document {
                        binding.wrappedValue = current
                    }
                }
                model = editorModel
                lockController = controller
                controller.activate(fileURL: documentConfiguration?.fileURL)
            }
        }
        .onChange(of: documentConfiguration?.fileURL) { _, newURL in
            lockController?.updateFileURL(newURL)
        }
        .onDisappear {
            lockController?.shutdown()
        }
    }
}

// MARK: - Document screen

struct DocumentScreen: View {
    @Bindable var model: EditorModel
    var lockController: DocumentLockController?

    @State private var showInspector: Bool = true
    @State private var activeSheet: ActiveSheet?
    @State private var toastTask: Task<Void, Never>?

    enum ActiveSheet: String, Identifiable {
        case shortcuts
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
        .onChange(of: model.toggleInspectorRequestToken) { _, _ in
            withAnimation(.easeInOut(duration: 0.18)) {
                showInspector.toggle()
            }
        }
        .focusedSceneValue(\.documentActions, DocumentActions(
            showShortcuts: { activeSheet = .shortcuts },
            model: model,
            shortcutRevision: model.shortcuts.revision,
            documentRevision: model.documentRevision,
            agentSkillPromptCopied: {
                model.statusMessage = "已复制 Agent SKILL 安装提示词，粘贴给本机 Agent 即可"
            }
        ))
    }

    private var mainContent: some View {
        ZStack {
            CanvasContainer(
                model: model,
                shortcutRevision: model.shortcuts.revision,
                editingActive: model.textEditTarget != nil
            )

            if model.isReadOnly {
                VStack {
                    readOnlyBanner
                    Spacer()
                }
                .padding(.top, 8)
            } else if model.eyedropperActive {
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
                    // 明确的竖直分隔线（Divider 在 overlay 中会被渲染成一条横穿面板的横线）。
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 1)
                    }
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
                    .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .undo)?.keyboardShortcut))
                    .disabled(!model.canUndo || model.isReadOnly)
                    Button {
                        model.undoStep()
                    } label: {
                        Label("逐步撤销", systemImage: "arrow.uturn.backward.circle")
                    }
                    .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .undoStep)?.keyboardShortcut))
                    .disabled(!model.canUndoStep || model.isReadOnly)
                }
                Section {
                    Button {
                        model.redo()
                    } label: {
                        Label("重做", systemImage: "arrow.uturn.forward")
                    }
                    .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .redo)?.keyboardShortcut))
                    .disabled(!model.canRedo || model.isReadOnly)
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .accessibilityLabel("撤销与重做")

            Menu {
                Button { model.zoomIn() } label: { Label("放大", systemImage: "plus.magnifyingglass") }
                    .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .zoomIn)?.keyboardShortcut))
                Button { model.zoomOut() } label: { Label("缩小", systemImage: "minus.magnifyingglass") }
                    .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .zoomOut)?.keyboardShortcut))
                Button { model.zoomActualSize() } label: { Label("实际大小（100%）", systemImage: "1.magnifyingglass") }
                    .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .zoomActualSize)?.keyboardShortcut))
                Button { model.zoomToFit() } label: { Label("适应内容", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .zoomToFit)?.keyboardShortcut))
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .accessibilityLabel("缩放")
        }

        // 搜索与右侧浮层拆分到两个独立的 ToolbarItem：搜索在左（右起第二个），浮层固定在最右侧。
        ToolbarItem(placement: .primaryAction) {
            InlineSearchBar(model: model)
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
            }
            .help("浮层")
            .accessibilityLabel("属性面板")
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .shortcuts:
            ShortcutsSettingsView(model: model)
        }
    }

    // MARK: Banners / toast

    private var readOnlyBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
            VStack(alignment: .leading, spacing: 1) {
                Text(readOnlyBannerText)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                Text(readOnlyBannerDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let controller = lockController, controller.canRequestEditable {
                Button("切换为编辑") {
                    controller.requestEditableMode()
                }
                .font(.footnote.bold())
            }
        }
        .font(.footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.orange.opacity(0.45), lineWidth: 1))
    }

    private var readOnlyBannerText: String {
        if let holder = lockController?.lockHolder {
            if holder.holderType == .cli {
                let command = compactCommand(holder.command)
                return command.isEmpty ? "只读同步中 · CLI 正在编辑" : "只读同步中 · CLI 正在编辑（\(command)）"
            }
            return "只读同步中 · 文件已在另一个窗口打开"
        }
        if lockController?.canRequestEditable == true {
            return "只读 · CLI 已结束编辑"
        }
        return "只读同步中 · 等待编辑权释放"
    }

    private var readOnlyBannerDetail: String {
        if let error = lockController?.syncError {
            return error
        }
        if lockController?.canRequestEditable == true {
            return "文件已同步，可切换回编辑模式"
        }
        return "文件变化会自动刷新画面，当前窗口不可编辑"
    }

    private func compactCommand(_ command: String) -> String {
        let parts = command.split(separator: " ").map(String.init)
        let joined = parts.prefix(3).joined(separator: " ")
        return joined.count > 30 ? String(joined.prefix(30)) + "…" : joined
    }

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
            Text("吸管：先选中要套用样式的形状，再点选来源形状")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.subheadline).bold()
                Spacer()
                Button("取消") {
                    model.cancelTextEditing()
                }
                .keyboardShortcut(.cancelAction)
                Button("完成") {
                    model.commitTextEditing()
                }
                .bold()
            }
            TextEditArea(text: $model.textEditBuffer, selectAllOnFocus: model.textEditSelectAllOnFocus, onConfirm: {
                model.commitTextEditing()
            }, onCancel: {
                model.cancelTextEditing()
            })
            .id(editIdentity)
            .frame(height: 84)
            .padding(6)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3), lineWidth: 1))
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .onExitCommand {
            // ESC 等同于点击「取消」。
            model.cancelTextEditing()
        }
    }

    private var title: String {
        switch target {
        case .shape: return "编辑文字"
        case .connectorLabel(_, let position): return "编辑连接线文字标签（\(position.title)）"
        }
    }

    private var editIdentity: String {
        switch target {
        case .shape(let id): return "shape-\(id.uuidString)"
        case .connectorLabel(let id, let position): return "label-\(id.uuidString)-\(position.rawValue)"
        }
    }
}


// MARK: - Tool mode bar (顶部工具栏居中，保留原图标 + 文字)

extension ToolMode {
    /// 五个模式对应的快捷键命令。
    var shortcutCommand: ShortcutCommand {
        switch self {
        case .select: return .toolSelect
        case .shape: return .duplicate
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
            Text("按住快捷键进入对应模式，松开后回到选择模式。鼠标点击按钮不会切换模式。\n快捷键可在应用菜单「OhMyGraffle › 快捷键设置…」中自定义。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 300)
    }

    private func shortcutDisplay(for mode: ToolMode) -> String {
        guard let key = model.shortcuts.key(for: mode.shortcutCommand), !key.display.isEmpty else { return "—" }
        return key.display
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


// MARK: - Menu commands wired to the focused document window

/// 当前聚焦文档窗口可执行的菜单操作（供顶部菜单栏命令调用）。
struct DocumentActions {
    var showShortcuts: () -> Void
    var model: EditorModel?
    var shortcutRevision: Int = 0
    var documentRevision: Int = 0
    var agentSkillPromptCopied: (() -> Void)? = nil
}

struct DocumentActionsKey: FocusedValueKey {
    typealias Value = DocumentActions
}

extension FocusedValues {
    var documentActions: DocumentActions? {
        get { self[DocumentActionsKey.self] }
        set { self[DocumentActionsKey.self] = newValue }
    }
}

/// 应用菜单（显示应用名称的那一块）里的「快捷键设置…」，
/// 以及随快捷键设置动态更新的系统 Edit 菜单（撤销 / 重做、剪切 / 复制 / 粘贴 / 删除 / 全选），
/// 避免系统默认菜单快捷键绕过自定义设置。
struct OhMyGraffleCommands: Commands {
    @FocusedValue(\.documentActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("快捷键设置…") {
                actions?.showShortcuts()
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(actions == nil)
        }

        CommandGroup(after: .appSettings) {
            Button("复制 Agent SKILL 安装提示词") {
                AgentSkillPrompt.copyToPasteboard()
                actions?.agentSkillPromptCopied?()
            }
        }

        CommandGroup(replacing: .undoRedo) {
            if let model = actions?.model {
                let shortcuts = model.shortcuts
                Button("撤销") {
                    sendResponderAction(#selector(CanvasNSView.undo(_:)))
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .undo)?.keyboardShortcut))

                Button("逐步撤销") {
                    model.undoStep()
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .undoStep)?.keyboardShortcut))
                .disabled(!model.canUndoStep)

                Button("重做") {
                    sendResponderAction(#selector(CanvasNSView.redo(_:)))
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .redo)?.keyboardShortcut))
            } else {
                // 无聚焦文档时的系统默认回退项（保持 Edit 菜单完整）。
                Button("撤销") { sendResponderAction(#selector(CanvasNSView.undo(_:))) }
                    .keyboardShortcut("z", modifiers: .command)
                Button("重做") { sendResponderAction(#selector(CanvasNSView.redo(_:))) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
        }

        CommandGroup(replacing: .pasteboard) {
            if let model = actions?.model {
                let shortcuts = model.shortcuts
                Button("剪切") {
                    sendResponderAction(#selector(CanvasNSView.cut(_:)))
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .cut)?.keyboardShortcut))

                Button("复制") {
                    sendResponderAction(#selector(CanvasNSView.copy(_:)))
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .copy)?.keyboardShortcut))

                Button("粘贴") {
                    sendResponderAction(#selector(CanvasNSView.paste(_:)))
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .paste)?.keyboardShortcut))

                Button("删除") {
                    sendResponderAction(#selector(CanvasNSView.delete(_:)))
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .delete)?.keyboardShortcut))

                Button("全选") {
                    sendResponderAction(#selector(CanvasNSView.selectAll(_:)))
                }
                .modifier(OptionalKeyboardShortcut(shortcut: shortcuts.key(for: .selectAll)?.keyboardShortcut))
            } else {
                Button("剪切") { sendResponderAction(#selector(CanvasNSView.cut(_:))) }
                    .keyboardShortcut("x", modifiers: .command)
                Button("复制") { sendResponderAction(#selector(CanvasNSView.copy(_:))) }
                    .keyboardShortcut("c", modifiers: .command)
                Button("粘贴") { sendResponderAction(#selector(CanvasNSView.paste(_:))) }
                    .keyboardShortcut("v", modifiers: .command)
                Button("删除") { sendResponderAction(#selector(CanvasNSView.delete(_:))) }
                Button("全选") { sendResponderAction(#selector(CanvasNSView.selectAll(_:))) }
                    .keyboardShortcut("a", modifiers: .command)
            }
        }
    }

    /// 标准编辑动作走响应者链：文本框编辑时作用于字段编辑器，否则由画布处理。
    private func sendResponderAction(_ selector: Selector) {
        NSApp.sendAction(selector, to: nil, from: nil)
    }
}
