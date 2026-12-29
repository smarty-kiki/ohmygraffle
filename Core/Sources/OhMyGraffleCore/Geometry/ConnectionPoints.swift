import Foundation
import CoreGraphics

/// D20 【自研新功能】自动排列连接点
///
/// 同一节点某条边上有 ≥2 条连接线时，连接点在该边上自动排布：
/// - 不铺满整条边，而是**尽量靠近该边中间**；
/// - 线与线之间的间距均匀；
/// - 线与边两端可以离得远。
///
/// 返回顺序固定：top/bottom 边按 x 从小到大（左→右），left/right 边按 y 从小到大（上→下）。
public enum ConnectionPointCalculator {

    /// 相邻连接点的首选间距（点）。
    public static let preferredSpacing: CGFloat = 18
    /// 距离边角的最小余量：点太多时会自动压缩间距以保持在该余量内。
    public static let edgeMargin: CGFloat = 12
    /// 间距下限（点太多、边很短时仍保持有意义的间距）。
    public static let minimumSpacing: CGFloat = 4

    /// 计算一条边上 `count` 个连接点的位置。
    public static func anchors(in rect: CGRect, side: PortSide, count: Int) -> [CGPoint] {
        guard count > 0 else { return [] }
        if count == 1 { return [rect.edgeMidpoint(side)] }

        let edgeLength: CGFloat = side.isHorizontalEdge ? rect.width : rect.height
        let available = max(0, edgeLength - 2 * edgeMargin)
        let fitSpacing = available / CGFloat(count - 1)
        let spacing = max(minimumSpacing, min(preferredSpacing, fitSpacing))
        let total = spacing * CGFloat(count - 1)
        let first = -total / 2

        var points: [CGPoint] = []
        points.reserveCapacity(count)
        for i in 0..<count {
            let offset = first + spacing * CGFloat(i)
            switch side {
            case .top:
                points.append(CGPoint(x: rect.midX + offset, y: rect.minY))
            case .bottom:
                points.append(CGPoint(x: rect.midX + offset, y: rect.maxY))
            case .left:
                points.append(CGPoint(x: rect.minX, y: rect.midY + offset))
            case .right:
                points.append(CGPoint(x: rect.maxX, y: rect.midY + offset))
            }
        }
        return points
    }
}
