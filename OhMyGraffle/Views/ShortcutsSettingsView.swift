import SwiftUI
import AppKit

// MARK: - I4 快捷键自定义设置

struct ShortcutsSettingsView: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    @State private var capturing: ShortcutCommand?
    @State private var conflictMessage: String?

    private let toolCommands: [ShortcutCommand] = [.toolSelect, .toolShape, .toolConnector, .toolText, .toolHand]
    private let editCommands: [ShortcutCommand] = [.duplicate, .delete, .undo, .undoStep, .redo, .copy, .cut, .paste, .selectAll, .group, .ungroup]
    private let viewCommands: [ShortcutCommand] = [.zoomIn, .zoomOut, .zoomActualSize, .zoomToFit, .bringForward, .sendBackward, .bringToFront, .sendToBack]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(toolCommands, id: \.self) { command in
                        row(command)
                    }
                } header: {
                    Text("工具（单键切换模式）")
                }

                Section {
                    ForEach(editCommands, id: \.self) { command in
                        row(command)
                    }
                } header: {
                    Text("编辑")
                }

                Section {
                    ForEach(viewCommands, id: \.self) { command in
                        row(command)
                    }
                } header: {
                    Text("视图与层级")
                } footer: {
                    Text("点击一行后按下新的快捷键（可带 ⌘ ⌥ ⇧ ⌃ 修饰键）；按 Esc 取消。方向键移动选中对象为固定快捷键，不在此列表中。")
                }

                Section {
                    Button("全部恢复默认") {
                        model.shortcuts.resetAll()
                    }
                }
            }
            .navigationTitle("快捷键")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .overlay {
                if capturing != nil {
                    captureOverlay
                }
            }
        }
    }

    private func row(_ command: ShortcutCommand) -> some View {
        Button {
            conflictMessage = nil
            capturing = command
        } label: {
            HStack {
                Text(command.title)
                    .foregroundStyle(.primary)
                Spacer()
                Text(model.shortcuts.key(for: command).display)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(.secondary)
                Image(systemName: model.shortcuts.isCustomized(command) ? "pencil.circle.fill" : "circle")
                    .font(.caption)
                    .foregroundStyle(model.shortcuts.isCustomized(command) ? Color.accentColor : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var captureOverlay: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture { capturing = nil }
            VStack(spacing: 10) {
                if let command = capturing {
                    Text("为「\(command.title)」设置快捷键")
                        .font(.headline)
                    Text("请按下新的快捷键")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    KeyCaptureView { key in
                        if key.input == "escape" && key.modifiers.isEmpty {
                            capturing = nil
                            return
                        }
                        if let existing = model.shortcuts.command(for: key), existing != command {
                            conflictMessage = "「\(key.display)」已被「\(existing.title)」占用，请换一个"
                            return
                        }
                        model.shortcuts.setKey(key, for: command)
                        capturing = nil
                    }
                    .frame(width: 1, height: 1)
                    if let conflictMessage {
                        Text(conflictMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                    Button("取消") {
                        capturing = nil
                    }
                    .padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: 280)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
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
