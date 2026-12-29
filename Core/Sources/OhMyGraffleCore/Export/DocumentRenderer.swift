import Foundation
import CoreGraphics
import CoreText

/// Cross-platform (iOS + macOS) CoreGraphics/CoreText renderer for `OmniDocument`.
/// Used by both the on-screen canvas (app) and the PNG exporter.
public enum DocumentRenderer {

    // MARK: - Bounds

    /// Canvas-coordinate bounds of all renderable content (shapes, connectors, labels, strokes, shadows), or nil when empty.
    public static func contentBounds(document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> CGRect? {
        fatalError("TODO: DocumentRenderer.contentBounds")
    }

    /// Bounds of the given graphic ids. For `area == .selection` export (A2.1).
    public static func bounds(of ids: Set<UUID>, document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> CGRect? {
        fatalError("TODO: DocumentRenderer.bounds(of:document:resolved:)")
    }

    // MARK: - Drawing

    /// Draw the whole document into `context` in **canvas coordinates**.
    /// The caller sets up the CTM (translation / scale) before calling.
    /// Order: leaf layers in document order; inside a layer, graphics in array order (later = on top).
    public static func draw(document: OmniDocument, in context: CGContext, resolved: [UUID: ResolvedConnector]? = nil) {
        fatalError("TODO: DocumentRenderer.draw")
    }

    /// Draw one shape (rectangle / roundedRectangle / diamond / textBlock / swimlane / image) with fill, stroke,
    /// corner radius, opacity, shadow, and its text.
    public static func drawShape(_ shape: ShapeObject, in context: CGContext) {
        fatalError("TODO: DocumentRenderer.drawShape")
    }

    /// Draw one connector polyline: stroke (dash, corner radius, opacity), start/end arrows (none / filled),
    /// and its label if present (at one of the three formal anchor positions, E7).
    public static func drawConnector(_ connector: ConnectorObject, resolved: ResolvedConnector, in context: CGContext) {
        fatalError("TODO: DocumentRenderer.drawConnector")
    }

    /// Draw a connector label centered on `anchor` with a solid background plate for legibility.
    public static func drawConnectorLabel(_ label: ConnectorLabel, anchor: CGPoint, in context: CGContext) {
        fatalError("TODO: DocumentRenderer.drawConnectorLabel")
    }

    /// Draw wrapped/centered/vertically-aligned text inside `rect`.
    public static func drawText(_ text: String, style: TextStyle, in rect: CGRect, in context: CGContext) {
        fatalError("TODO: DocumentRenderer.drawText")
    }

    // MARK: - Measurement

    /// Measure text size. When `maxWidth` is non-nil, text wraps within that width.
    public static func textSize(for text: String, style: TextStyle, maxWidth: CGFloat? = nil) -> CGSize {
        fatalError("TODO: DocumentRenderer.textSize")
    }

    /// Bounding rect of a connector label centered on `anchor` (used for hit-testing & bounds).
    public static func labelBounds(for label: ConnectorLabel, anchor: CGPoint) -> CGRect {
        fatalError("TODO: DocumentRenderer.labelBounds")
    }
}

/// App-side helper: resolve `CTFont` for a `TextStyle` (font name + bold/italic traits).
public extension TextStyle {
    var ctFont: CTFont {
        DocumentRenderer.font(for: self)
    }
}

public extension DocumentRenderer {
    static func font(for style: TextStyle) -> CTFont {
        fatalError("TODO: DocumentRenderer.font(for:)")
    }
}
