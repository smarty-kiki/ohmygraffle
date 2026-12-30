# `omg patch` 操作与对象选择

`ops.json` 格式：操作数组，或 `{ "ops": [...] }`；可用 `--ops -` 从 stdin 读取。所有操作在**同一把独占锁内**原子执行：任意一步失败时整个事务不写入文件。

## 选择器

形状操作使用：

- `"id": "<UUID>"`（来自 `omg info` / `omg build` 输出）
- `"matchText": "<精确文字>"`（匹配唯一形状；多个匹配返回 `AMBIGUOUS_SELECTOR`）

连接线操作使用：

- `"id": "<UUID>"`
- `"from": "<形状 id 或唯一文字>"`, `"to": "<形状 id 或唯一文字>"`（两点间必须恰好有一条连接线）

删除、分组可使用 `ids` 数组（每个元素是 UUID 或唯一形状文字）、`id` 或 `matchText`。

## 操作列表

### `addShape`

字段与 `spec` 的 node 相同（`text`/`kind`/`preset`/`fill`/`x`/`y`/`width`/`height` 等）；未指定 `x`/`y` 时放在现有内容下方。

```json
{ "op": "addShape", "text": "新节点", "kind": "roundedRectangle", "preset": "浅蓝", "x": 80, "y": 80 }
```

新对象 ID 在操作结果 `{"op":"addShape","id":"<uuid>","text":"..."}` 中返回。

### `addConnector`

```json
{ "op": "addConnector", "from": "开始", "to": "结束", "label": "下一步" }
```

`from`/`to` 可以是形状 UUID 或唯一文字。支持 `labels`、`routing`、`waypoints`、`fromSide`/`toSide`、`startArrow`/`endArrow`、`color`、`width`、`dash`、`cornerRadius`、`opacity`。

### `updateShape`

```json
{ "op": "updateShape", "matchText": "验证身份", "text": "核验身份", "fill": "#FDE68A", "bold": true, "width": 180 }
```

支持 node 的全部样式/文字/坐标字段：`text`、`x`、`y`、`width`、`height`、`preset`、`fill`、`stroke`、`strokeWidth`、`strokeDash`、`textColor`、`fontName`、`fontSize`、`bold`、`italic`、`underline`、`horizontalAlignment`、`verticalAlignment`、`cornerRadius`、`opacity`、`shadow`、`shadowBlur`。

### `updateConnector`

```json
{ "op": "updateConnector", "id": "<connector-uuid>", "labels": { "middle": "通过", "nearEnd": "完成" }, "color": "#3B82F6", "width": 2, "dash": "dash", "endArrow": "filled" }
```

标签设置用 `label`（正中）或 `labels` 对象；值为空字符串会删除对应位置标签。支持 `routing: "auto" | "manual"`、`waypoints`、`fromSide`/`toSide`、`startArrow`/`endArrow`、`color`、`width`/`strokeWidth`、`dash`/`strokeDash`、`cornerRadius`、`opacity`。

### `delete`

```json
{ "op": "delete", "ids": ["<shape-uuid>", "<connector-uuid>"] }
```

删除形状时，DocumentEditing 会同时删除连接它们的连接线。

### `group` / `ungroup`

```json
{ "op": "group", "ids": ["开始", "结束"] }
{ "op": "ungroup", "id": "<group-uuid>" }
```

### `layout`

把布局操作放进同一个 `patch` 事务，避免多次获取锁：

```json
{ "op": "layout", "type": "mindmap", "root": "开始" }
{ "op": "layout", "type": "hierarchical-right", "ids": ["开始", "结束"] }
{ "op": "layout", "type": "auto-route", "ids": ["<connector-uuid>"] }
{ "op": "layout", "type": "grid" }
```

布局类型同 `omg layout --type`：`hierarchical-down`、`hierarchical-right`、`mindmap`、`grid`、`auto-route`、`auto-connect`、`none`。

## `omg layout` 命令选项

```bash
omg layout file.graffle --type grid --json
omg layout file.graffle --type mindmap --root "根节点" --json
omg layout file.graffle --type hierarchical-right --ids "A,B,C" --json
omg layout file.graffle --type auto-route --ids "<connector-uuid>" --json
omg layout file.graffle --type auto-connect --ids "A,B,C" --json
omg route file.graffle --json
```

`--ids` 以逗号分隔，支持 UUID 或唯一形状文字；`mindmap` 可用 `--root` 指定根节点。

## `omg info --json` 返回结构

```json
{
  "ok": true,
  "file": "/abs/path/a.graffle",
  "version": "1.0.0",
  "lock": { "state": "unlocked" },
  "summary": { "shapes": 4, "connectors": 3, "groups": 0, "labels": 5 },
  "contentBounds": { "x": 0, "y": 0, "width": 640, "height": 420 },
  "shapes": [
    {
      "id": "UUID",
      "kind": "roundedRectangle",
      "text": "开始",
      "frame": { "x": 0, "y": 0, "width": 140, "height": 64 },
      "style": {
        "fill": "#DDEBFF",
        "stroke": { "color": "#3373CC", "width": 1.5, "dash": [] },
        "shadow": null,
        "opacity": 1,
        "cornerRadius": 0,
        "text": { "fontName": "PingFangSC-Regular", "fontSize": 14, "bold": false, "italic": false, "underline": false, "color": "#12356B", "horizontalAlignment": "center", "verticalAlignment": "middle" }
      }
    }
  ],
  "connectors": [
    {
      "id": "UUID",
      "source": { "shapeID": "UUID", "side": "right" },
      "target": { "shapeID": "UUID", "side": "left" },
      "routing": "auto",
      "waypoints": [],
      "labels": [{ "position": "middle", "text": "下一步" }],
      "style": { "stroke": { "color": "#3D3D42", "width": 1.5, "dash": [], "cornerRadius": 0 }, "startArrow": "none", "endArrow": "filled", "opacity": 1 }
    }
  ],
  "groups": []
}
```

当锁被持有时，`lock` 为 `{ "state": "held", "holder": { "type": "app"|"cli", "pid": ..., "processName": ..., "command": ..., "acquiredAt": ..., "token": ... } }`。读命令即使 `held` 也正常工作。
