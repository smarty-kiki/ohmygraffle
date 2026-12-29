import SwiftUI
import AppKit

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

    /// 转为 SwiftUI KeyboardShortcut（用于工具栏按钮等原生快捷键入口；特殊键或空输入返回 nil）。
    var keyboardShortcut: KeyboardShortcut? {
        guard !input.isEmpty, !modifiers.isEmpty else { return nil }
        let key: KeyEquivalent
        switch input {
        case "up": key = .upArrow
        case "down": key = .downArrow
        case "left": key = .leftArrow
        case "right": key = .rightArrow
        case "delete": key = .delete
        case "escape": key = .escape
        case "return": key = .return
        case "space": key = .space
        default:
            guard input.count == 1, let ch = input.first else { return nil }
            key = KeyEquivalent(ch)
        }
        var eventModifiers: EventModifiers = []
        if modifiers.contains(.command) { eventModifiers.insert(.command) }
        if modifiers.contains(.option) { eventModifiers.insert(.option) }
        if modifiers.contains(.shift) { eventModifiers.insert(.shift) }
        if modifiers.contains(.control) { eventModifiers.insert(.control) }
        return KeyboardShortcut(key, modifiers: eventModifiers)
    }

    /// 转为 NSMenuItem 的 keyEquivalent / 修饰键，让右键菜单里标题左对齐、快捷键右对齐。
    var menuItemKey: (keyEquivalent: String, modifiers: NSEvent.ModifierFlags) {
        let keyEquivalent: String
        switch input {
        case "delete": keyEquivalent = "\u{8}"
        case "return": keyEquivalent = "\r"
        case "escape": keyEquivalent = "\u{1b}"
        case "up": keyEquivalent = String(UnicodeScalar(0xF700)!)
        case "down": keyEquivalent = String(UnicodeScalar(0xF701)!)
        case "left": keyEquivalent = String(UnicodeScalar(0xF702)!)
        case "right": keyEquivalent = String(UnicodeScalar(0xF703)!)
        case "space": keyEquivalent = " "
        default:
            keyEquivalent = modifiers.contains(.shift) ? input.uppercased() : input
        }
        var mask: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { mask.insert(.command) }
        if modifiers.contains(.option) { mask.insert(.option) }
        if modifiers.contains(.shift) { mask.insert(.shift) }
        if modifiers.contains(.control) { mask.insert(.control) }
        return (keyEquivalent, mask)
    }

    /// 从 AppKit 键盘事件构造规范化快捷键（与输入法/Shift 产生的字符差异无关）。
    static func from(event: NSEvent) -> ShortcutKey {
        var mods: Set<ShortcutModifier> = []
        let flags = event.modifierFlags
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.control) { mods.insert(.control) }

        let input: String
        switch Int(event.keyCode) {
        case 126: input = "up"
        case 125: input = "down"
        case 123: input = "left"
        case 124: input = "right"
        case 51, 117: input = "delete"
        case 53: input = "escape"
        case 36, 76: input = "return"
        case 49: input = "space"
        default:
            if let chars = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers {
                input = chars.lowercased()
            } else {
                input = ""
            }
        }
        return ShortcutKey(input, mods)
    }
}

// MARK: - Categories

enum ShortcutCategory: String, CaseIterable, Identifiable {
    case tools, editing, text, arrangement, alignment, autoLayout, view, app

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tools: return "工具模式"
        case .editing: return "编辑"
        case .text: return "文字"
        case .arrangement: return "层级与分组"
        case .alignment: return "对齐与分布"
        case .autoLayout: return "自动布局"
        case .view: return "视图与窗口"
        case .app: return "应用"
        }
    }

    var symbol: String {
        switch self {
        case .tools: return "cursorarrow"
        case .editing: return "pencil.and.outline"
        case .text: return "text.cursor"
        case .arrangement: return "square.3.layers.3d"
        case .alignment: return "align.horizontal.center"
        case .autoLayout: return "square.grid.3x3.topleft.filled"
        case .view: return "magnifyingglass"
        case .app: return "macwindow"
        }
    }
}

// MARK: - Commands

