import SwiftUI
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
    @FocusState private var isFocused: Bool

    var body: some View {
        if isExpanded {
            expandedBar
        } else {
            collapsedButton
        }
    }

    private var collapsedButton: some View {
        Button {
            expand()
        } label: {
            Image(systemName: "magnifyingglass")
        }
        .keyboardShortcut("f", modifiers: .command)
        .help("搜索")
        .accessibilityLabel("搜索")
    }

    private var expandedBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("搜索形状文字或连接线标签", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isFocused)
                .onSubmit { handleSubmit() }
                .onChange(of: query) { _, newValue in
                    handleQueryChange(newValue)
                }
                .onExitCommand { clearAndCollapse() }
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
        .onAppear {
            // 展开后立即把键盘焦点交给输入框，点完可以直接打字。
            focusInput()
        }
    }

    private var counterText: String {
        let count = model.searchHits.count
        guard count > 0 else { return "0/0" }
        return "\(min(currentIndex, count - 1) + 1)/\(count)"
    }

    private func expand() {
        isExpanded = true
        focusInput()
    }

    /// 展开后工具栏需要一次布局更新才能拿到第一响应者，这里立即请求并在下一轮再确认一次。
    private func focusInput() {
        DispatchQueue.main.async {
            if isExpanded { isFocused = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            if isExpanded { isFocused = true }
        }
    }

    private func handleQueryChange(_ newValue: String) {
        // 输入内容一变化，旧的搜索结果与计数即失效，需要再次按回车重新搜索。
        submittedQuery = ""
        hasSearched = false
        currentIndex = 0
        if !model.searchHits.isEmpty {
            model.searchHits = []
        }
        if model.searchQuery != newValue {
            model.searchQuery = newValue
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
        model.searchQuery = ""
        model.searchHits = []
        isFocused = false
        isExpanded = false
    }
}
