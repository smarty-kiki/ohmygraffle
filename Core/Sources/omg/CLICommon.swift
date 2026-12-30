import Foundation
import CoreGraphics
import OhMyGraffleCore

// MARK: - Errors & JSON output

struct CLIError: Error {
    let code: String
    let message: String
    let exitCode: Int32
    let holder: FileEditLockHolder?

    init(code: String, message: String, exitCode: Int32 = 1, holder: FileEditLockHolder? = nil) {
        self.code = code
        self.message = message
        self.exitCode = exitCode
        self.holder = holder
    }

    static func fromLockError(_ error: FileEditLockError) -> CLIError {
        switch error {
        case .locked(let holder):
            let code: String
            switch holder?.holderType {
            case .app: code = "LOCKED_BY_CLIENT"
            case .cli: code = "LOCKED_BY_CLI"
            case .none: code = "LOCKED_BY_OTHER"
            }
            return CLIError(
                code: code,
                message: error.errorDescription ?? "文件正被其他进程打开，CLI 只能读取",
                exitCode: 3,
                holder: holder
            )
        case .fileSystem(let message):
            return CLIError(code: "LOCK_ERROR", message: message, exitCode: 2)
        }
    }
}

typealias JSONDict = [String: Any]

func holderDict(_ holder: FileEditLockHolder) -> JSONDict {
    [
        "type": holder.holderType.rawValue,
        "pid": Int(holder.pid),
        "processName": holder.processName,
        "command": holder.command,
        "acquiredAt": holder.acquiredAt,
        "token": holder.token
    ]
}

func errorDict(_ error: CLIError) -> JSONDict {
    var dict: JSONDict = ["code": error.code, "message": error.message]
    if let holder = error.holder {
        dict["holder"] = holderDict(holder)
    }
    return dict
}

func jsonData(_ object: Any) -> Data? {
    guard JSONSerialization.isValidJSONObject(object) else { return nil }
    return try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
}

