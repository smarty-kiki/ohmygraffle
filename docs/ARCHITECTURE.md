# ohmygraffle — 应用架构

## 分层

```
┌─────────────────────────── OhMyGraffle (macOS App, SwiftUI + AppKit) ───────────────────────────┐
│  OhMyGraffleApp (DocumentGroup + FileDocument: OmnidraftDocument)                               │
│    └─ EditorRootView  ──(Binding<OmniDocument>)──▶  EditorModel (@Observable)                   │
│         │                                            ├─ document (OmniDocument)                 │
│         │                                            ├─ undoHistory (UndoHistory<OmniDocument>) │
│         │                                            ├─ selection / activeTool / viewport       │
│         │                                            ├─ editingTextID / search / export state   │
│         │                                            └─ perform(kind:mergeKey:)  ← 唯一写入口    │
│         ├─ CanvasContainer (NSViewRepresentable)                                                │
│         │    └─ CanvasNSView (CoreGraphics 渲染 DocumentRenderer + 鼠标/键盘 + 选区/手柄/参考线/标尺) │
│         │    └─ MinimapView (SwiftUI Canvas, B7)                                                │
│         ├─ InspectorPanel (J1–J4) / PaletteView (J7)                                            │
│         ├─ LayerPanel (J5, C1a/C1b 拖拽) / SearchView (K4) / ExportSheet (A2)                    │
│         └─ ShortcutsSettings (I4) + 键盘事件 (performKeyEquivalent / keyDown, I1–I3)             │
└────────────────────────────────────────────────────────────────────────────────────────────────┘
                                              │ 依赖（本地 Swift Package）
┌──────────────────────────────── OhMyGraffleCore (纯 Swift, 可 macOS 单测) ───────────────────────┐
│  Model/       OmniDocument(单画布) → Canvas → LayerNode(层/层组) → Graphic(.shape/.connector/.group)│
│               ShapeObject(矩形/圆角矩形/菱形/文字块/泳道/图片) ConnectorObject(端点/路由/样式/标签)  │
│               Style(Style.swift) GeometryHelpers(DocumentQueries)                                │
│  Geometry/    ConnectionPointCalculator(D20 自动排列连接点)                                       │
│               OrthogonalRouter(E2b 自动优化正交折线, E5 折点工具)                                   │
│               ConnectionResolver(端口分配 + 折线解析 + E7 标签锚点)                                 │
│  Layout/      LayoutEngine(H1 层级布局, H4 径向布局, H5 自动连线, H2 一键自动走线, H3 自动对齐)      │
│  Editing/     DocumentEditing(增删改/复制/分组/对齐/分布/层级/图层树移动) UndoHistory(A6)          │
│  File/        OmnidraftFile + OmniGraffleArchive + ZipArchive (.graffle 读写，兼容 OmniGraffle)   │
│  Export/      DocumentRenderer(共享 CG/CoreText 渲染器) PNGRenderer(2x PNG 导出)                  │
│  Search/      DocumentSearch(K4)                                                                 │
└────────────────────────────────────────────────────────────────────────────────────────────────┘
```

## 关键设计

### 数据模型（纯值类型，Codable/Equatable）
- **单画布**：`OmniDocument.canvas` 是唯一画布，坐标无限（x/y 可为负）；无 canvas/sheet 维度。
- **图层树**：`LayerNode.children == nil` 为叶子图层（`objects: [Graphic]`）；`children != nil` 为图层组（C1b）。
- **图形**：`Graphic = .shape(ShapeObject) | .connector(ConnectorObject) | .group(GroupObject)`，组可嵌套（F5）。
- **连接线**：端点记录 `objectID` + `side(.top/.right/.bottom/.left)`；具体落在边上的位置不存死坐标，
  由 `ConnectionResolver` 每次从模型推导（D20：同边多点按「居中聚集 + 间距均匀」自动排布），
  因此连线移动/换边/增删都会自动重排。`routing` 区分 E2a 手工折点与 E2b 自动优化正交折线。
- **文字**：形状/文字块/连接线标签共享 `TextStyle`（字体/字号/粗体/斜体/下划线/颜色/水平+垂直对齐）。

### 编辑与撤销（A6）
- 所有修改都经过 `EditorModel.perform(kind:mergeKey:)`：拷贝文档 → `DocumentEditing.xxx`（inout）→
  `UndoHistory.record(newState, kind:, mergeKey:)` → 写回 `Binding<OmniDocument>` → DocumentGroup 自动保存（A3）。
- 合并键：同一对象的方向键移动/手柄拖动在时间窗口内使用同一 `mergeKey`，合并为一个撤销组。
  `⌘Z` = `undoGroup()`（整组撤销）；`⌘⌥Z` = `undoStep()`（组内逐步撤销）；`⌘⇧Z` = `redo()`。

### 画布渲染与交互（AppKit + CoreGraphics）
- `DocumentRenderer.draw(document:in:)` 在画布坐标系绘制全部内容，屏幕显示与 PNG 导出共用同一渲染器，保证所见即所得。
- `CanvasNSView`（flipped NSView）维护 `viewport`（scale + 画布原点偏移）；绘制时 `context.translateBy/scaleBy`，
  然后叠加 UI 层：网格 → 文档 → 选中高亮/手柄 → 连接线预览 → 智能对齐参考线 → 标尺 → 坐标读数。
- 交互：鼠标左键（选择/拖对象/框选/绘制形状/拖连接线/拖动折点，Shift 加选）、右键上下文菜单、滚轮/双指平移、捏合或 ⌘滚轮缩放、双击（编辑文字/进组/加折点/缩放）。
- 工具模式（I1）：选择、形状、连接线、文字、抓手；快捷键由 `ShortcutSettings` 管理并在 `performKeyEquivalent` / `keyDown` 中匹配（I4 可自定义，保存到 UserDefaults）。

### 文件与导出
- `.graffle`：`OmnidraftFile.encode/decode`，OmniGraffle 兼容 ZIP 包：`data.plist`（二进制 plist）、`preview.jpeg`、可选 `image<N>.png`，另附 `ohmygraffle.json` 无损快照条目（OmniGraffle 忽略该条目）。解码顺序：快照 → OmniGraffle `data.plist` 尽力导入（不支持的类/属性忽略，取第一个 sheet 的全部图层图形）→ 旧版 JSON 容器兼容读取。
- DocumentGroup 提供苹果标准文档体验（A4）：标准窗口标题栏（文件名与文档菜单/路径）、新建/打开/重命名/移动、自动保存。
- PNG 导出（A2）：`PNGRenderer` 固定 2x；范围 = 全部内容裁切 / 仅选中；背景 = 透明 / 白。

### 自动布局（H）
`LayoutEngine` 直接操作文档值类型：层级布局（Sugiyama 简化：分层 + 同层排序 + 坐标分配）、
径向布局、自动连线、一键自动走线、自动对齐分布。

## 并行开发分工（文件所有权互不重叠）

| 模块 | 文件 |
|---|---|
| Core-Geo | `Geometry/OrthogonalRouter.swift` |
| Core-Edit | `Editing/DocumentEditing.swift` |
| Core-Layout | `Layout/LayoutEngine.swift` |
| Core-IO | `Editing/UndoHistory.swift`、`File/OmnidraftFile.swift`、`Search/DocumentSearch.swift` |
| Core-Render | `Export/DocumentRenderer.swift`、`Export/PNGRenderer.swift` |
| App | `OhMyGraffle/**`、`OhMyGraffle.xcodeproj`、`Config/Info.plist` |
