import Foundation
import CoreGraphics
import OhMyGraffleCore

// MARK: - Build

struct BuildResult {
    var document: OmniDocument
    var nodes: [JSONDict]
    var edges: [JSONDict]
    var layout: JSONDict
}

func buildDocument(from spec: JSONDict, layoutOverride: String?) throws -> BuildResult {
    let rawNodesAny = spec["nodes"]
    guard let rawNodes = rawNodesAny as? [Any], !rawNodes.isEmpty else {
        throw CLIError(code: "INVALID_SPEC", message: "spec.nodes 必须是非空数组")
    }
    let rawEdges: [Any]
    if let value = spec["edges"], !(value is NSNull) {
        guard let array = value as? [Any] else {
            throw CLIError(code: "INVALID_SPEC", message: "spec.edges 必须是数组")
        }
        rawEdges = array
    } else {
        rawEdges = []
    }
    let specLayout = try optString(spec, "layout")

    let nodeDicts: [JSONDict] = try rawNodes.enumerated().map { index, value in
        try requireDict(value, "nodes[\(index)]")
    }
    let count = nodeDicts.count
    let cols = max(1, Int(ceil(sqrt(Double(count)))))
    var document = OmniDocument.newDocument()
    var logicalToID: [String: UUID] = [:]
    var nodeOutputs: [JSONDict] = []

    var anyMissingFrame = false
    for (index, node) in nodeDicts.enumerated() {
        if try optDouble(node, "x") == nil || optDouble(node, "y") == nil || optDouble(node, "width") == nil || optDouble(node, "height") == nil {
            anyMissingFrame = true
        }
        let rawKey = try optString(node, "id")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = (rawKey?.isEmpty == false) ? rawKey! : "n\(index + 1)"
        guard logicalToID[key] == nil else {
            throw CLIError(code: "INVALID_SPEC", message: "nodes 中 id 重复：\(key)")
        }
        let col = index % cols
        let row = index / cols
        let seed = CGPoint(x: CGFloat(col) * 220, y: CGFloat(row) * 170)
        let shape = try makeShape(from: node, seedOrigin: seed)
        let added = DocumentEditing.addShape(shape, to: &document)
        logicalToID[key] = added.id
        nodeOutputs.append([
            "key": key,
            "id": added.id.uuidString,
            "kind": shapeKindString(added.kind),
            "text": added.text
        ])
    }

    var edgeOutputs: [JSONDict] = []
    for (index, value) in rawEdges.enumerated() {
        let edge = try requireDict(value, "edges[\(index)]")
        guard let fromKey = try optString(edge, "from"), let toKey = try optString(edge, "to") else {
            throw CLIError(code: "INVALID_SPEC", message: "edges[\(index)] 需要 from 和 to")
        }
        guard let sourceID = logicalToID[fromKey] else {
            throw CLIError(code: "INVALID_SPEC", message: "edges[\(index)].from 引用了不存在的节点：\(fromKey)")
        }
        guard let targetID = logicalToID[toKey] else {
            throw CLIError(code: "INVALID_SPEC", message: "edges[\(index)].to 引用了不存在的节点：\(toKey)")
        }
        guard let added = DocumentEditing.addConnector(from: sourceID, to: targetID, in: &document) else {
            throw CLIError(code: "INVALID_SPEC", message: "无法创建连接线：\(fromKey) -> \(toKey)")
        }
        var connector = added
        try applyConnectorFields(edge, to: &connector)
        document.updateConnector(id: connector.id) { $0 = connector }
        var out: JSONDict = [
            "id": connector.id.uuidString,
            "from": fromKey,
            "to": toKey
        ]
        if !connector.labels.isEmpty {
            out["labels"] = connector.labels.map { ["position": $0.position.rawValue, "text": $0.text] as JSONDict }
        }
        edgeOutputs.append(out)
    }

    let defaultLayout: String
    if rawEdges.isEmpty {
        defaultLayout = (anyMissingFrame && count > 1) ? "grid" : "none"
    } else {
        defaultLayout = "hierarchical-down"
    }
    let chosenLayout = layoutOverride ?? specLayout ?? defaultLayout
    let layoutResult = try applyLayout(to: &document, type: chosenLayout)

    return BuildResult(document: document, nodes: nodeOutputs, edges: edgeOutputs, layout: layoutResult)
}