func printJSON(_ object: Any) throws {
    guard let data = jsonData(object) else {
        throw CLIError(code: "ENCODE_ERROR", message: "无法生成 JSON 输出", exitCode: 2)
    }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

func printHuman(_ text: String) {
    FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

func printError(_ error: CLIError, jsonMode: Bool) {
    if jsonMode, let data = jsonData(["ok": false, "error": errorDict(error)]) {
        FileHandle.standardError.write(data)
        FileHandle.standardError.write(Data("\n".utf8))
    } else {
        FileHandle.standardError.write(Data(("error: \(error.message)\n").utf8))
    }
}

// MARK: - Argument parsing

struct Arguments {
    let raw: [String]
    var command: String = ""
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    private static let booleanFlags: Set<String> = ["json", "help", "version", "pretty"]

    init(_ args: [String]) throws {
        raw = args
        var i = 0
        while i < args.count {
            let token = args[i]
            if token == "-h" { flags.insert("help"); i += 1; continue }
            if token == "-o" {
                guard i + 1 < args.count else { throw CLIError(code: "USAGE", message: "-o 需要一个值") }
                options["output"] = args[i + 1]
                i += 2
                continue
            }
            if token.hasPrefix("--") {
                let body = String(token.dropFirst(2))
                if let eq = body.firstIndex(of: "=") {
                    let key = String(body[..<eq])
                    let value = String(body[body.index(after: eq)...])
                    if Self.booleanFlags.contains(key) {
                        if value == "true" || value == "1" { flags.insert(key) }
                    } else {
                        options[key] = value
                    }
                    i += 1
                    continue
                }
                if Self.booleanFlags.contains(body) {
                    flags.insert(body)
                    i += 1
                    continue
                }
                guard i + 1 < args.count else { throw CLIError(code: "USAGE", message: "--\(body) 需要一个值") }
                options[body] = args[i + 1]
                i += 2
                continue
            }
            if token.hasPrefix("-") && token != "-" {
                throw CLIError(code: "USAGE", message: "未知参数：\(token)")
            }
            if command.isEmpty {
                command = token
            } else {
                positional.append(token)
            }
            i += 1
        }
    }

    var jsonMode: Bool { flags.contains("json") }
    var helpMode: Bool { flags.contains("help") }

    func option(_ key: String) -> String? { options[key] }
    func flag(_ key: String) -> Bool { flags.contains(key) }

    func requirePositional(_ index: Int, name: String) throws -> String {
        guard index < positional.count else {
            throw CLIError(code: "USAGE", message: "缺少参数：\(name)")
        }
        return positional[index]
    }

    func requireOption(_ key: String) throws -> String {
        guard let value = options[key], !value.isEmpty else {
            throw CLIError(code: "USAGE", message: "缺少选项：--\(key)")
        }
        return value
    }
}

// MARK: - JSON value helpers

func requireDict(_ value: Any?, _ context: String) throws -> JSONDict {
    guard let dict = value as? JSONDict else {
        throw CLIError(code: "INVALID_JSON", message: "\(context) 必须是 JSON 对象")
    }
    return dict
}

func optString(_ dict: JSONDict, _ key: String) throws -> String? {
    guard let value = dict[key], !(value is NSNull) else { return nil }
    guard let string = value as? String else {
        throw CLIError(code: "INVALID_JSON", message: "\(key) 必须是字符串")
    }
    return string
}

func optDouble(_ dict: JSONDict, _ key: String) throws -> Double? {
    guard let value = dict[key], !(value is NSNull) else { return nil }
    if let double = value as? Double { return double }
    if let int = value as? Int { return Double(int) }
    if let number = value as? NSNumber { return number.doubleValue }
    throw CLIError(code: "INVALID_JSON", message: "\(key) 必须是数字")
}

func optBool(_ dict: JSONDict, _ key: String) throws -> Bool? {
    guard let value = dict[key], !(value is NSNull) else { return nil }
    if let bool = value as? Bool { return bool }
    if let number = value as? NSNumber { return number.boolValue }
    throw CLIError(code: "INVALID_JSON", message: "\(key) 必须是布尔值")
}

func optStringArray(_ dict: JSONDict, _ key: String) throws -> [String]? {
    guard let value = dict[key], !(value is NSNull) else { return nil }
    guard let array = value as? [Any] else {
        throw CLIError(code: "INVALID_JSON", message: "\(key) 必须是字符串数组")
    }
    return try array.enumerated().map { idx, item in
        guard let string = item as? String else {
            throw CLIError(code: "INVALID_JSON", message: "\(key)[\(idx)] 必须是字符串")
        }
        return string
    }
}

func optDict(_ dict: JSONDict, _ key: String) throws -> JSONDict? {
    guard let value = dict[key], !(value is NSNull) else { return nil }
    return try requireDict(value, key)
}

func hasKey(_ dict: JSONDict, _ key: String) -> Bool {
    guard let value = dict[key] else { return false }
    return !(value is NSNull)
}

func loadJSON(path: String) throws -> Any {
    let data: Data
    if path == "-" {
        data = FileHandle.standardInput.readDataToEndOfFile()
    } else {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CLIError(code: "FILE_NOT_FOUND", message: "JSON 文件不存在：\(path)", exitCode: 4)
        }
        do { data = try Data(contentsOf: url) } catch {
            throw CLIError(code: "FILE_READ_ERROR", message: "无法读取 \(path)：\(error.localizedDescription)", exitCode: 2)
        }
    }
    do {
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    } catch {
        throw CLIError(code: "INVALID_JSON", message: "JSON 解析失败：\(error.localizedDescription)")
    }
}

// MARK: - Document I/O & lock helpers

func fileURL(_ path: String) -> URL {
    URL(fileURLWithPath: path).standardizedFileURL
}

func loadDocument(from url: URL) throws -> (document: OmniDocument, data: Data) {
    guard FileManager.default.fileExists(atPath: url.path) else {
        throw CLIError(code: "FILE_NOT_FOUND", message: "文件不存在：\(url.path)", exitCode: 4)
    }
    let data: Data
    do { data = try Data(contentsOf: url) } catch {
        throw CLIError(code: "FILE_READ_ERROR", message: "无法读取文件：\(error.localizedDescription)", exitCode: 2)
    }
    do {
        return (try OmnidraftFile.decode(data), data)
    } catch {
        throw CLIError(code: "DECODE_ERROR", message: "无法解析 .graffle：\(error.localizedDescription)", exitCode: 2)
    }
}

func acquireCLILock(for url: URL, command: String) throws -> FileEditLock {
    let holder = FileEditLockHolder(holderType: .cli, processName: "omg", command: command)
    do {
        return try FileEditLock.acquire(for: url, holder: holder)
    } catch let error as FileEditLockError {
        throw CLIError.fromLockError(error)
    } catch {
        throw CLIError(code: "LOCK_ERROR", message: error.localizedDescription, exitCode: 2)
    }
}

func writeDocumentAtomically(_ document: OmniDocument, to url: URL) throws {
    let data: Data
    do { data = try OmnidraftFile.encode(document) } catch {
        throw CLIError(code: "ENCODE_ERROR", message: "无法写入 .graffle：\(error.localizedDescription)", exitCode: 2)
    }
    do {
        try AtomicFileWriter.write(data, to: url)
    } catch {
        throw CLIError(code: "WRITE_ERROR", message: error.localizedDescription, exitCode: 2)
    }
}

func withExclusiveEdit<T>(for url: URL, command: String, _ body: (FileEditLock) throws -> T) throws -> T {
    let lock = try acquireCLILock(for: url, command: command)
    defer { lock.release() }
    return try body(lock)
}

// MARK: - Colors & styles

func parseColor(_ raw: String, context: String = "颜色") throws -> RGBAColor {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let named: [String: RGBAColor] = [
        "black": RGBAColor(red: 0, green: 0, blue: 0),
        "white": RGBAColor(red: 1, green: 1, blue: 1),
        "red": RGBAColor(red: 0.9, green: 0.25, blue: 0.25),
        "orange": RGBAColor(red: 0.96, green: 0.55, blue: 0.2),
        "yellow": RGBAColor(red: 0.98, green: 0.82, blue: 0.25),
        "green": RGBAColor(red: 0.3, green: 0.7, blue: 0.35),
        "blue": RGBAColor(red: 0.2, green: 0.6, blue: 0.85),
        "purple": RGBAColor(red: 0.6, green: 0.4, blue: 0.85),
        "gray": RGBAColor(red: 0.5, green: 0.5, blue: 0.52),
        "grey": RGBAColor(red: 0.5, green: 0.5, blue: 0.52),
        "transparent": .clear,
        "clear": .clear
    ]
    if let color = named[s] { return color }
    if s.hasPrefix("#") { s.removeFirst() }
    if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
    guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else {
        throw CLIError(code: "INVALID_COLOR", message: "无法识别\(context)：\(raw)")
    }
    let r, g, b, a: Double
    if s.count == 8 {
        r = Double((value >> 24) & 0xFF) / 255
        g = Double((value >> 16) & 0xFF) / 255
        b = Double((value >> 8) & 0xFF) / 255
        a = Double(value & 0xFF) / 255
    } else {
        r = Double((value >> 16) & 0xFF) / 255
        g = Double((value >> 8) & 0xFF) / 255
        b = Double(value & 0xFF) / 255
        a = 1
    }
    return RGBAColor(red: r, green: g, blue: b, alpha: a)
}

func isNoneColor(_ raw: String) -> Bool {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return s == "none" || s == "no" || s == "无" || s == "无填充" || s == "transparent"
}

func hexColor(_ color: RGBAColor) -> String {
    func c(_ v: Double) -> Int { max(0, min(255, Int((v * 255).rounded()))) }
    if color.alpha >= 0.999 {
        return String(format: "#%02X%02X%02X", c(color.red), c(color.green), c(color.blue))
    }
    return String(format: "#%02X%02X%02X%02X", c(color.red), c(color.green), c(color.blue), c(color.alpha))
}

func dashPattern(_ raw: String) throws -> [Double] {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "solid", "none", "": return []
    case "dash", "dashed": return [6, 4]
    case "dot", "dotted": return [1.5, 3]
    default:
        throw CLIError(code: "INVALID_STYLE", message: "未知线型：\(raw)（可用 solid / dash / dot）")
    }
}

