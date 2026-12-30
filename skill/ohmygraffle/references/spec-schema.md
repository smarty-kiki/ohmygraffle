# `omg build` 规格（spec.json）

顶层 JSON 对象：

```json
{
  "layout": "hierarchical-down",
  "nodes": [ /* 必填，非空数组 */ ],
  "edges": [ /* 可选数组 */ ]
}
```

CLI 参数 `--layout` 优先级高于 `spec.layout`。如果两者都没写：

- 有 `edges` → `hierarchical-down`
- 无 `edges` 且有节点缺少 x/y/width/height 且节点数 > 1 → `grid`
- 否则 `none`

## Node 字段

| 字段 | 类型 | 说明 |
|---|---|---|
| `id` | string，可选 | 节点逻辑键，供 `edges.from/to` 引用；缺省为 `n1`, `n2`…；不可重复 |
| `text` | string，可选 | 节点文字（默认空字符串） |
| `kind` | string，可选 | `rectangle`（默认）/ `roundedRectangle` / `diamond` / `textBlock` / `swimlaneHorizontal` / `swimlaneVertical` |
| `x`, `y` | number，可选 | 画布坐标（不布局或需要种子区域时使用） |
| `width`, `height` | number，可选 | 尺寸；缺省按形状种类给默认值（矩形 140×64、菱形 140×80、文字 160×48、泳道 280×180） |
| `preset` | string，可选 | 样式预设：`默认`/`default`、`浅蓝`/`blue`、`浅绿`/`green`、`浅橙`/`orange`、`浅紫`/`purple`、`浅红`/`red`、`深灰`/`dark`、`无填充`/`none`（也可用别名 `style`） |
| `fill` | string，可选 | `#RRGGBB` / `#RRGGBBAA` / 颜色名，或 `"none"` |
| `stroke` | string，可选 | 描边颜色，或 `"none"` 关闭描边 |
| `strokeWidth` | number，可选 | 描边粗细 |
| `strokeDash` | string，可选 | `solid` / `dash` / `dot` |
| `textColor` | string，可选 | 文字颜色 |
| `fontName` | string，可选 | PostScript 字体名，如 `PingFangSC-Regular` |
| `fontSize` | number，可选 | 字号（6–200） |
| `bold` / `italic` / `underline` | bool，可选 | 文字样式 |
| `horizontalAlignment` | string，可选 | `left` / `center` / `right` |
| `verticalAlignment` | string，可选 | `top` / `middle` / `bottom` |
| `cornerRadius` | number，可选 | 圆角半径 |
| `opacity` | number，可选 | 0–1 |
| `shadow` | bool，可选 | 是否启用默认阴影 |
| `shadowBlur` | number，可选 | 阴影模糊半径 |

## Edge 字段

| 字段 | 类型 | 说明 |
|---|---|---|
| `from` | string，必填 | 源节点逻辑 `id` |
| `to` | string，必填 | 目标节点逻辑 `id` |
| `label` | string，可选 | 正中标签文字 |
| `labels` | object，可选 | `{ "nearStart": "...", "middle": "...", "nearEnd": "..." }`；空字符串表示该位置无标签 |
| `routing` | string，可选 | `auto`（默认）或 `manual` |
| `waypoints` | array，可选 | `[{ "x": 0, "y": 0 }]`；提供时切换为手工折线 |
| `fromSide` / `toSide` | string，可选 | `top` / `right` / `bottom` / `left` |
| `startArrow` / `endArrow` | string，可选 | `none` / `filled`（终点默认 `filled`） |
| `color` | string，可选 | 线条颜色 |
| `width` | number，可选 | 线条粗细（≥ 0.5） |
| `dash` | string，可选 | `solid` / `dash` / `dot` |
| `cornerRadius` | number，可选 | 正交折线拐角圆角（0–40） |
| `opacity` | number，可选 | 0–1 |

## 返回 JSON（节选）

```json
{
  "ok": true,
  "file": "/abs/path/output.graffle",
  "layout": { "type": "hierarchical-down" },
  "nodes": [
    { "key": "start", "id": "UUID", "kind": "roundedRectangle", "text": "开始" }
  ],
  "edges": [
    { "id": "UUID", "from": "start", "to": "verify", "labels": [{ "position": "middle", "text": "已填写" }] }
  ],
  "summary": { "shapes": 4, "connectors": 3 }
}
```

`nodes[].id` 与 `edges[].id` 是后续 `patch` 可用的真实对象 ID。`build` 会覆盖输出路径（如果文件已被 OhMyGraffle 客户端编辑打开，会返回 `LOCKED_BY_CLIENT` 且不修改文件）。
