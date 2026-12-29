import Foundation
import CoreGraphics

/// A2 导出 PNG 的选项。
public struct PNGExportOptions: Equatable, Sendable {
    /// A2.1 导出范围：整图按内容裁切 / 仅选中对象。
    public enum Area: Equatable, Sendable {
        case allContent
        case selection(Set<UUID>)
    }

    /// A2.3 背景：默认透明，可选白色。
    public enum Background: Equatable, Sendable {
        case transparent
        case white
    }

    /// A2.1 范围
    public var area: Area
    /// A2.3 背景
    public var background: Background
    /// A2.2 固定 2x（不提供选择）
    public var scale: CGFloat

    public init(area: Area = .allContent, background: Background = .transparent, scale: CGFloat = 2) {
        self.area = area
        self.background = background
        self.scale = scale
    }
}

/// A2 导出 PNG（CoreGraphics + ImageIO，iOS/macOS 通用）。
public enum PNGRenderer {

    /// Render a CGImage (scale = options.scale, fixed 2x by default).
    public static func renderCGImage(document: OmniDocument, options: PNGExportOptions) -> CGImage? {
        fatalError("TODO: PNGRenderer.renderCGImage")
    }

    /// Render PNG bytes.
    public static func renderPNGData(document: OmniDocument, options: PNGExportOptions) -> Data? {
        fatalError("TODO: PNGRenderer.renderPNGData")
    }
}
