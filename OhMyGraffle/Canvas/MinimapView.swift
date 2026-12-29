import SwiftUI
import AppKit
import OhMyGraffleCore

/// B7 小地图 / 缩略导航：显示全图缩略、其它位置与当前视口矩形；点按/拖动可移动视口。
struct MinimapView: View {
    let model: EditorModel

    private let minimapWidth: CGFloat = 132
    private let minimapHeight: CGFloat = 92

    var body: some View {
        let document = model.document
        let visible = model.visibleCanvasRect
        let resolved = model.resolvedConnectors
        let content = DocumentRenderer.contentBounds(document: document, resolved: resolved)
        let world = computeWorld(visible: visible, content: content)

        Canvas { context, size in
            let scale = min(size.width / world.width, size.height / world.height)
            let offsetX = (size.width - world.width * scale) / 2 - world.minX * scale
            let offsetY = (size.height - world.height * scale) / 2 - world.minY * scale
            func map(_ p: CGPoint) -> CGPoint {
                CGPoint(x: offsetX + p.x * scale, y: offsetY + p.y * scale)
            }

            // Connectors
            for r in resolved.values {
                guard let first = r.points.first else { continue }
                var path = Path()
                path.move(to: map(first))
                for p in r.points.dropFirst() { path.addLine(to: map(p)) }
                context.stroke(path, with: .color(Color.gray.opacity(0.75)), lineWidth: 0.6)
            }

            // Shapes
            for shape in document.allShapes() {
                let r = CGRect(
                    x: offsetX + shape.frame.minX * scale,
                    y: offsetY + shape.frame.minY * scale,
                    width: max(1.5, shape.frame.width * scale),
                    height: max(1.5, shape.frame.height * scale)
                )
                let fill = shape.fill.color?.swiftUIColor ?? Color.gray.opacity(0.25)
                let path = Path(roundedRect: r, cornerRadius: 1)
                context.fill(path, with: .color(fill.opacity(0.95)))
                context.stroke(path, with: .color(Color.gray.opacity(0.6)), lineWidth: 0.5)
            }

            // Visible viewport rect
            let vr = CGRect(
                x: offsetX + visible.minX * scale,
                y: offsetY + visible.minY * scale,
                width: max(1, visible.width * scale),
                height: max(1, visible.height * scale)
            )
            context.fill(Path(vr), with: .color(Color.accentColor.opacity(0.12)))
            context.stroke(Path(vr), with: .color(Color.accentColor), lineWidth: 1.5)
        }
        .frame(width: minimapWidth, height: minimapHeight)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let scale = min(minimapWidth / world.width, minimapHeight / world.height)
                    let offsetX = (minimapWidth - world.width * scale) / 2 - world.minX * scale
                    let offsetY = (minimapHeight - world.height * scale) / 2 - world.minY * scale
                    let cx = (value.location.x - offsetX) / scale
                    let cy = (value.location.y - offsetY) / scale
                    model.pan = CGPoint(
                        x: cx - model.viewSize.width / (2 * model.zoom),
                        y: cy - model.viewSize.height / (2 * model.zoom)
                    )
                }
        )
        .accessibilityLabel("小地图")
    }

    private func computeWorld(visible: CGRect, content: CGRect?) -> CGRect {
        var world = visible
        if let content, !content.isNull, !content.isEmpty {
            world = world.union(content)
        }
        if world.width < 1 { world.size.width = 100 }
        if world.height < 1 { world.size.height = 100 }
        return world.expanded(by: max(world.width, world.height) * 0.05 + 30)
    }
}

extension RGBAColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.black
        self.init(
            red: Double(ns.redComponent),
            green: Double(ns.greenComponent),
            blue: Double(ns.blueComponent),
            alpha: Double(ns.alphaComponent)
        )
    }
}