func runBuild(_ args: Arguments) throws -> Int32 {
    let specPath = try args.requirePositional(0, name: "spec.json")
    let outputPath = try args.requireOption("output")
    let outputURL = fileURL(outputPath)
    let spec = try requireDict(try loadJSON(path: specPath), "spec")
    let layoutOverride = args.option("layout")
    let built = try buildDocument(from: spec, layoutOverride: layoutOverride)
    let command = args.raw.joined(separator: " ")

    let result: JSONDict = try withExclusiveEdit(for: outputURL, command: command) { _ in
        try writeDocumentAtomically(built.document, to: outputURL)
        var out: JSONDict = [
            "ok": true,
            "file": outputURL.path,
            "layout": built.layout,
            "nodes": built.nodes,
            "edges": built.edges
        ]
        out["summary"] = [
            "shapes": built.document.allShapes().count,
            "connectors": built.document.allConnectors().count
        ]
        return out
    }
    if args.jsonMode {
        try printJSON(result)
    } else {
        printHuman("built \(outputURL.path) — \(built.nodes.count) shapes, \(built.edges.count) connectors")
    }
    return 0
}

// MARK: - Layout command

struct LayoutInputs {
    var shapeIDs: Set<UUID>?
    var connectorIDs: Set<UUID>?
    var rootID: UUID?
}

func normalizedLayoutType(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        .replacingOccurrences(of: "_", with: "-")
        .replacingOccurrences(of: " ", with: "-")
}

func resolveLayoutInputs(type rawType: String, selectors: [String]?, rootRaw: String?, in document: OmniDocument) throws -> LayoutInputs {
    let type = normalizedLayoutType(rawType)
    var inputs = LayoutInputs(shapeIDs: nil, connectorIDs: nil, rootID: nil)
    if type == "auto-route" || type == "route" || type == "auto-route-all" {
        if let selectors, !selectors.isEmpty {
            var connectors: Set<UUID> = []
            for raw in selectors {
                let id = try resolveGraphicSelector(raw, in: document)
                if document.connector(withID: id) != nil {
                    connectors.insert(id)
                } else {
                    throw CLIError(code: "INVALID_SELECTION", message: "自动走线的 --ids 只能指定连接线：\(raw)")
                }
            }
            inputs.connectorIDs = connectors
        }
        return inputs
    }
    if type == "auto-connect" || type == "connect" {
        inputs.shapeIDs = try resolveShapeIDsForLayout(selectors, in: document)
        return inputs
    }
    if type != "none" {
        inputs.shapeIDs = try resolveShapeIDsForLayout(selectors, in: document)
        if let rootRaw, !rootRaw.isEmpty {
            inputs.rootID = try resolveShapeID(rootRaw, in: document)
        }
    }
    return inputs
}

func runLayout(_ args: Arguments, defaultType: String?) throws -> Int32 {
    let file = try args.requirePositional(0, name: "file.graffle")
    let url = fileURL(file)
    let type = try args.option("type") ?? defaultType ?? {
        throw CLIError(code: "USAGE", message: "缺少选项：--type <layout>")
    }()
    let selectors = args.option("ids")?.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    let rootRaw = args.option("root")
    let command = args.raw.joined(separator: " ")

    let result: JSONDict = try withExclusiveEdit(for: url, command: command) { _ in
        let (loaded, _) = try loadDocument(from: url)
        var document = loaded
        let inputs = try resolveLayoutInputs(type: type, selectors: selectors, rootRaw: rootRaw, in: document)
        let layoutResult = try applyLayout(to: &document, type: type, shapeIDs: inputs.shapeIDs, rootID: inputs.rootID, connectorIDs: inputs.connectorIDs)
        if document != loaded {
            try writeDocumentAtomically(document, to: url)
        }
        return [
            "ok": true,
            "file": url.path,
            "changed": document != loaded,
            "layout": layoutResult
        ] as JSONDict
    }
    if args.jsonMode {
        try printJSON(result)
    } else {
        printHuman("layout \(type) applied to \(url.path)")
    }
    return 0
}

// MARK: - Patch command

private func selectShapeForPatch(_ op: JSONDict, in document: OmniDocument) throws -> ShapeObject {
    if let idRaw = try optString(op, "id") {
        guard let uuid = UUID(uuidString: idRaw), let shape = document.shape(withID: uuid) else {
            throw CLIError(code: "NOT_FOUND", message: "找不到形状：\(idRaw)", exitCode: 4)
        }
        return shape
    }
    if let text = try optString(op, "matchText") {
        let matches = document.allShapes().filter { $0.text == text }
        if matches.count == 1 { return matches[0] }
        if matches.isEmpty { throw CLIError(code: "NOT_FOUND", message: "找不到文字为「\(text)」的形状", exitCode: 4) }
        throw CLIError(code: "AMBIGUOUS_SELECTOR", message: "多个形状文字同为「\(text)」，请改用 id：" + matches.map { $0.id.uuidString }.joined(separator: ", "))
    }
    throw CLIError(code: "USAGE", message: "该操作需要 id 或 matchText 指定形状")
}

