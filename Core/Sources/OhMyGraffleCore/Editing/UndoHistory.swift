import Foundation

/// A6: 多步撤销栈，支持「同类连续操作合并」。
///
/// 语义（对应用户确认的示例）：
/// - 连续 20 次方向键移动（同类、同目标、时间窗口内）合并为一个 **group**。
/// - `undoGroup()`（⌘Z）：撤销最近一个 group（20 次移动一次撤销完）。
/// - `undoStep()`（⌘⌥Z）：只撤销最近的一步（每次撤回一次移动）。
/// - `redo()`（⌘⇧Z）：按上次撤销的粒度重做（group 撤销后重做整个 group；单步撤销后重做一步）。
public struct UndoHistory<State> {
    private struct Step {
        var before: State
        var after: State
        var kind: String
        var mergeKey: String?
        var groupID: UUID
        var timestamp: Date
    }

    private var initial: State
    private var steps: [Step] = []
    /// Number of applied steps (steps[0..<cursor] are applied, steps[cursor...] are undone).
    private var cursor: Int = 0
    /// Undo batches available for redo (each batch is a range of step indices).
    private var redoBatches: [Range<Int>] = []
    /// Currently open merge group.
    private var openGroup: (id: UUID, mergeKey: String, lastTimestamp: Date)?

    public private(set) var current: State

    public init(initial: State) {
        self.initial = initial
        self.current = initial
    }

    public var canUndo: Bool { cursor > 0 }
    public var canUndoStep: Bool { cursor > 0 }
    public var canRedo: Bool { !redoBatches.isEmpty && cursor < steps.count }

    /// 记录一次新的用户操作产生的状态。
    /// - Parameters:
    ///   - kind: 操作类型（如 "move"）。
    ///   - mergeKey: 同一合并键的连续操作在 `window` 秒内合并为同一撤销组；nil 不合并。
    ///   - date: 操作时间（测试可注入）。
    ///   - window: 合并时间窗口（秒）。
    public mutating func record(_ newState: State, kind: String, mergeKey: String? = nil, date: Date = Date(), window: TimeInterval = 1.5) {
        fatalError("TODO: UndoHistory.record")
    }

    /// ⌘Z：撤销最近一个合并组，返回撤销后的状态；无可撤销时返回 nil。
    @discardableResult
    public mutating func undoGroup() -> State? {
        fatalError("TODO: UndoHistory.undoGroup")
    }

    /// ⌘⌥Z：只撤销最近一步，返回撤销后的状态；无可撤销时返回 nil。
    @discardableResult
    public mutating func undoStep() -> State? {
        fatalError("TODO: UndoHistory.undoStep")
    }

    /// ⌘⇧Z：重做，返回重做后的状态；无可重做时返回 nil。
    @discardableResult
    public mutating func redo() -> State? {
        fatalError("TODO: UndoHistory.redo")
    }

    /// 重置历史（打开新文档时）。
    public mutating func reset(to state: State) {
        initial = state
        steps = []
        cursor = 0
        redoBatches = []
        openGroup = nil
        current = state
    }
}
