import SwiftUI
import AppKit

// MARK: - I4 快捷键自定义设置（大尺寸界面）

struct ShortcutsSettingsView: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    @State private var capturing: ShortcutCommand?
    @State private var conflictMessage: String?
    @State private var selectedCategory: ShortcutCategory?
    @State private var filterText: String = ""

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var fixedShortcuts: [(title: String, key: String, detail: String)] {
        let handKey = model.shortcuts.key(for: .toolHand)?.display
        let panKey = handKey.map { "\($0) + 拖动" } ?? "未设置"
        return [
            ("移动选中对象", "↑ ↓ ← →", "每次移动 10 像素"),
            ("精细移动选中对象", "⇧ + ↑ ↓ ← →", "每次移动 1 像素"),
            ("切换形状种类", "形状模式 + ↑ ↓", "按住形状快捷键期间切换待绘制的形状"),
            ("取消 / 关闭", "Esc", "取消文字编辑、退出分组、清除选择或折叠搜索"),
            ("编辑文字 / 加折点", "双击", "双击形状或文本框编辑文字；双击连接线加折点或标签"),
            ("缩放画布", "⌘ + 滚轮 / 捏合", "缩放视图；双指滚动平移画布"),
            ("平移画布", panKey, "按住抓手工具快捷键后拖动画布平移视图"),
            ("打开快捷键设置", "⌘ ,", "从顶部应用菜单打开本界面")
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                categorySidebar
                Divider()
                contentArea
            }
            Divider()
            footer
        }
        .frame(width: 940, height: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if capturing != nil {
                captureOverlay
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "keyboard")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text("快捷键设置")
                    .font(.title2.weight(.semibold))
                Text("点击任意操作后按下新的按键组合，修改立即生效并自动保存；按 Esc 取消录入。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("搜索操作名称或按键…", text: $filterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !filterText.isEmpty {
                    Button {
                        filterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(width: 220, height: 28)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: Sidebar

    private var categorySidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            sidebarButton(title: "全部快捷键", symbol: "keyboard", selected: selectedCategory == nil) {
                selectedCategory = nil
            }
            ForEach(ShortcutCategory.allCases) { category in
                sidebarButton(title: category.title, symbol: category.symbol, selected: selectedCategory == category) {
                    selectedCategory = category
                }
            }
            Spacer()
            Text("共 \(ShortcutCommand.allCases.count) 项可自定义操作")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
        }
        .padding(10)
        .frame(width: 188)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
    }

    private func sidebarButton(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(selected ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Content

    private var contentArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if visibleCategoryHasCommands {
                    ForEach(visibleCategories) { category in
                        let commands = commands(in: category)
                        if !commands.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: category.symbol)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                    Text(category.title)
                                        .font(.headline)
                                }
                                LazyVGrid(columns: columns, spacing: 8) {
                                    ForEach(commands, id: \.self) { command in
                                        shortcutRow(command)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                        Text("没有匹配「\(filterText)」的操作")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                }

                fixedShortcutsSection
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var normalizedFilter: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var visibleCategories: [ShortcutCategory] {
        if let selectedCategory { return [selectedCategory] }
        return ShortcutCategory.allCases
    }

    private var visibleCategoryHasCommands: Bool {
        visibleCategories.contains { !commands(in: $0).isEmpty }
    }

    private func commands(in category: ShortcutCategory) -> [ShortcutCommand] {
        let filter = normalizedFilter
        return ShortcutCommand.allCases.filter { command in
            guard command.category == category else { return false }
            guard !filter.isEmpty else { return true }
            if command.title.lowercased().contains(filter) { return true }
            if command.detail.lowercased().contains(filter) { return true }
            if let key = model.shortcuts.key(for: command), key.display.lowercased().contains(filter) { return true }
            return false
        }
    }

    private func shortcutRow(_ command: ShortcutCommand) -> some View {
        let currentKey = model.shortcuts.key(for: command)
        let customized = model.shortcuts.isCustomized(command)
        return HStack(spacing: 6) {
            Button {
                conflictMessage = nil
                capturing = command
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(command.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(command.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    shortcutKeyCap(currentKey?.display ?? "未设置", empty: currentKey == nil, customized: customized)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if customized {
                Button {
                    model.shortcuts.reset(command)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("恢复默认快捷键")
                .accessibilityLabel("恢复默认快捷键")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private func shortcutKeyCap(_ text: String, empty: Bool, customized: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(empty ? Color.secondary : (customized ? Color.accentColor : Color.primary))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minWidth: 56)
            .background(
                empty ? Color.clear : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        empty ? Color.secondary.opacity(0.4) : (customized ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.1)),
                        style: SwiftUI.StrokeStyle(lineWidth: 1, dash: empty ? [4, 3] : [])
                    )
            )
    }

    private var fixedShortcutsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("固定快捷键（不可修改）")
                    .font(.headline)
            }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Array(fixedShortcuts.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 13, weight: .medium))
                            Text(item.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(item.key)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.32), in: RoundedRectangle(cornerRadius: 9))
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Text("点击操作行后按下新快捷键（可带 ⌘ ⌥ ⇧ ⌃）；带 ↺ 表示已自定义，可单独恢复默认。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("全部恢复默认") {
                model.shortcuts.resetAll()
            }
            .disabled(model.shortcuts.overrides.isEmpty)
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .bold()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: Capture overlay

    private var captureOverlay: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    capturing = nil
                }
            VStack(spacing: 12) {
                if let command = capturing {
                    Text("为「\(command.title)」设置快捷键")
                        .font(.title3.weight(.semibold))
                    Text(command.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.accentColor.opacity(conflictMessage == nil ? 0.55 : 0.9), lineWidth: 2)
                        Text(conflictMessage == nil ? "请按下新的快捷键…" : "快捷键不可用")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(conflictMessage == nil ? Color.secondary : Color.red)
                    }
                    .frame(width: 240, height: 58)

                    KeyCaptureView { key in
                        handleCapturedKey(key, for: command)
                    }
                    .frame(width: 1, height: 1)

                    if let conflictMessage {
                        Text(conflictMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("取消") {
                        capturing = nil
                        conflictMessage = nil
                    }
                    .keyboardShortcut(.cancelAction)
                    .padding(.top, 2)
                }
            }
            .padding(24)
            .frame(width: 400)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        }
    }

    private func handleCapturedKey(_ key: ShortcutKey, for command: ShortcutCommand) {
        if key.input == "escape" && key.modifiers.isEmpty {
            capturing = nil
            conflictMessage = nil
            return
        }
        guard !key.input.isEmpty else { return }
        if isReservedFixedKey(key) {
            conflictMessage = "「\(key.display)」被固定快捷键或系统菜单占用，请换一个"
            return
        }
        if let existing = model.shortcuts.command(for: key), existing != command {
            conflictMessage = "「\(key.display)」已被「\(existing.title)」占用，请换一个"
            return
        }
        model.shortcuts.setKey(key, for: command)
        capturing = nil
        conflictMessage = nil
    }

    private func isReservedFixedKey(_ key: ShortcutKey) -> Bool {
        let arrows: Set<String> = ["up", "down", "left", "right"]
        if arrows.contains(key.input) && (key.modifiers.isEmpty || key.modifiers == [.shift]) {
            return true
        }
        if key.input == "escape" && key.modifiers.isEmpty { return true }
        if key.input == "," && key.modifiers == [.command] { return true }
        // 未替换的系统菜单快捷键（文件 / 窗口 / 应用菜单）不能分配给自定义操作，否则会被系统菜单优先拦截。
        let systemMenuCombos: [(String, Set<ShortcutModifier>)] = [
            ("n", [.command]),
            ("o", [.command]),
            ("s", [.command]),
            ("s", [.command, .option]),
            ("s", [.command, .shift]),
            ("s", [.command, .option, .shift]),
            ("w", [.command]),
            ("w", [.command, .shift]),
            ("q", [.command]),
            ("m", [.command]),
            ("h", [.command]),
            ("h", [.command, .option])
        ]
        if systemMenuCombos.contains(where: { $0.0 == key.input && $0.1 == key.modifiers }) {
            return true
        }
        return false
    }
}

// MARK: - Key capture view (hardware keyboard)

struct KeyCaptureView: NSViewRepresentable {
    let onKey: (ShortcutKey) -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let view = KeyCaptureNSView()
        view.onKey = onKey
        return view
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.onKey = onKey
        if let window = nsView.window, window.firstResponder !== nsView {
            window.makeFirstResponder(nsView)
        }
    }
}

final class KeyCaptureNSView: NSView {
    var onKey: ((ShortcutKey) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        onKey?(ShortcutKey.from(event: event))
    }
}