private func selectConnectorForPatch(_ op: JSONDict, in document: OmniDocument) throws -> ConnectorObject {
    if let idRaw = try optString(op, "id") {
        guard let uuid = UUID(uuidString: idRaw), let connector = document.connector(withID: uuid) else {
            throw CLIError(code: "NOT_FOUND", message: "找不到连接线：\(idRaw)", exitCode: 4)
        }
        return connector
    }
    if let fromRaw = try optString(op, "from"), let toRaw = try optString(op, "to") {
        let sourceID = try resolveShapeID(fromRaw, in: document)
        let targetID = try resolveShapeID(toRaw, in: document)
        let matches = document.allConnectors().filter { $0.source.objectID == sourceID && $0.target.objectID == targetID }
        if matches.count == 1 { return matches[0] }
        if matches.isEmpty {
            throw CLIError(code: "NOT_FOUND", message: "找不到连接 \(fromRaw) -> \(toRaw) 的连接线", exitCode: 4)
        }
        throw CLIError(code: "AMBIGUOUS_SELECTOR", message: "这两点之间有多条连接线，请改用 id：" + matches.map { $0.id.uuidString }.joined(separator: ", "))
    }
    throw CLIError(code: "USAGE", message: "该操作需要 id 或 from + to 指定连接线")
}

private func nextShapeSeed(in document: OmniDocument) -> CGPoint {
    let shapes = document.allShapes()
    guard !shapes.isEmpty else { return CGPoint(x: 40, y: 40) }
    let minX = shapes.map { $0.frame.minX }.min() ?? 0
    let maxY = shapes.map { $0.frame.maxY }.max() ?? 0
    return CGPoint(x: minX, y: maxY + 80)
}