struct NodePreset {
    let fill: FillStyle
    let stroke: StrokeStyle?
    let textColor: RGBAColor
}

func lookupPreset(_ raw: String) throws -> NodePreset {
    let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let presets: [String: NodePreset] = [
        "默认": NodePreset(fill: .solid(.white), stroke: StrokeStyle(), textColor: RGBAColor(red: 0.12, green: 0.12, blue: 0.14)),
        "default": NodePreset(fill: .solid(.white), stroke: StrokeStyle(), textColor: RGBAColor(red: 0.12, green: 0.12, blue: 0.14)),
        "浅蓝": NodePreset(fill: .solid(RGBAColor(red: 0.87, green: 0.93, blue: 1.0)), stroke: StrokeStyle(color: RGBAColor(red: 0.2, green: 0.45, blue: 0.8)), textColor: RGBAColor(red: 0.07, green: 0.2, blue: 0.42)),
        "blue": NodePreset(fill: .solid(RGBAColor(red: 0.87, green: 0.93, blue: 1.0)), stroke: StrokeStyle(color: RGBAColor(red: 0.2, green: 0.45, blue: 0.8)), textColor: RGBAColor(red: 0.07, green: 0.2, blue: 0.42)),
        "浅绿": NodePreset(fill: .solid(RGBAColor(red: 0.86, green: 0.96, blue: 0.87)), stroke: StrokeStyle(color: RGBAColor(red: 0.25, green: 0.6, blue: 0.35)), textColor: RGBAColor(red: 0.1, green: 0.3, blue: 0.15)),
        "green": NodePreset(fill: .solid(RGBAColor(red: 0.86, green: 0.96, blue: 0.87)), stroke: StrokeStyle(color: RGBAColor(red: 0.25, green: 0.6, blue: 0.35)), textColor: RGBAColor(red: 0.1, green: 0.3, blue: 0.15)),
        "浅橙": NodePreset(fill: .solid(RGBAColor(red: 1.0, green: 0.92, blue: 0.8)), stroke: StrokeStyle(color: RGBAColor(red: 0.85, green: 0.55, blue: 0.15)), textColor: RGBAColor(red: 0.4, green: 0.24, blue: 0.04)),
        "orange": NodePreset(fill: .solid(RGBAColor(red: 1.0, green: 0.92, blue: 0.8)), stroke: StrokeStyle(color: RGBAColor(red: 0.85, green: 0.55, blue: 0.15)), textColor: RGBAColor(red: 0.4, green: 0.24, blue: 0.04)),
        "浅紫": NodePreset(fill: .solid(RGBAColor(red: 0.92, green: 0.88, blue: 1.0)), stroke: StrokeStyle(color: RGBAColor(red: 0.5, green: 0.35, blue: 0.8)), textColor: RGBAColor(red: 0.25, green: 0.15, blue: 0.45)),
        "purple": NodePreset(fill: .solid(RGBAColor(red: 0.92, green: 0.88, blue: 1.0)), stroke: StrokeStyle(color: RGBAColor(red: 0.5, green: 0.35, blue: 0.8)), textColor: RGBAColor(red: 0.25, green: 0.15, blue: 0.45)),
        "浅红": NodePreset(fill: .solid(RGBAColor(red: 1.0, green: 0.89, blue: 0.89)), stroke: StrokeStyle(color: RGBAColor(red: 0.8, green: 0.3, blue: 0.3)), textColor: RGBAColor(red: 0.42, green: 0.1, blue: 0.1)),
        "red": NodePreset(fill: .solid(RGBAColor(red: 1.0, green: 0.89, blue: 0.89)), stroke: StrokeStyle(color: RGBAColor(red: 0.8, green: 0.3, blue: 0.3)), textColor: RGBAColor(red: 0.42, green: 0.1, blue: 0.1)),
        "深灰": NodePreset(fill: .solid(RGBAColor(red: 0.2, green: 0.2, blue: 0.22)), stroke: StrokeStyle(color: RGBAColor(red: 0.1, green: 0.1, blue: 0.12)), textColor: .white),
        "dark": NodePreset(fill: .solid(RGBAColor(red: 0.2, green: 0.2, blue: 0.22)), stroke: StrokeStyle(color: RGBAColor(red: 0.1, green: 0.1, blue: 0.12)), textColor: .white),
        "无填充": NodePreset(fill: .none, stroke: StrokeStyle(color: RGBAColor(red: 0.24, green: 0.24, blue: 0.26), width: 1.5), textColor: RGBAColor(red: 0.12, green: 0.12, blue: 0.14)),
        "none": NodePreset(fill: .none, stroke: StrokeStyle(color: RGBAColor(red: 0.24, green: 0.24, blue: 0.26), width: 1.5), textColor: RGBAColor(red: 0.12, green: 0.12, blue: 0.14))
    ]
    guard let preset = presets[key] else {
        throw CLIError(code: "INVALID_STYLE", message: "未知样式预设：\(raw)")
    }
    return preset
}

