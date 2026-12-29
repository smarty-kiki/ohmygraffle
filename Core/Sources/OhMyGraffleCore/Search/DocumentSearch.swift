import Foundation
import CoreGraphics

/// K4 画布内搜索（按文字找对象）的一条命中结果。
public struct SearchHit: Equatable, Sendable {
    public var objectID: UUID
    public var matchedText: String
    /// true 表示命中连接线的文字标签。
    public var isConnectorLabel: Bool
    /// 画布坐标下的大致区域（用于跳转后居中 / 高亮）。
    public var anchorRect: CGRect

    public init(objectID: UUID, matchedText: String, isConnectorLabel: Bool, anchorRect: CGRect) {
        self.objectID = objectID
        self.matchedText = matchedText
        self.isConnectorLabel = isConnectorLabel
        self.anchorRect = anchorRect
    }
}

public enum DocumentSearch {
    /// 按文字搜索形状文字与连接线标签（不区分大小写、忽略首尾空白）。
    /// 空查询返回空数组。
    public static func search(_ query: String, in document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> [SearchHit] {
        fatalError("TODO: DocumentSearch.search")
    }
}
