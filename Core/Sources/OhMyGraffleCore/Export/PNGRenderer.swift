import Foundation
import CoreGraphics
import ImageIO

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
        // Resolve connectors once; the same map is used for bounds and drawing.
        let resolved = ConnectionResolver.resolve(document: document)

        let rawBounds: CGRect?
        switch options.area {
        case .allContent:
            rawBounds = DocumentRenderer.contentBounds(document: document, resolved: resolved)
        case .selection(let ids):
            rawBounds = DocumentRenderer.bounds(of: ids, document: document, resolved: resolved)
        }
        guard let raw = rawBounds else { return nil }
        let bounds = raw.standardized
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return nil }

        let scale = options.scale.isFinite && options.scale > 0 ? options.scale : 2
        let scaledWidth = bounds.width * scale
        let scaledHeight = bounds.height * scale
        guard scaledWidth.isFinite, scaledHeight.isFinite else { return nil }
        let pixelWidth = max(1, Int(ceil(scaledWidth)))
        let pixelHeight = max(1, Int(ceil(scaledHeight)))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // A2.3: transparent by default; optionally white.
        context.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        switch options.background {
        case .transparent:
            break
        case .white:
            context.setFillColor(RGBAColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        }

        // Map canvas coordinates (y-down, origin top-left) onto the bitmap:
        // bitmap contexts are y-up, so flip y and scale, then shift the content bounds to the origin.
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)

        context.setShouldAntialias(true)
        context.interpolationQuality = .high

        switch options.area {
        case .allContent:
            DocumentRenderer.draw(document: document, in: context, resolved: resolved)
        case .selection(let ids):
            DocumentRenderer.draw(document: document, in: context, resolved: resolved, includingOnly: ids)
        }

        return context.makeImage()
    }

    /// Render PNG bytes.
    public static func renderPNGData(document: OmniDocument, options: PNGExportOptions) -> Data? {
        guard let image = renderCGImage(document: document, options: options) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
