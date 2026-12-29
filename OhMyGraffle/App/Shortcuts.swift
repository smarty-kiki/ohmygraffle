import SwiftUI
import UIKit

// MARK: - Modifiers

enum ShortcutModifier: String, Codable, Hashable, CaseIterable {
    case command, option, shift, control

    var symbol: String {
        switch self {
        case .command: return "⌘"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .control: return "⌃"
        }
    }

    var uiFlag: UIKeyModifierFlags {
        switch self {
        case .command: return .command
        case .option: return .alternate
        case .shift: return .shift
        case .control: return .control
        }
    }
}

// MARK: - Key

struct ShortcutKey: Codable, Equatable, Hashable {
    /// 小写字母 / 符号，或特殊名："delete"、"return"、"escape"、"up"、"down"、"left"、"right"、"space"。
    var input: String
    var modifiers: Set<ShortcutModifier>

    init(_ input: String, _ modifiers: Set<ShortcutModifier> = []) {
        self.input = input
        self.modifiers = modifiers
    }

    var display: String {
        let order: [ShortcutModifier] = [.control, .option, .shift, .command]
        let mods = order.filter { modifiers.contains($0) }.map(\.symbol).joined()
        let name: String
        switch input {
        case "delete": name = "⌫"
        case "return": name = "↩"
        case "escape": name = "⎋"
        case "up": name = "↑"
        case "down": name = "↓"
        case "left": name = "←"
        case "right": name = "→"
        case "space": name = "空格"
        default: name = input.uppercased()
        }
        return mods + name
    }

    var uiInput: String {
        switch input {
        case "delete": return UIKeyCommand.inputDelete
        case "return": return "\r"
        case "escape": return UIKeyCommand.inputEscape
        case "up": return UIKeyCommand.inputUpArrow
        case "down": return UIKeyCommand.inputDownArrow
        case "left": return UIKeyCommand.inputLeftArrow
        case "right": return UIKeyCommand.inputRightArrow
        case "space": return " "
        default: return input
        }
    }

    var uiFlags: UIKeyModifierFlags {
        modifiers.reduce(UIKeyModifierFlags()) { $0.union($1.uiFlag) }
    }

    /// Build a normalized key from UIKit input + flags.
    static func fromUIKit(input: String, flags: UIKeyModifierFlags) -> ShortcutKey {
        var mods: Set<ShortcutModifier> = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.alternate) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.control) { mods.insert(.control) }

        let normalized: String
        switch input {
        case UIKeyCommand.inputUpArrow: normalized = "up"
        case UIKeyCommand.inputDownArrow: normalized = "down"
        case UIKeyCommand.inputLeftArrow: normalized = "left"
        case UIKeyCommand.inputRightArrow: normalized = "right"
        case UIKeyCommand.inputDelete, "\u{8}": normalized = "delete"
        case UIKeyCommand.inputEscape: normalized = "escape"
        case "\r", "\n": normalized = "return"
        case " ": normalized = "space"
        default: normalized = input.lowercased()
        }
        return ShortcutKey(normalized, mods)
    }
}

// MARK: - Commands

enum ShortcutCommand: String, CaseIterable, Codable {
    case toolSelect, toolShape, toolConnector, toolText, toolHand
    case duplicate
    case undo, undoStep, redo
    case delete
    case copy, cut, paste
    case selectAll
    case group, ungroup
    case zoomIn, zoomOut, zoomActualSize, zoomToFit
    case bringForward, sendBackward, bringToFront, sendToBack

    var title: String {
        switch self {
        case .toolSelect: return "选择工具"
        case .toolShape: return "形状工具"
        case .toolConnector: return "连接线工具"
        case .toolText: return "文字工具"
        case .toolHand: return "抓手工具"
        case .duplicate: return "复制克隆"
        case .undo: return "撤销"
        case .undoStep: return "逐步撤销"
        case .redo: return "重做"
        case .delete: return "删除"
        case .copy: return "复制"
        case .cut: return "剪切"
        case .paste: return "粘贴"
        case .selectAll: return "全选"
        case .group: return "创建分组"
        case .ungroup: return "解散分组"
        case .zoomIn: return "放大"
        case .zoomOut: return "缩小"
        case .zoomActualSize: return "实际大小（100%）"
        case .zoomToFit: return "缩放以适应内容"
        case .bringForward: return "上移一层"
        case .sendBackward: return "下移一层"
        case .bringToFront: return "置顶"
        case .sendToBack: return "置底"
        }
    }

    var defaultKey: ShortcutKey {
        switch self {
        case .toolSelect: return ShortcutKey("v")
        case .toolShape: return ShortcutKey("s")
        case .toolConnector: return ShortcutKey("l")
        case .toolText: return ShortcutKey("t")
        case .toolHand: return ShortcutKey("h")
        case .duplicate: return ShortcutKey("d")
        case .undo: return ShortcutKey("z", [.command])
        case .undoStep: return ShortcutKey("z", [.command, .option])
        case .redo: return ShortcutKey("z", [.command, .shift])
        case .delete: return ShortcutKey("delete")
        case .copy: return ShortcutKey("c", [.command])
        case .cut: return ShortcutKey("x", [.command])
        case .paste: return ShortcutKey("v", [.command])
        case .selectAll: return ShortcutKey("a", [.command])
        case .group: return ShortcutKey("g", [.command])
        case .ungroup: return ShortcutKey("g", [.command, .shift])
        case .zoomIn: return ShortcutKey("+", [.command])
        case .zoomOut: return ShortcutKey("-", [.command])
        case .zoomActualSize: return ShortcutKey("0", [.command])
        case .zoomToFit: return ShortcutKey("1", [.command])
        case .bringForward: return ShortcutKey("]", [.command])
        case .sendBackward: return ShortcutKey("[", [.command])
        case .bringToFront: return ShortcutKey("]", [.command, .shift])
        case .sendToBack: return ShortcutKey("[", [.command, .shift])
        }
    }

    /// Extra aliases that always trigger this command (e.g. ⌘= for 放大).
    var aliases: [ShortcutKey] {
        switch self {
        case .zoomIn: return [ShortcutKey("=", [.command])]
        default: return []
        }
    }
}

// MARK: - Settings store (I4)

@MainActor
@Observable
final class ShortcutSettings {
    private static let defaultsKey = "OhMyGraffle.shortcuts.v1"

    var overrides: [String: ShortcutKey] = [:]
    /// 每次修改自增，用于通知画布刷新 UIKeyCommand。
    var revision: Int = 0

    init() {
        load()
    }

    func key(for command: ShortcutCommand) -> ShortcutKey {
        overrides[command.rawValue] ?? command.defaultKey
    }

    func setKey(_ key: ShortcutKey, for command: ShortcutCommand) {
        overrides[command.rawValue] = key
        revision += 1
        save()
    }

    func reset(_ command: ShortcutCommand) {
        overrides.removeValue(forKey: command.rawValue)
        revision += 1
        save()
    }

    func resetAll() {
        overrides = [:]
        revision += 1
        save()
    }

    func isCustomized(_ command: ShortcutCommand) -> Bool {
        overrides[command.rawValue] != nil
    }

    /// Find the command bound to `key` (overrides take priority over defaults).
    func command(for key: ShortcutKey) -> ShortcutCommand? {
        for command in ShortcutCommand.allCases where self.key(for: command) == key {
            return command
        }
        for command in ShortcutCommand.allCases where command.aliases.contains(key) {
            return command
        }
        return nil
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([String: ShortcutKey].self, from: data) else { return }
        overrides = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(overrides) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