// MARK: - Shape / connector field builders

func parseShapeKind(_ raw: String?) throws -> ShapeKind {
    guard let raw else { return .rectangle }
    let key = raw.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
    switch key {
    case "rectangle", "rect": return .rectangle
    case "roundedrectangle", "rounded", "roundrect": return .roundedRectangle
    case "diamond": return .diamond
    case "text", "textblock", "textbox": return .textBlock
    case "swimlanehorizontal", "swimlaneh", "horizontal", "hswimlane": return .swimlane(.horizontal)
    case "swimlanevertical", "swimlanev", "vertical", "vswimlane", "swimlane": return .swimlane(.vertical)
    default:
        throw CLIError(code: "INVALID_SHAPE", message: "不支持的形状种类：\(raw)")
    }
}

func shapeKindString(_ kind: ShapeKind) -> String {
    switch kind {
    case .rectangle: return "rectangle"
    case .roundedRectangle: return "roundedRectangle"
    case .diamond: return "diamond"
    case .textBlock: return "textBlock"
    case .swimlane(.horizontal): return "swimlaneHorizontal"
    case .swimlane(.vertical): return "swimlaneVertical"
    case .image: return "image"
    }
}

func defaultSize(for kind: ShapeKind) -> CGSize {
    switch kind {
    case .diamond: return CGSize(width: 140, height: 80)
    case .textBlock: return CGSize(width: 160, height: 48)
    case .swimlane: return CGSize(width: 280, height: 180)
    case .image: return CGSize(width: 160, height: 120)
    case .rectangle, .roundedRectangle: return CGSize(width: 140, height: 64)
    }
}

