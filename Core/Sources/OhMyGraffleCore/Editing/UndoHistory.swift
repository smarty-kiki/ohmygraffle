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

    /// 只读辅助：当前已应用的步数（撤销栈指针位置）。
    public var undoDepth: Int { cursor }
    /// 只读辅助：撤销栈中记录的总步数（含已撤销、可重做的步骤）。
    public var recordedStepCount: Int { steps.count }
    /// 只读辅助：可重做的批次数。
    public var redoBatchCount: Int { redoBatches.count }

    /// 记录一次新的用户操作产生的状态。
    /// - Parameters:
    ///   - kind: 操作类型（如 "move"）。
    ///   - mergeKey: 同一合并键的连续操作在 `window` 秒内合并为同一撤销组；nil 不合并。
    ///   - date: 操作时间（测试可注入）。
    ///   - window: 合并时间窗口（秒）。
    public mutating func record(_ newState: State, kind: String, mergeKey: String? = nil, date: Date = Date(), window: TimeInterval = 1.5) {
        // A new edit discards the redo branch (and any redo batches pointing into it).
        if cursor < steps.count {
            steps.removeSubrange(cursor..<steps.count)
        }
        redoBatches.removeAll()

        // Merge candidate: the last applied step belongs to the still-open group with the same key
        // and happened within `window` seconds of the group's latest timestamp.
        let canMerge: Bool = {
            guard cursor > 0,
                  let key = mergeKey,
                  let group = openGroup,
                  group.mergeKey == key,
                  steps[cursor - 1].mergeKey == key,
                  steps[cursor - 1].groupID == group.id else { return false }
            return date.timeIntervalSince(group.lastTimestamp) <= window
        }()

        if canMerge, let group = openGroup {
            let before = steps[cursor - 1].after
            steps.append(Step(
                before: before,
                after: newState,
                kind: kind,
                mergeKey: mergeKey,
                groupID: group.id,
                timestamp: date
            ))
            openGroup = (id: group.id, mergeKey: group.mergeKey, lastTimestamp: date)
            cursor += 1
        } else {
            let groupID = UUID()
            steps.append(Step(
                before: current,
                after: newState,
                kind: kind,
                mergeKey: mergeKey,
                groupID: groupID,
                timestamp: date
            ))
            cursor += 1
            if let key = mergeKey {
                openGroup = (id: groupID, mergeKey: key, lastTimestamp: date)
            } else {
                openGroup = nil
            }
        }

        current = newState
    }

    /// ⌘Z：撤销最近一个合并组，返回撤销后的状态；无可撤销时返回 nil。
    @discardableResult
    public mutating func undoGroup() -> State? {
        guard cursor > 0 else { return nil }
        let groupID = steps[cursor - 1].groupID
        // Walk back to the first step of the trailing run of `groupID`.
        var start = cursor - 1
        while start > 0, steps[start - 1].groupID == groupID {
            start -= 1
        }
        redoBatches.append(start..<cursor)
        cursor = start
        current = (start == 0) ? initial : steps[start - 1].after
        openGroup = nil
        return current
    }

    /// ⌘⌥Z：只撤销最近一步，返回撤销后的状态；无可撤销时返回 nil。
    @discardableResult
    public mutating func undoStep() -> State? {
        guard cursor > 0 else { return nil }
        let idx = cursor - 1
        cursor = idx
        redoBatches.append(idx..<(idx + 1))
        current = steps[idx].before
        openGroup = nil
        return current
    }

    /// ⌘⇧Z：重做，返回重做后的状态；无可重做时返回 nil。
    @discardableResult
    public mutating func redo() -> State? {
        guard let last = redoBatches.last else { return nil }
        // Defensive: a redo batch must start exactly at the cursor and point at recorded steps.
        guard last.lowerBound == cursor,
              last.lowerBound < last.upperBound,
              last.upperBound <= steps.count else {
            redoBatches.removeAll()
            return nil
        }
        redoBatches.removeLast()
        cursor = last.upperBound
        current = steps[cursor - 1].after
        openGroup = nil
        return current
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
