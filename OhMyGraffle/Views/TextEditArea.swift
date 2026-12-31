import SwiftUI
import AppKit

/// 文字编辑弹层里的多行输入区域：用 AppKit `NSTextView` 实现，
/// 出现后立即成为第一响应者并把光标放到末尾，保证直接输入/继续输入不丢字；
/// ESC 通过 `cancelOperation` 交给调用方取消编辑；回车确定，⌘↩ 换行。
struct TextEditArea: NSViewRepresentable {
    @Binding var text: String
    var selectAllOnFocus: Bool = false
    var onConfirm: () -> Void
    var onCancel: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TextEditArea
        weak var textView: FocusTextView?

        init(_ parent: TextEditArea) {
            self.parent = parent
        }

        func requestFocus() {
            guard let textView, let window = textView.window else { return }
            if window.firstResponder !== textView {
                window.makeFirstResponder(textView)
            }
            let length = (textView.string as NSString).length
            if parent.selectAllOnFocus {
                textView.setSelectedRange(NSRange(location: 0, length: length))
            } else {
                textView.setSelectedRange(NSRange(location: length, length: 0))
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                // 回车确定；⌘↩ 才插入换行。
                if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                    textView.insertNewline(nil)
                } else {
                    parent.onConfirm()
                }
                return true
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let textView = FocusTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = context.coordinator
        textView.string = text
        textView.onWindowAttached = { [weak coordinator = context.coordinator] in
            coordinator?.requestFocus()
        }
        scroll.documentView = textView
        context.coordinator.textView = textView
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        if textView.string != text {
            textView.string = text
            let length = (text as NSString).length
            if selectAllOnFocus {
                textView.setSelectedRange(NSRange(location: 0, length: length))
            } else {
                textView.setSelectedRange(NSRange(location: length, length: 0))
            }
        }
    }
}

final class FocusTextView: NSTextView {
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