func parseSide(_ raw: String) throws -> PortSide {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "top", "up": return .top
    case "right": return .right
    case "bottom", "down": return .bottom
    case "left": return .left
    default:
        throw CLIError(code: "INVALID_SIDE", message: "未知连接边：\(raw)（可用 top / right / bottom / left）")
    }
}

func parseArrow(_ raw: String) throws -> ArrowStyle {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "none", "no", "false", "无": return .none
    case "filled", "arrow", "true", "实心", "实心箭头": return .filled
    default:
        throw CLIError(code: "INVALID_STYLE", message: "未知箭头样式：\(raw)（可用 none / filled）")
    }
}

func parseHorizontalAlignment(_ raw: String) throws -> TextHorizontalAlignment {
    switch raw.lowercased() {
    case "left", "start": return .left
    case "center", "centre", "middle": return .center
    case "right", "end": return .right
    default: throw CLIError(code: "INVALID_STYLE", message: "未知水平对齐：\(raw)")
    }
}

func parseVerticalAlignment(_ raw: String) throws -> TextVerticalAlignment {
    switch raw.lowercased() {
    case "top", "start": return .top
    case "middle", "center", "centre": return .middle
    case "bottom", "end": return .bottom
    default: throw CLIError(code: "INVALID_STYLE", message: "未知垂直对齐：\(raw)")
    }
}

/// Apply style/text/frame fields shared by `build` nodes and `patch` updateShape/addShape.
func applyShapeFields(_ fields: JSONDict, to shape: inout ShapeObject) throws {
    if let presetName = try optString(fields, "preset") ?? optString(fields, "style") {
        let preset = try lookupPreset(presetName)
        shape.fill = preset.fill
        shape.stroke = preset.stroke
        shape.textStyle.color = preset.textColor
    }
    if let fillRaw = try optString(fields, "fill") {
        shape.fill = isNoneColor(fillRaw) ? .none : .solid(try parseColor(fillRaw, context: "填充色"))
    }
    if let strokeRaw = try optString(fields, "stroke") {
        if isNoneColor(strokeRaw) {
            shape.stroke = nil
        } else {
            var stroke = shape.stroke ?? StrokeStyle()
            stroke.color = try parseColor(strokeRaw, context: "描边色")
            shape.stroke = stroke
        }
    }
    if let width = try optDouble(fields, "strokeWidth") {
        var stroke = shape.stroke ?? StrokeStyle()
        stroke.width = max(0, width)
        shape.stroke = stroke
    }
    if let dashRaw = try optString(fields, "strokeDash") {
        var stroke = shape.stroke ?? StrokeStyle()
        stroke.dash = try dashPattern(dashRaw)
        shape.stroke = stroke
    }
    if let textColorRaw = try optString(fields, "textColor") {
        shape.textStyle.color = try parseColor(textColorRaw, context: "文字颜色")
    }
    if let fontSize = try optDouble(fields, "fontSize") {
        shape.textStyle.fontSize = min(200, max(6, fontSize))
    }
    if let fontName = try optString(fields, "fontName") {
        shape.textStyle.fontName = fontName
    }
    if let bold = try optBool(fields, "bold") {
        shape.textStyle.isBold = bold
        if shape.textStyle.fontName.hasPrefix("PingFangSC") {
            shape.textStyle.fontName = bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        }
    }
    if let italic = try optBool(fields, "italic") { shape.textStyle.isItalic = italic }
    if let underline = try optBool(fields, "underline") { shape.textStyle.isUnderlined = underline }
    if let h = try optString(fields, "horizontalAlignment") {
        shape.textStyle.horizontalAlignment = try parseHorizontalAlignment(h)
    }
    if let v = try optString(fields, "verticalAlignment") {
        shape.textStyle.verticalAlignment = try parseVerticalAlignment(v)
    }
    if let radius = try optDouble(fields, "cornerRadius") {
        shape.cornerRadius = max(0, radius)
    }
    if let opacity = try optDouble(fields, "opacity") {
        shape.opacity = min(1, max(0, opacity))
    }
    if let shadow = try optBool(fields, "shadow") {
        if shadow {
            shape.shadow = shape.shadow ?? ShadowStyle()
        } else {
            shape.shadow = nil
        }
    }
    if let blur = try optDouble(fields, "shadowBlur") {
        var shadow = shape.shadow ?? ShadowStyle()
        shadow.blur = max(0, blur)
        shape.shadow = shadow
    }
    if let text = try optString(fields, "text") {
        shape.text = text
    }
    var frame = shape.frame
    if let x = try optDouble(fields, "x") { frame.origin.x = CGFloat(x) }
    if let y = try optDouble(fields, "y") { frame.origin.y = CGFloat(y) }
    if let w = try optDouble(fields, "width") { frame.size.width = CGFloat(max(4, w)) }
    if let h = try optDouble(fields, "height") { frame.size.height = CGFloat(max(4, h)) }
    shape.frame = frame
}

