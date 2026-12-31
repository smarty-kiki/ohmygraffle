import Foundation
import CoreGraphics
import ImageIO
import OhMyGraffleCore

let omgVersion = "1.0.2"

// MARK: - Dispatch

func runOmgCLI(_ rawArgs: [String]) -> Int32 {
    let jsonMode = rawArgs.contains("--json")
    do {
        let args = try Arguments(rawArgs)
        if args.flag("version") {
            printHuman("omg \(omgVersion)")
            return 0
        }
        if args.command.isEmpty || args.command == "help" || args.flag("help") {
            printHelp(command: args.command.isEmpty ? nil : args.command)
            return 0
        }
        switch args.command {
        case "info":
            return try runInfo(args)
        case "validate":
            return try runValidate(args)
        case "render":
            return try runRender(args)
        case "search":
            return try runSearch(args)
        case "build":
            return try runBuild(args)
        case "patch":
            return try runPatch(args)
        case "layout", "route":
            return try runLayout(args, defaultType: args.command == "route" ? "auto-route" : nil)
        default:
            throw CLIError(code: "USAGE", message: "未知命令：\(args.command)（运行 omg --help 查看用法）")
        }
    } catch let error as CLIError {
        printError(error, jsonMode: jsonMode)
        return error.exitCode
    } catch {
        let cliError = CLIError(code: "INTERNAL_ERROR", message: error.localizedDescription, exitCode: 2)
        printError(cliError, jsonMode: jsonMode)
        return cliError.exitCode
    }
}

// MARK: - Help

func printHelp(command: String?) {
    let general = """
omg \(omgVersion) — OhMyGraffle headless CLI

Usage:
  omg info <file.graffle> [--json]
  omg validate <file.graffle> [--json]
  omg render <file.graffle> -o <out.png> [--scale 2] [--background transparent|white] [--selection id1,id2] [--json]
  omg search <file.graffle> <query> [--json]
  omg build <spec.json> -o <file.graffle> [--layout none|hierarchical-down|hierarchical-right|mindmap|grid|auto-route|auto-connect] [--json]
  omg patch <file.graffle> --ops <ops.json|-> [--json]
  omg layout <file.graffle> --type <layout> [--ids id1,id2] [--root id] [--json]
  omg route <file.graffle> [--json]

Single-writer rule:
  - Write commands (build / patch / layout / route) acquire an exclusive edit lock on
    `.<filename>.omg-lock` next to the `.graffle` file.
  - If OhMyGraffle has the file open for editing, writes fail with code LOCKED_BY_CLIENT
    (exit 3) and the message "文件正被 OhMyGraffle 客户端打开，CLI 只能读取".
  - Read commands (info / validate / render / search) never require the edit lock.
  - If omg holds the lock, OhMyGraffle opens the file in read-only synced mode.

Run `omg <command> --help` for details. All commands accept `--json` for structured output.
"""
    if let command, command == "build" || command == "patch" || command == "layout" || command == "render" || command == "info" || command == "validate" || command == "search" || command == "route" {
        printHuman(general)
        return
    }
    printHuman(general)
}

// MARK: - Read-only commands

