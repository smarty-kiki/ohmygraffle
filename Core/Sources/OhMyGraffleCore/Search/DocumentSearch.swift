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
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var hits: [SearchHit] = []

        // 1) Shapes (including nested groups), in document order.
        for shape in document.allShapes() {
            if shape.text.range(of: q, options: options) != nil {
                hits.append(SearchHit(
                    objectID: shape.id,
                    matchedText: shape.text,
                    isConnectorLabel: false,
                    anchorRect: shape.frame
                ))
            }
        }

        // 2) Connector labels (each of the three positions independently), in document order.
        let matching = document.allConnectors().filter { connector in
            connector.labels.contains { $0.text.range(of: q, options: options) != nil }
        }
        guard !matching.isEmpty else { return hits }

        let needsResolve = resolved == nil || matching.contains { resolved?[$0.id] == nil }
        let computed: [UUID: ResolvedConnector]? = needsResolve ? ConnectionResolver.resolve(document: document) : nil

        for connector in matching {
            let resolvedConnector = resolved?[connector.id] ?? computed?[connector.id]
            for label in connector.labels where label.text.range(of: q, options: options) != nil {
                let anchor = anchorPoint(for: connector, label: label, resolved: resolvedConnector, in: document)
                let rect = labelAnchorRect(at: anchor, text: label.text, fontSize: CGFloat(label.textStyle.fontSize))
                hits.append(SearchHit(
                    objectID: connector.id,
                    matchedText: label.text,
                    isConnectorLabel: true,
                    anchorRect: rect
                ))
            }
        }

        return hits
    }

    // MARK: - Helpers

    /// Canvas-space anchor point of a connector label (E7 formal position), falling back to the
    /// midpoint between the source/target shape centers when no resolved geometry is available.
    private static func anchorPoint(
        for connector: ConnectorObject,
        label: ConnectorLabel,
        resolved: ResolvedConnector?,
        in document: OmniDocument
    ) -> CGPoint {
        if let resolved = resolved {
            return ConnectionResolver.labelAnchor(for: resolved, position: label.position)
        }
        let source = document.shape(withID: connector.source.objectID)?.frame.center
        let target = document.shape(withID: connector.target.objectID)?.frame.center
        switch (source, target) {
        case let (s?, t?): return CGPoint(x: (s.x + t.x) / 2, y: (s.y + t.y) / 2)
        case let (s?, nil): return s
        case let (nil, t?): return t
        default: return .zero
        }
    }

    /// Estimated bounding rect of a connector label, centered at `anchor`.
    private static func labelAnchorRect(at anchor: CGPoint, text: String, fontSize: CGFloat) -> CGRect {
        let size = max(fontSize, 1)
        let characterCount = CGFloat(max(text.count, 1))
        let estimatedTextWidth = characterCount * size * 0.9 + 16
        let width = max(60, estimatedTextWidth)
        let height = max(16, size * 1.6 + 8)
        return CGRect(x: anchor.x - width / 2, y: anchor.y - height / 2, width: width, height: height)
    }
}