func makeShape(from fields: JSONDict, seedOrigin: CGPoint) throws -> ShapeObject {
    let kind = try parseShapeKind(try optString(fields, "kind"))
    let size = defaultSize(for: kind)
    let x = try optDouble(fields, "x").map { CGFloat($0) } ?? seedOrigin.x
    let y = try optDouble(fields, "y").map { CGFloat($0) } ?? seedOrigin.y
    let w = try optDouble(fields, "width").map { CGFloat(max(4, $0)) } ?? size.width
    let h = try optDouble(fields, "height").map { CGFloat(max(4, $0)) } ?? size.height
    var shape = ShapeObject.makeDefault(kind: kind, frame: CGRect(x: x, y: y, width: w, height: h))
    shape.text = ""
    try applyShapeFields(fields, to: &shape)
    return shape
}

func parseLabelText(_ value: Any?) throws -> String? {
    guard let value, !(value is NSNull) else { return nil }
    guard let string = value as? String else {
        throw CLIError(code: "INVALID_JSON", message: "labels 的值必须是字符串")
    }
    return string
}

/// Apply style/labels/routing fields shared by `build` edges and `patch` connector updates.
func applyConnectorFields(_ fields: JSONDict, to connector: inout ConnectorObject) throws {
    if let label = try optString(fields, "label") {
        if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            connector.setLabel(nil, at: .middle)
        } else {
            connector.setLabel(ConnectorLabel(text: label, position: .middle), at: .middle)
        }
    }
    if let labels = try optDict(fields, "labels") {
        for position in ConnectorLabelPosition.orderedCases {
            let key = position.rawValue
            guard hasKey(labels, key) else { continue }
            let raw = try parseLabelText(labels[key])
            let text: String = raw ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                connector.setLabel(nil, at: position)
            } else {
                connector.setLabel(ConnectorLabel(text: text, position: position), at: position)
            }
        }
    }
    if let routingRaw = try optString(fields, "routing") {
        switch routingRaw.lowercased() {
        case "auto", "orthogonalauto", "automatic":
            connector.routing = .orthogonalAuto
        case "manual", "orthogonalmanual":
            connector.routing = .orthogonalManual(waypoints: connector.routing.waypoints)
        default:
            throw CLIError(code: "INVALID_STYLE", message: "未知走线方式：\(routingRaw)（可用 auto / manual）")
        }
    }
    if let rawWaypoints = fields["waypoints"], !(rawWaypoints is NSNull) {
        guard let array = rawWaypoints as? [Any] else {
            throw CLIError(code: "INVALID_JSON", message: "waypoints 必须是 [{x,y}] 数组")
        }
        var points: [CGPoint] = []
        for (idx, item) in array.enumerated() {
            let d = try requireDict(item, "waypoints[\(idx)]")
            guard let x = try optDouble(d, "x"), let y = try optDouble(d, "y") else {
                throw CLIError(code: "INVALID_JSON", message: "waypoints[\(idx)] 需要 x 和 y")
            }
            points.append(CGPoint(x: x, y: y))
        }
        connector.routing = .orthogonalManual(waypoints: points)
    }
    if let sideRaw = try optString(fields, "sourceSide") ?? optString(fields, "fromSide") {
        connector.source.side = try parseSide(sideRaw)
    }
    if let sideRaw = try optString(fields, "targetSide") ?? optString(fields, "toSide") {
        connector.target.side = try parseSide(sideRaw)
    }
    if let arrowRaw = try optString(fields, "startArrow") {
        connector.style.startArrow = try parseArrow(arrowRaw)
    }
    if let arrowRaw = try optString(fields, "endArrow") {
        connector.style.endArrow = try parseArrow(arrowRaw)
    }
    if let colorRaw = try optString(fields, "color") {
        connector.style.stroke.color = try parseColor(colorRaw, context: "线条颜色")
    }
    if let width = try optDouble(fields, "width") {
        connector.style.stroke.width = max(0.5, width)
    }
    if let width = try optDouble(fields, "strokeWidth") {
        connector.style.stroke.width = max(0.5, width)
    }
    if let dashRaw = try optString(fields, "dash") ?? optString(fields, "strokeDash") {
        connector.style.stroke.dash = try dashPattern(dashRaw)
    }
    if let radius = try optDouble(fields, "cornerRadius") {
        connector.style.stroke.cornerRadius = max(0, radius)
    }
    if let opacity = try optDouble(fields, "opacity") {
        connector.style.opacity = min(1, max(0, opacity))
    }
}

