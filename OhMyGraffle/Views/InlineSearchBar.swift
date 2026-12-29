import SwiftUI
import AppKit
import OhMyGraffleCore

/// 工具栏内联搜索：点击图标展开为输入框；
/// 输入文字按回车后搜索并跳到第 1 个结果（右侧显示 1/总数），继续回车依次跳到后续结果；
/// 最右侧的叉用于清空并恢复为图标。
struct InlineSearchBar: View {
    @Bindable var model: EditorModel

    @State private var isExpanded = false
    @State private var query = ""
    @State private var hasSearched = false
    @State private var submittedQuery = ""
    @State private var currentIndex = 0
    @State private var isFocused = false
    @State private var focusToken = 0

    var body: some View {
        Group {
            if isExpanded {
                expandedBar
            } else {
                collapsedButton
            }
        }
        .onChange(of: model.searchRequestToken) { _, _ in
            expand()
        }
        .onChange(of: model.searchHits.count) { _, count in
            if count == 0 {
                currentIndex = 0
            } else if currentIndex >= count {
                currentIndex = count - 1
            }
        }
    }

    private var collapsedButton: some View {
        Button {
            expand()
        } label: {
            Image(systemName: "magnifyingglass")
        }
        .modifier(OptionalKeyboardShortcut(shortcut: model.shortcuts.key(for: .search)?.keyboardShortcut))
        .help("搜索")
        .accessibilityLabel("搜索")
    }

    private var expandedBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            FocusedSearchField(
                text: $query,
                placeholder: "搜索形状文字或连接线标签",
                focusToken: focusToken,
                onSubmit: { handleSubmit() },
                onCancel: { clearAndCollapse() },
                onTextChange: { handleQueryChange($0) },
                onFocusChange: { isFocused = $0 }
            )
            .frame(maxWidth: .infinity)
            if hasSearched {
                Text(counterText)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(model.searchHits.isEmpty ? Color.secondary : Color.accentColor)
                    .fixedSize()
                    .accessibilityLabel("搜索结果 \(counterText)")
            }
            Button {
                clearAndCollapse()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("清除搜索")
            .accessibilityLabel("清除搜索")
        }
        .padding(.horizontal, 8)
        .frame(width: 230, height: 28)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.accentColor.opacity(isFocused ? 0.55 : 0.2), lineWidth: 1)
        )
    }

    private var counterText: String {
        let count = model.searchHits.count
        guard count > 0 else { return "0/0" }
        return "\(min(currentIndex, count - 1) + 1)/\(count)"
    }

    private func expand() {
        isExpanded = true
        focusToken += 1
    }

    private func handleQueryChange(_ newValue: String) {
        // 输入内容一变化，旧的搜索结果与计数即失效，需要再次按回车重新搜索。
        submittedQuery = ""
        hasSearched = false
        currentIndex = 0
        if model.searchQuery != newValue || !model.searchHits.isEmpty {
            model.updateSearchQuery(newValue)
        }
    }

    private func handleSubmit() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !hasSearched || submittedQuery != trimmed {
            model.searchQuery = query
            model.runSearch()
            submittedQuery = trimmed
            hasSearched = true
            currentIndex = 0
            jumpToCurrent()
        } else {
            // 继续回车依次跳到下一个结果（到最后一个后回到第一个）。
            let count = model.searchHits.count
            guard count > 0 else { return }
            currentIndex = (currentIndex + 1) % count
            jumpToCurrent()
        }
    }

    private func jumpToCurrent() {
        let hits = model.searchHits
        guard !hits.isEmpty, currentIndex >= 0, currentIndex < hits.count else { return }
        // 选中对应元素，并把画布视角移到以该元素为中心。
        model.selectSearchHit(hits[currentIndex])
    }

    private func clearAndCollapse() {
        query = ""
        submittedQuery = ""
        hasSearched = false
        currentIndex = 0
        model.clearSearch()
        isFocused = false
        isExpanded = false
        model.requestCanvasFocus()
    }
}

// MARK: - AppKit-backed text field with reliable immediate focus

/// SwiftUI `TextField` 放在工具栏里时 `@FocusState` 常常拿不到第一响应者；
/// 这里直接用 `NSTextField`，在展开后立即 `makeFirstResponder`，保证点完就能打字。
private struct FocusedSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var focusToken: Int
    var onSubmit: () -> Void
    var onCancel: () -> Void
    var onTextChange: (String) -> Void
    var onFocusChange: (Bool) -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FocusedSearchField
        var lastFocusToken = -1

        init(_ parent: FocusedSearchField) {
            self.parent = parent
        }

        func requestFocus(_ field: NSTextField) {
            guard let window = field.window else { return }
            if window.firstResponder !== field.currentEditor() {
                window.makeFirstResponder(field)
            }
            if let editor = field.currentEditor() {
                let length = field.stringValue.utf16.count
                editor.selectedRange = NSRange(location: length, length: 0)
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocusChange(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChange(false)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let value = field.stringValue
            if parent.text != value {
                parent.text = value
            }
            parent.onTextChange(value)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> FocusTextField {
        let field = FocusTextField()
        field.stringValue = text
        field.placeholderString = placeholder
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12)
        field.textColor = .labelColor
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.onWindowAttached = { [weak coordinator = context.coordinator, weak field] in
            guard let coordinator, let field else { return }
            coordinator.requestFocus(field)
        }
        if focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { [weak coordinator = context.coordinator, weak field] in
                guard let coordinator, let field else { return }
                coordinator.requestFocus(field)
            }
        }
        return field
    }

    func updateNSView(_ nsView: FocusTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }
        if focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { [weak coordinator = context.coordinator, weak nsView] in
                guard let coordinator, let nsView else { return }
                coordinator.requestFocus(nsView)
            }
        }
    }
}

final class FocusTextField: NSTextField {
    var onWindowAttached: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.onWindowAttached?()
        }
    }
}
