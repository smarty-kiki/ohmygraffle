import OhMyGraffleCore

// SwiftUI 也定义了同名的 FillStyle / StrokeStyle / ShadowStyle / LayoutDirection，
// 这里在 App 模块内显式指向 OhMyGraffleCore 的类型，避免歧义。
typealias FillStyle = OhMyGraffleCore.FillStyle
typealias StrokeStyle = OhMyGraffleCore.StrokeStyle
typealias ShadowStyle = OhMyGraffleCore.ShadowStyle
typealias LayoutDirection = OhMyGraffleCore.LayoutDirection