func styleDict(for shape: ShapeObject) -> JSONDict {
    let text: JSONDict = [
        "fontName": shape.textStyle.fontName,
        "fontSize": shape.textStyle.fontSize,
        "bold": shape.textStyle.isBold,
        "italic": shape.textStyle.isItalic,
        "underline": shape.textStyle.isUnderlined,
        "color": hexColor(shape.textStyle.color),
        "horizontalAlignment": shape.textStyle.horizontalAlignment.rawValue,
        "verticalAlignment": shape.textStyle.verticalAlignment.rawValue
    ]
    var strokeValue: Any = NSNull()
    if let stroke = shape.stroke {
        strokeValue = [
            "color": hexColor(stroke.color),
            "width": stroke.width,
            "dash": stroke.dash
        ] as JSONDict
    }
    var fillValue: Any = "none"
    if let color = shape.fill.color { fillValue = hexColor(color) }
    let shadow: Any = shape.shadow != nil ? [
        "blur": shape.shadow?.blur ?? 0
    ] as JSONDict : NSNull()
    return [
        "fill": fillValue,
        "stroke": strokeValue,
        "shadow": shadow,
        "opacity": shape.opacity,
        "cornerRadius": shape.cornerRadius,
        "text": text
    ]
}

func frameDict(_ frame: CGRect) -> JSONDict {
    [
        "x": Double(frame.origin.x),
        "y": Double(frame.origin.y),
        "width": Double(frame.size.width),
        "height": Double(frame.size.height)
    ]
}

func shapeDict(_ shape: ShapeObject, in document: OmniDocument) -> JSONDict {
    var dict: JSONDict = [
        "id": shape.id.uuidString,
        "kind": shapeKindString(shape.kind),
        "text": shape.text,
        "frame": frameDict(shape.frame),
        "style": styleDict(for: shape)
    ]
    if let parent = document.parentGroupID(of: shape.id) {
        dict["parentGroupID"] = parent.uuidString
    }
    return dict
}

func connectorDict(_ connector: ConnectorObject) -> JSONDict {
    var labels: [JSONDict] = []
    for label in connector.labels where !label.text.isEmpty {
        labels.append(["position": label.position.rawValue, "text": label.text])
    }
    var routing: Any
    switch connector.routing {
    case .orthogonalAuto:
        routing = "auto"
    case .orthogonalManual(let waypoints):
        routing = "manual"
        _ = waypoints
    }
    var waypoints: [JSONDict] = []
    if case .orthogonalManual(let points) = connector.routing {
        waypoints = points.map { ["x": Double($0.x), "y": Double($0.y)] }
    }
    let stroke: JSONDict = [
        "color": hexColor(connector.style.stroke.color),
        "width": connector.style.stroke.width,
        "dash": connector.style.stroke.dash,
        "cornerRadius": connector.style.stroke.cornerRadius
    ]
    return [
        "id": connector.id.uuidString,
        "source": ["shapeID": connector.source.objectID.uuidString, "side": connector.source.side.rawValue],
        "target": ["shapeID": connector.target.objectID.uuidString, "side": connector.target.side.rawValue],
        "routing": routing,
        "waypoints": waypoints,
        "labels": labels,
        "style": [
            "stroke": stroke,
            "startArrow": connector.style.startArrow.rawValue,
            "endArrow": connector.style.endArrow.rawValue,
            "opacity": connector.style.opacity
        ] as JSONDict
    ]
}

// MARK: - Selectors & layout

func shapeSelectorText(_ shape: ShapeObject) -> String { shape.text }

func resolveShapeID(_ raw: String, in document: OmniDocument) throws -> UUID {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let uuid = UUID(uuidString: trimmed), document.shape(withID: uuid) != nil {
        return uuid
    }
    let matches = document.allShapes().filter { $0.text == trimmed }
    if matches.count == 1 { return matches[0].id }
    if matches.isEmpty {
        throw CLIError(code: "NOT_FOUND", message: "找不到形状：\(raw)", exitCode: 4)
    }
    throw CLIError(code: "AMBIGUOUS_SELECTOR", message: "多个形状文字同为「\(raw)」，请改用 ID：" + matches.map { $0.id.uuidString }.joined(separator: ", "))
}

