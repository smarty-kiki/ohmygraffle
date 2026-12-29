import Foundation
import CoreGraphics

// MARK: - Color

public struct RGBAColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(white: Double, alpha: Double = 1) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1)
    public static let clear = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0)

    public func withAlpha(_ value: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: value)
    }

    public var cgColor: CGColor {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)])
            ?? CGColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}

// MARK: - Fill / Stroke / Shadow

public enum FillStyle: Codable, Equatable, Sendable {
    case none
    case solid(RGBAColor)

    public var color: RGBAColor? {
        switch self {
        case .none: return nil
        case .solid(let color): return color
        }
    }
}

public struct StrokeStyle: Codable, Equatable, Sendable {
    public var color: RGBAColor
    public var width: Double
    /// Dash pattern in points. Empty = solid line.
    public var dash: [Double]
    /// Corner radius used when rendering polyline corners (connectors).
    public var cornerRadius: Double

    public init(color: RGBAColor = RGBAColor(red: 0.24, green: 0.24, blue: 0.26), width: Double = 1.5, dash: [Double] = [], cornerRadius: Double = 0) {
        self.color = color
        self.width = width
        self.dash = dash
        self.cornerRadius = cornerRadius
    }
}

public struct ShadowStyle: Codable, Equatable, Sendable {
    public var color: RGBAColor
    public var blur: Double
    public var offsetX: Double
    public var offsetY: Double

    public init(color: RGBAColor = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.25), blur: Double = 6, offsetX: Double = 0, offsetY: Double = 2) {
        self.color = color
        self.blur = blur
        self.offsetX = offsetX
        self.offsetY = offsetY
    }
}

// MARK: - Text

public enum TextHorizontalAlignment: String, Codable, Equatable, CaseIterable, Sendable {
    case left, center, right
}

public enum TextVerticalAlignment: String, Codable, Equatable, CaseIterable, Sendable {
    case top, middle, bottom
}

public struct TextStyle: Codable, Equatable, Sendable {
    /// PostScript font name, e.g. "PingFangSC-Regular", "PingFangSC-Semibold".
    public var fontName: String
    public var fontSize: Double
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderlined: Bool
    public var color: RGBAColor
    public var horizontalAlignment: TextHorizontalAlignment
    public var verticalAlignment: TextVerticalAlignment

    public init(
        fontName: String = "PingFangSC-Regular",
        fontSize: Double = 14,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderlined: Bool = false,
        color: RGBAColor = RGBAColor(red: 0.12, green: 0.12, blue: 0.14),
        horizontalAlignment: TextHorizontalAlignment = .center,
        verticalAlignment: TextVerticalAlignment = .middle
    ) {
        self.fontName = fontName
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderlined = isUnderlined
        self.color = color
        self.horizontalAlignment = horizontalAlignment
        self.verticalAlignment = verticalAlignment
    }

    public static let defaultShapeText = TextStyle()
    public static let defaultTextBlock = TextStyle(
        fontName: "PingFangSC-Regular",
        fontSize: 14,
        horizontalAlignment: .left,
        verticalAlignment: .top
    )
    public static let defaultConnectorLabel = TextStyle(
        fontName: "PingFangSC-Regular",
        fontSize: 12,
        horizontalAlignment: .center,
        verticalAlignment: .middle
    )

    /// A small curated set of fonts offered by the text inspector (J3).
    public static let availableFonts: [(displayName: String, fontName: String)] = [
        ("苹方", "PingFangSC-Regular"),
        ("苹方 中等", "PingFangSC-Medium"),
        ("苹方 粗体", "PingFangSC-Semibold"),
        ("Helvetica Neue", "HelveticaNeue"),
        ("Times New Roman", "TimesNewRomanPSMT"),
        ("Courier New", "CourierNewPSMT")
    ]
}
