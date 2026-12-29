import SwiftUI
import OhMyGraffleCore

// MARK: - K4 画布内搜索

struct SearchView: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索形状文字或连接线标签", text: $model.searchQuery)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit { model.runSearch() }
                        .onChange(of: model.searchQuery) { _, _ in
                            model.runSearch()
                        }
                    if !model.searchQuery.isEmpty {
                        Button {
                            model.searchQuery = ""
                            model.runSearch()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                .padding(12)

                if model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Spacer()
                    Text("输入关键词，搜索画布中的形状文字与连接线标签")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Spacer()
                } else if model.searchHits.isEmpty {
                    Spacer()
                    Text("没有找到「\(model.searchQuery)」")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    List {
                        ForEach(Array(model.searchHits.enumerated()), id: \.offset) { _, hit in
                            Button {
                                model.selectSearchHit(hit)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: hit.isConnectorLabel ? "tag" : "square.text.square")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(hit.matchedText)
                                            .font(.subheadline)
                                            .lineLimit(2)
                                            .foregroundStyle(.primary)
                                        Text(hit.isConnectorLabel ? "连接线文字标签" : "形状文字")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            focused = true
            model.runSearch()
        }
    }
}