func resolveConnectorID(_ raw: String, in document: OmniDocument) throws -> UUID {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let uuid = UUID(uuidString: trimmed), document.connector(withID: uuid) != nil {
        return uuid
    }
    let matches = document.allConnectors().filter { connector in
        if let label = connector.labels.first(where: { $0.text == trimmed }) { _ = label; return true }
        return false
    }
    if matches.count == 1 { return matches[0].id }
    if matches.isEmpty {
        throw CLIError(code: "NOT_FOUND", message: "找不到连接线：\(raw)", exitCode: 4)
    }
    throw CLIError(code: "AMBIGUOUS_SELECTOR", message: "多条连接线标签同为「\(raw)」，请改用 ID")
}

func resolveGraphicSelector(_ raw: String, in document: OmniDocument) throws -> UUID {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let uuid = UUID(uuidString: trimmed), document.graphic(withID: uuid) != nil {
        return uuid
    }
    let shapes = document.allShapes().filter { $0.text == trimmed }
    if shapes.count == 1 { return shapes[0].id }
    if shapes.count > 1 {
        throw CLIError(code: "AMBIGUOUS_SELECTOR", message: "多个形状文字同为「\(raw)」，请改用 ID")
    }
    if let connectorID = try? resolveConnectorID(trimmed, in: document) { return connectorID }
    throw CLIError(code: "NOT_FOUND", message: "找不到对象：\(raw)", exitCode: 4)
}

func resolveSelectorList(_ raw: String, in document: OmniDocument) throws -> [UUID] {
    var result: [UUID] = []
    var seen: Set<UUID> = []
    for part in raw.split(separator: ",") {
        let token = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { continue }
        let id = try resolveGraphicSelector(token, in: document)
        if seen.insert(id).inserted { result.append(id) }
    }
    return result
}

func resolveShapeIDsForLayout(_ selectors: [String]?, in document: OmniDocument) throws -> Set<UUID>? {
    guard let selectors, !selectors.isEmpty else { return nil }
    var ids: Set<UUID> = []
    for raw in selectors {
        let id = try resolveGraphicSelector(raw, in: document)
        if let shape = document.shape(withID: id) { _ = shape; ids.insert(id) }
        else if let group = document.group(withID: id) {
            func collect(_ graphics: [Graphic]) {
                for g in graphics {
                    switch g {
                    case .shape(let s): ids.insert(s.id)
                    case .group(let sub): collect(sub.children)
                    case .connector: break
                    }
                }
            }
            collect(group.children)
        } else {
            throw CLIError(code: "INVALID_SELECTION", message: "布局只作用于形状：\(raw) 不是形状或分组")
        }
    }
    return ids
}

@discardableResult
func applyLayout(to document: inout OmniDocument, type rawType: String, shapeIDs: Set<UUID>? = nil, rootID: UUID? = nil, connectorIDs: Set<UUID>? = nil) throws -> JSONDict {
    let type = rawType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        .replacingOccurrences(of: "_", with: "-")
        .replacingOccurrences(of: " ", with: "-")
    switch type {
    case "none":
        return ["type": "none"]
    case "hierarchical-down", "hierarchical", "tree", "down", "top-to-bottom":
        LayoutEngine.hierarchicalLayout(document: &document, shapeIDs: shapeIDs, direction: .topToBottom)
        return ["type": "hierarchical-down"]
    case "hierarchical-right", "right", "left-to-right":
        LayoutEngine.hierarchicalLayout(document: &document, shapeIDs: shapeIDs, direction: .leftToRight)
        return ["type": "hierarchical-right"]
    case "mindmap", "mind-map", "radial":
        LayoutEngine.radialLayout(document: &document, rootID: rootID, shapeIDs: shapeIDs)
        return ["type": "mindmap"]
    case "grid", "grid-layout", "grid-align":
        let ids = shapeIDs ?? Set(document.allShapes().map(\.id))
        guard ids.count >= 2 else {
            throw CLIError(code: "INVALID_SELECTION", message: "网格布局至少需要 2 个形状")
        }
        LayoutEngine.gridAlign(document: &document, shapeIDs: ids)
        return ["type": "grid"]
    case "auto-route", "route", "auto-route-all":
        LayoutEngine.autoRouteAll(document: &document, connectorIDs: connectorIDs)
        return ["type": "auto-route"]
    case "auto-connect", "connect":
        let ids: [UUID]
        if let shapeIDs {
            let orderedIDs = document.allShapes().map(\.id).filter { shapeIDs.contains($0) }
            ids = orderedIDs
        } else {
            ids = document.allShapes().map(\.id)
        }
        guard ids.count >= 2 else {
            throw CLIError(code: "INVALID_SELECTION", message: "自动连线至少需要 2 个形状")
        }
        let created = LayoutEngine.autoConnect(document: &document, shapeIDs: ids)
        return ["type": "auto-connect", "createdConnectorIDs": created.map(\.uuidString)]
    default:
        throw CLIError(code: "INVALID_LAYOUT", message: "未知布局类型：\(rawType)")
    }
}