enum ShortcutCommand: String, CaseIterable, Codable {
    // 工具模式（形状工具即 D 模式）
    case toolSelect, duplicate, toolConnector, toolText, toolHand
    // 编辑
    case undo, undoStep, redo
    case delete
    case copy, cut, paste
    case selectAll
    // 文字
    case editText, bold, italic, underline
    // 层级与分组
    case group, ungroup
    // 对齐与分布
    case alignLeft, alignCenterX, alignRight, alignTop, alignCenterY, alignBottom
    case distributeHorizontal, distributeVertical
    // 自动布局
    case layoutHierarchicalDown, layoutHierarchicalRight, layoutMindmap, layoutGrid, autoRoute, autoConnect
    // 视图与窗口
    case zoomIn, zoomOut, zoomActualSize, zoomToFit, toggleInspector
    // 应用
    case search

    var category: ShortcutCategory {
        switch self {
        case .toolSelect, .duplicate, .toolConnector, .toolText, .toolHand:
            return .tools
        case .undo, .undoStep, .redo, .delete, .copy, .cut, .paste, .selectAll:
            return .editing
        case .editText, .bold, .italic, .underline:
            return .text
        case .group, .ungroup:
            return .arrangement
        case .alignLeft, .alignCenterX, .alignRight, .alignTop, .alignCenterY, .alignBottom,
             .distributeHorizontal, .distributeVertical:
            return .alignment
        case .layoutHierarchicalDown, .layoutHierarchicalRight, .layoutMindmap, .layoutGrid, .autoRoute, .autoConnect:
            return .autoLayout
        case .zoomIn, .zoomOut, .zoomActualSize, .zoomToFit, .toggleInspector:
            return .view
        case .search:
            return .app
        }
    }

    var title: String {
        switch self {
        case .toolSelect: return "选择工具"
        case .duplicate: return "形状工具"
        case .toolConnector: return "连接线工具"
        case .toolText: return "文字工具"
        case .toolHand: return "抓手工具"
        case .undo: return "撤销"
        case .undoStep: return "逐步撤销"
        case .redo: return "重做"
        case .delete: return "删除"
        case .copy: return "复制"
        case .cut: return "剪切"
        case .paste: return "粘贴"
        case .selectAll: return "全选"
        case .editText: return "编辑文字"
        case .bold: return "粗体"
        case .italic: return "斜体"
        case .underline: return "下划线"
        case .group: return "创建分组"
        case .ungroup: return "解散分组"
        case .alignLeft: return "左对齐"
        case .alignCenterX: return "水平居中"
        case .alignRight: return "右对齐"
        case .alignTop: return "顶对齐"
        case .alignCenterY: return "垂直居中"
        case .alignBottom: return "底对齐"
        case .distributeHorizontal: return "水平等距分布"
        case .distributeVertical: return "垂直等距分布"
        case .layoutHierarchicalDown: return "层级布局（向下）"
        case .layoutHierarchicalRight: return "层级布局（向右）"
        case .layoutMindmap: return "思维导图布局"
        case .layoutGrid: return "网格布局"
        case .autoRoute: return "一键自动走线"
        case .autoConnect: return "自动连线"
        case .zoomIn: return "放大"
        case .zoomOut: return "缩小"
        case .zoomActualSize: return "实际大小（100%）"
        case .zoomToFit: return "缩放以适应内容"
        case .toggleInspector: return "显示 / 隐藏右侧浮层"
        case .search: return "搜索"
        }
    }

    var detail: String {
        switch self {
        case .toolSelect: return "按住进入选择模式，松开回到选择模式"
        case .duplicate: return "按住 D 进入形状模式：点击画布创建形状；选中形状时复制其样式并连接到所选形状"
        case .toolConnector: return "按住后从一个形状拖到另一个形状创建连接线"
        case .toolText: return "按住后点击画布创建文本框"
        case .toolHand: return "按住后拖动画布平移视图"
        case .undo: return "合并连续同类操作为一步撤销"
        case .undoStep: return "只撤销上一步操作"
        case .redo: return "重做最近撤销的操作"
        case .delete: return "删除所选对象"
        case .copy: return "复制所选对象（同时生成透明 PNG）"
        case .cut: return "复制后删除所选对象"
        case .paste: return "粘贴对象，或在所选形状中粘贴文字"
        case .selectAll: return "选择当前画布上的全部对象"
        case .editText: return "编辑所选形状 / 文本框 / 标签的文字"
        case .bold: return "切换所选对象文字的粗体"
        case .italic: return "切换所选对象文字的斜体"
        case .underline: return "切换所选对象文字的下划线"
        case .group: return "把所选形状创建为分组"
        case .ungroup: return "解散所选分组"
        case .alignLeft: return "所选形状左边缘对齐"
        case .alignCenterX: return "所选形状水平居中对齐"
        case .alignRight: return "所选形状右边缘对齐"
        case .alignTop: return "所选形状上边缘对齐"
        case .alignCenterY: return "所选形状垂直居中对齐"
        case .alignBottom: return "所选形状下边缘对齐"
        case .distributeHorizontal: return "所选形状水平等距分布"
        case .distributeVertical: return "所选形状垂直等距分布"
        case .layoutHierarchicalDown: return "按连接关系层级排列，自上而下"
        case .layoutHierarchicalRight: return "按连接关系层级排列，自左向右"
        case .layoutMindmap: return "以最早创建的形状为中心，分支向左右展开"
        case .layoutGrid: return "按文字统一尺寸并均匀铺满为整齐网格"
        case .autoRoute: return "把所有连接线切换为自动优化正交折线"
        case .autoConnect: return "把所选形状自动串成流程连线"
        case .zoomIn: return "放大画布"
        case .zoomOut: return "缩小画布"
        case .zoomActualSize: return "缩放恢复为 100%"
        case .zoomToFit: return "缩放并居中显示全部内容"
        case .toggleInspector: return "展开或收起右侧属性浮层"
        case .search: return "展开并聚焦工具栏搜索框"
        }
    }