func applyPatchOperations(_ ops: [Any], to document: inout OmniDocument) throws -> [JSONDict] {
    var results: [JSONDict] = []
    for (index, raw) in ops.enumerated() {
        let op = try requireDict(raw, "ops[\(index)]")
        guard let name = try optString(op, "op") else {
            throw CLIError(code: "INVALID_OPS", message: "ops[\(index)] 缺少 op")
        }
        do {
            switch name {
            case "addShape":
                let shape = try makeShape(from: op, seedOrigin: nextShapeSeed(in: document))
                let added = DocumentEditing.addShape(shape, to: &document)
                results.append(["op": name, "id": added.id.uuidString, "text": added.text])

            case "addConnector":
                guard let fromRaw = try optString(op, "from"), let toRaw = try optString(op, "to") else {
                    throw CLIError(code: "USAGE", message: "addConnector 需要 from 和 to")
                }
                let sourceID = try resolveShapeID(fromRaw, in: document)
                let targetID = try resolveShapeID(toRaw, in: document)
                guard let added = DocumentEditing.addConnector(from: sourceID, to: targetID, in: &document) else {
                    throw CLIError(code: "INVALID_OP", message: "无法创建连接线")
                }
                var connector = added
                try applyConnectorFields(op, to: &connector)
                document.updateConnector(id: connector.id) { $0 = connector }
                results.append(["op": name, "id": connector.id.uuidString, "from": fromRaw, "to": toRaw])

            case "updateShape":
                let existing = try selectShapeForPatch(op, in: document)
                var updated = existing
                try applyShapeFields(op, to: &updated)
                document.updateShape(id: existing.id) { $0 = updated }
                results.append(["op": name, "id": existing.id.uuidString, "text": updated.text])

            case "updateConnector":
                let existing = try selectConnectorForPatch(op, in: document)
                var updated = existing
                try applyConnectorFields(op, to: &updated)
                document.updateConnector(id: existing.id) { $0 = updated }
                results.append(["op": name, "id": existing.id.uuidString])

            case "delete":
                var ids: [UUID] = []
                if let rawIDs = try optStringArray(op, "ids") {
                    ids = try rawIDs.map { try resolveGraphicSelector($0, in: document) }
                } else if let idRaw = try optString(op, "id") {
                    ids = [try resolveGraphicSelector(idRaw, in: document)]
                } else if let matchText = try optString(op, "matchText") {
                    let matches = document.allShapes().filter { $0.text == matchText }
                    if matches.isEmpty { throw CLIError(code: "NOT_FOUND", message: "找不到文字为「\(matchText)」的形状", exitCode: 4) }
                    if matches.count > 1 { throw CLIError(code: "AMBIGUOUS_SELECTOR", message: "多个形状文字同为「\(matchText)」，请改用 ids") }
                    ids = [matches[0].id]
                } else {
                    throw CLIError(code: "USAGE", message: "delete 需要 ids、id 或 matchText")
                }
                guard !ids.isEmpty else { throw CLIError(code: "USAGE", message: "delete 的 ids 为空") }
                DocumentEditing.delete(ids: Set(ids), in: &document)
                results.append(["op": name, "ids": ids.map(\.uuidString)])

            case "group":
                guard let rawIDs = try optStringArray(op, "ids"), rawIDs.count >= 1 else {
                    throw CLIError(code: "USAGE", message: "group 需要 ids 数组")
                }
                let ids = try rawIDs.map { try resolveGraphicSelector($0, in: document) }
                guard let groupID = DocumentEditing.groupGraphics(ids: Set(ids), in: &document) else {
                    throw CLIError(code: "INVALID_OP", message: "无法创建分组")
                }
                results.append(["op": name, "id": groupID.uuidString, "children": ids.map(\.uuidString)])

            case "ungroup":
                let idRaw: String
                if let id = try optString(op, "id") { idRaw = id }
                else if let matchText = try optString(op, "matchText") { idRaw = matchText }
                else { throw CLIError(code: "USAGE", message: "ungroup 需要 id") }
                let graphicID = try resolveGraphicSelector(idRaw, in: document)
                let revealed = DocumentEditing.ungroup(groupID: graphicID, in: &document)
                guard !revealed.isEmpty else {
                    throw CLIError(code: "NOT_FOUND", message: "找不到分组：\(idRaw)", exitCode: 4)
                }
                results.append(["op": name, "id": graphicID.uuidString, "children": revealed.map(\.uuidString).sorted()])

            case "layout":
                let type = try optString(op, "type") ?? "hierarchical-down"
                let selectors = try optStringArray(op, "ids")
                let rootRaw = try optString(op, "root")
                let inputs = try resolveLayoutInputs(type: type, selectors: selectors, rootRaw: rootRaw, in: document)
                let layoutResult = try applyLayout(to: &document, type: type, shapeIDs: inputs.shapeIDs, rootID: inputs.rootID, connectorIDs: inputs.connectorIDs)
                var result = layoutResult
                result["op"] = name
                results.append(result)

            default:
                throw CLIError(code: "UNKNOWN_OP", message: "未知操作：\(name)")
            }
        } catch var error as CLIError {
            let prefix = "ops[\(index)] (\(name)): "
            error = CLIError(code: error.code, message: prefix + error.message, exitCode: error.exitCode, holder: error.holder)
            throw error
        }
    }
    return results
}

func runPatch(_ args: Arguments) throws -> Int32 {
    let file = try args.requirePositional(0, name: "file.graffle")
    let url = fileURL(file)
    let opsPath = try args.requireOption("ops")
    let parsed = try loadJSON(path: opsPath)
    let ops: [Any]
    if let array = parsed as? [Any] {
        ops = array
    } else if let dict = parsed as? JSONDict, let array = dict["ops"] as? [Any] {
        ops = array
    } else {
        throw CLIError(code: "INVALID_OPS", message: "ops JSON 必须是操作数组，或 { \"ops\": [...] }")
    }
    guard !ops.isEmpty else {
        throw CLIError(code: "INVALID_OPS", message: "ops 不能为空")
    }
    let command = args.raw.joined(separator: " ")

    let result: JSONDict = try withExclusiveEdit(for: url, command: command) { _ in
        let (loaded, _) = try loadDocument(from: url)
        var document = loaded
        let results = try applyPatchOperations(ops, to: &document)
        let changed = document != loaded
        if changed {
            try writeDocumentAtomically(document, to: url)
        }
        return [
            "ok": true,
            "file": url.path,
            "changed": changed,
            "results": results
        ] as JSONDict
    }
    if args.jsonMode {
        try printJSON(result)
    } else {
        printHuman("patched \(url.path) — \(ops.count) operation(s)")
    }
    return 0
}