func runInfo(_ args: Arguments) throws -> Int32 {
    let file = try args.requirePositional(0, name: "file.graffle")
    let url = fileURL(file)
    let lock = FileEditLock.inspect(for: url)
    let (document, _) = try loadDocument(from: url)

    var lockDict: JSONDict
    switch lock {
    case .unlocked:
        lockDict = ["state": "unlocked"]
    case .held(let holder):
        lockDict = ["state": "held", "holder": holder.map(holderDict) ?? NSNull()]
    }

    let shapes = document.allShapes()
    let connectors = document.allConnectors()
    let groups = document.allGraphicsRecursive().compactMap { $0.group }
    var info: JSONDict = [
        "ok": true,
        "file": url.path,
        "version": omgVersion,
        "lock": lockDict,
        "summary": [
            "shapes": shapes.count,
            "connectors": connectors.count,
            "groups": groups.count,
            "labels": connectors.reduce(0) { $0 + $1.labels.filter { !$0.text.isEmpty }.count }
        ],
        "shapes": shapes.map { shapeDict($0, in: document) },
        "connectors": connectors.map(connectorDict),
        "groups": groups.map { group -> JSONDict in
            var d: JSONDict = ["id": group.id.uuidString, "children": group.children.map(\.id.uuidString)]
            if let parent = document.parentGroupID(of: group.id) { d["parentGroupID"] = parent.uuidString }
            return d
        }
    ]
    if let bounds = DocumentRenderer.contentBounds(document: document, resolved: ConnectionResolver.resolve(document: document)) {
        info["contentBounds"] = frameDict(bounds)
    }

    if args.jsonMode {
        try printJSON(info)
    } else {
        printHuman("File: \(url.path)")
        switch lock {
        case .unlocked: printHuman("Lock: unlocked")
        case .held(let holder):
            if let holder {
                printHuman("Lock: held by \(holder.holderType.rawValue) (\(holder.processName), pid \(holder.pid)) — \(holder.command)")
            } else {
                printHuman("Lock: held by another process")
            }
        }
        printHuman("Summary: \(shapes.count) shapes, \(connectors.count) connectors, \(groups.count) groups")
        for shape in shapes {
            let f = shape.frame
            printHuman("  shape \(shape.id.uuidString) [\(shapeKindString(shape.kind))] \"\(shape.text)\" frame=(\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)))")
        }
        for c in connectors {
            let labels = c.labels.filter { !$0.text.isEmpty }.map { "\($0.position.rawValue):\($0.text)" }.joined(separator: ", ")
            printHuman("  connector \(c.id.uuidString) \(c.source.objectID.uuidString) -> \(c.target.objectID.uuidString) [\(c.routing.isAuto ? "auto" : "manual")] \(labels)")
        }
    }
    return 0
}

func validateDocument(_ document: OmniDocument) -> [JSONDict] {
    var errors: [JSONDict] = []
    func addError(_ code: String, _ message: String, id: UUID? = nil) {
        var d: JSONDict = ["code": code, "message": message]
        if let id { d["objectID"] = id.uuidString }
        errors.append(d)
    }

    let graphics = document.allGraphicsRecursive()
    var seenIDs: Set<UUID> = []
    for graphic in graphics {
        if !seenIDs.insert(graphic.id).inserted {
            addError("DUPLICATE_ID", "对象 ID 重复：\(graphic.id.uuidString)", id: graphic.id)
        }
        if let shape = graphic.shape {
            let f = shape.frame
            if !f.origin.x.isFinite || !f.origin.y.isFinite || !f.size.width.isFinite || !f.size.height.isFinite || f.width <= 0 || f.height <= 0 {
                addError("INVALID_FRAME", "形状尺寸或坐标无效：\(shape.id.uuidString)", id: shape.id)
            }
        }
        if let connector = graphic.connector {
            if document.shape(withID: connector.source.objectID) == nil {
                addError("DANGLING_CONNECTOR", "连接线起点形状不存在：\(connector.id.uuidString)", id: connector.id)
            }
            if document.shape(withID: connector.target.objectID) == nil {
                addError("DANGLING_CONNECTOR", "连接线终点形状不存在：\(connector.id.uuidString)", id: connector.id)
            }
        }
    }

    let layerNodes: [LayerNode] = document.canvas.layers
    var layerIDs: Set<UUID> = []
    func visitLayers(_ nodes: [LayerNode]) {
        for node in nodes {
            if !layerIDs.insert(node.id).inserted {
                addError("DUPLICATE_LAYER_ID", "图层 ID 重复：\(node.id.uuidString)", id: node.id)
            }
            if let children = node.children { visitLayers(children) }
        }
    }
    visitLayers(layerNodes)
    return errors
}