    /// 默认快捷键；nil 表示默认未设置（可在设置界面里自行指定）。
    var defaultKey: ShortcutKey? {
        switch self {
        case .toolSelect: return ShortcutKey("v")
        case .duplicate: return ShortcutKey("d")
        case .toolConnector: return ShortcutKey("c")
        case .toolText: return ShortcutKey("t")
        case .toolHand: return ShortcutKey("space")
        case .undo: return ShortcutKey("z", [.command])
        case .undoStep: return ShortcutKey("z", [.command, .option])
        case .redo: return ShortcutKey("z", [.command, .shift])
        case .delete: return ShortcutKey("delete")
        case .copy: return ShortcutKey("c", [.command])
        case .cut: return ShortcutKey("x", [.command])
        case .paste: return ShortcutKey("v", [.command])
        case .selectAll: return ShortcutKey("a", [.command])
        case .editText: return ShortcutKey("return")
        case .bold: return ShortcutKey("b", [.command])
        case .italic: return ShortcutKey("i", [.command])
        case .underline: return ShortcutKey("u", [.command])
        case .group: return ShortcutKey("g", [.command])
        case .ungroup: return ShortcutKey("g", [.command, .shift])
        case .alignLeft, .alignCenterX, .alignRight, .alignTop, .alignCenterY, .alignBottom,
             .distributeHorizontal, .distributeVertical:
            return nil
        case .layoutHierarchicalDown, .layoutHierarchicalRight, .layoutMindmap, .layoutGrid, .autoRoute, .autoConnect:
            return nil
        case .zoomIn: return ShortcutKey("+", [.command])
        case .zoomOut: return ShortcutKey("-", [.command])
        case .zoomActualSize: return ShortcutKey("0", [.command])
        case .zoomToFit: return ShortcutKey("1", [.command])
        case .toggleInspector: return nil
        case .search: return ShortcutKey("f", [.command])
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
    /// 每次修改自增，用于通知画布刷新快捷键（快捷键在事件处理时实时读取，此值用于触发界面刷新）。
    var revision: Int = 0

    init() {
        load()
    }

    func key(for command: ShortcutCommand) -> ShortcutKey? {
        if let override = overrides[command.rawValue] { return override }
        return command.defaultKey
    }

    func display(for command: ShortcutCommand) -> String {
        key(for: command)?.display ?? "未设置"
    }

    func setKey(_ key: ShortcutKey, for command: ShortcutCommand) {
        overrides[command.rawValue] = key
        revision += 1
        save()
    }

    func reset(_ command: ShortcutCommand) {
        overrides.removeValue(forKey: command.rawValue)
        // 恢复默认时，如果默认快捷键已被其它命令的自定义覆盖占用，一并清除那个覆盖，避免产生重复快捷键。
        if let defaultKey = command.defaultKey {
            for other in ShortcutCommand.allCases where other != command {
                if overrides[other.rawValue] == defaultKey {
                    overrides.removeValue(forKey: other.rawValue)
                }
            }
        }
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
        for command in ShortcutCommand.allCases {
            if let bound = self.key(for: command), bound == key {
                return command
            }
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


/// 按需给视图附加 SwiftUI 键盘快捷键（nil 时不附加）。
struct OptionalKeyboardShortcut: ViewModifier {
    let shortcut: KeyboardShortcut?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let shortcut {
            content.keyboardShortcut(shortcut)
        } else {
            content
        }
    }
}
