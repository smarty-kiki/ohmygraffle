import Foundation
import CoreGraphics

public enum LayoutDirection: String, CaseIterable, Sendable {
    case topToBottom
    case leftToRight
}

/// H 类自动布局能力。
public enum LayoutEngine {

    /// H1 一键自动布局（层级 / 树状，类似 Graphviz dot）。
    /// - 使用 `shapeIDs` 范围内的形状及它们之间的连接线（nil = 文档中全部形状）。
    /// - 保持形状尺寸不变，仅移动位置。
    /// - 按边的方向分层（source → target 向下/向右），同层内按顺序排布，层间距 `layerSpacing`，同层间距 `nodeSpacing`。
    public static func hierarchicalLayout(
        document: inout OmniDocument,
        shapeIDs: Set<UUID>? = nil,
        direction: LayoutDirection = .topToBottom,
        layerSpacing: CGFloat = 60,
        nodeSpacing: CGFloat = 40
    ) {
        fatalError("TODO: LayoutEngine.hierarchicalLayout")
    }

    /// H4 思维导图 / 径向布局：`rootID` 居中，其它节点按到根的跳数分环（`ringSpacing`），环内均匀分布。
    public static func radialLayout(
        document: inout OmniDocument,
        rootID: UUID? = nil,
        shapeIDs: Set<UUID>? = nil,
        ringSpacing: CGFloat = 120
    ) {
        fatalError("TODO: LayoutEngine.radialLayout")
    }

    /// H5 自动连线：把选中形状按顺序串成流程（相邻两两创建自动正交连接线），返回新建连接线 id。
    @discardableResult
    public static func autoConnect(
        document: inout OmniDocument,
        shapeIDs: [UUID],
        routing: ConnectorRouting = .orthogonalAuto
    ) -> [UUID] {
        fatalError("TODO: LayoutEngine.autoConnect")
    }

    /// H2 自动正交走线 / 一键整理连线：把指定（或全部）连接线切换为自动优化的正交折线。
    public static func autoRouteAll(document: inout OmniDocument, connectorIDs: Set<UUID>? = nil) {
        fatalError("TODO: LayoutEngine.autoRouteAll")
    }

    /// H3 自动对齐与等距分布（针对选中形状）。
    public static func autoArrange(document: inout OmniDocument, shapeIDs: Set<UUID>) {
        fatalError("TODO: LayoutEngine.autoArrange")
    }
}