func runValidate(_ args: Arguments) throws -> Int32 {
    let file = try args.requirePositional(0, name: "file.graffle")
    let url = fileURL(file)
    let (document, _) = try loadDocument(from: url)
    let errors = validateDocument(document)
    let valid = errors.isEmpty
    let result: JSONDict = [
        "ok": true,
        "file": url.path,
        "valid": valid,
        "errors": errors,
        "summary": [
            "shapes": document.allShapes().count,
            "connectors": document.allConnectors().count,
            "groups": document.allGraphicsRecursive().compactMap { $0.group }.count
        ]
    ]
    if args.jsonMode {
        try printJSON(result)
    } else if valid {
        printHuman("valid: \(url.path) (\(document.allShapes().count) shapes, \(document.allConnectors().count) connectors)")
    } else {
        for error in errors {
            printHuman("invalid: \(error["code"] ?? "") — \(error["message"] ?? "")")
        }
    }
    return valid ? 0 : 1
}

func runRender(_ args: Arguments) throws -> Int32 {
    let file = try args.requirePositional(0, name: "file.graffle")
    let inputURL = fileURL(file)
    let outputPath = try args.requireOption("output")
    let outputURL = fileURL(outputPath)
    guard outputURL != inputURL else {
        throw CLIError(code: "USAGE", message: "输出 PNG 路径不能与输入 .graffle 相同")
    }
    let scale = args.option("scale").flatMap(Double.init) ?? 2
    guard scale.isFinite, scale > 0 else {
        throw CLIError(code: "USAGE", message: "--scale 必须是正数")
    }
    let background: PNGExportOptions.Background
    switch (args.option("background") ?? "transparent").lowercased() {
    case "transparent", "none": background = .transparent
    case "white": background = .white
    default: throw CLIError(code: "USAGE", message: "--background 只能是 transparent 或 white")
    }

    let (document, _) = try loadDocument(from: inputURL)
    let area: PNGExportOptions.Area
    if let selectionRaw = args.option("selection"), !selectionRaw.isEmpty {
        let ids = try resolveSelectorList(selectionRaw, in: document)
        guard !ids.isEmpty else { throw CLIError(code: "INVALID_SELECTION", message: "selection 为空") }
        area = .selection(Set(ids))
    } else {
        area = .allContent
    }
    let options = PNGExportOptions(area: area, background: background, scale: CGFloat(scale))
    guard let data = PNGRenderer.renderPNGData(document: document, options: options) else {
        throw CLIError(code: "RENDER_FAILED", message: "渲染 PNG 失败（文档为空或无法创建位图）", exitCode: 2)
    }
    var width = 0
    var height = 0
    if let source = CGImageSourceCreateWithData(data as CFData, nil),
       let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
        width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
    }
    do {
        try AtomicFileWriter.write(data, to: outputURL)
    } catch {
        throw CLIError(code: "WRITE_ERROR", message: error.localizedDescription, exitCode: 2)
    }
    let result: JSONDict = [
        "ok": true,
        "file": inputURL.path,
        "output": outputURL.path,
        "width": width,
        "height": height,
        "scale": Double(scale),
        "background": background == .white ? "white" : "transparent",
        "bytes": data.count
    ]
    if args.jsonMode {
        try printJSON(result)
    } else {
        printHuman("rendered \(outputURL.path) (\(width)x\(height) px @\(scale)x)")
    }
    return 0
}

func runSearch(_ args: Arguments) throws -> Int32 {
    let file = try args.requirePositional(0, name: "file.graffle")
    let query = try args.requirePositional(1, name: "query")
    let url = fileURL(file)
    let (document, _) = try loadDocument(from: url)
    let hits = DocumentSearch.search(query, in: document)
    let hitDicts: [JSONDict] = hits.map { hit in
        [
            "objectID": hit.objectID.uuidString,
            "matchedText": hit.matchedText,
            "isConnectorLabel": hit.isConnectorLabel,
            "anchorRect": frameDict(hit.anchorRect)
        ]
    }
    if args.jsonMode {
        try printJSON(["ok": true, "file": url.path, "query": query, "hits": hitDicts] as JSONDict)
    } else if hits.isEmpty {
        printHuman("no matches")
    } else {
        for hit in hits {
            printHuman("\(hit.objectID.uuidString) [\(hit.isConnectorLabel ? "label" : "shape")] \(hit.matchedText)")
        }
    }
    return 0
}
