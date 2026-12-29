# ohmygraffle

macOS 原生（Swift / SwiftUI + AppKit）的图表绘制工具，OmniGraffle 的简化版，核心场景为**概念图 / 流程图**。

- 单画布、无限空间（无多画布 / 画板）
- 原生文件格式 `.graffle`（与 OmniGraffle 兼容的 ZIP 包：二进制 `data.plist` + `preview.jpeg` + 可选 `image<N>.png`，并附带无损快照条目）：本应用保存的文件可直接用 OmniGraffle 打开；OmniGraffle 保存的 `.graffle` 也可打开（不支持的类/属性自动忽略）。导出 PNG（固定 2x，整图或仅选中，透明或白色背景）
- 形状（矩形 / 圆角矩形 / 菱形 / 文字块 / 泳道 / 图片）、连接线（正交折线：自动优化 / 手工折点）、分组、图层（图层树 + 拖拽排序 / 分组）
- 自研 **D20 自动排列连接点**：同一节点某条边上多条连接线时，连接点集中在该边中部、间距均匀，换边 / 增删连线自动重排
- 自动布局（层级 / 径向 / 自动走线 / 自动对齐 / 自动连线）、搜索、检查器、调色板、样式预设 / 吸管 / 样式复制粘贴、快捷键可自定义
- 撤销 / 重做：⌘Z 合并撤销（同类连续操作合并为一步）、⌘⌥Z 逐步撤销、⌘⇧Z 重做

需求定稿见 [`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md)，架构见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)。

## 目录结构

```
ohmygraffle/
├── docs/                         需求定稿与架构文档
├── Core/                         OhMyGraffleCore（本地 Swift Package，纯 Swift + CoreGraphics/CoreText/ImageIO）
│   ├── Sources/OhMyGraffleCore/
│   │   ├── Model/                OmniDocument / Canvas / LayerNode / Graphic / ShapeObject / ConnectorObject / Style / 几何工具
│   │   ├── Geometry/             ConnectionPointCalculator(D20) / OrthogonalRouter(E2b) / ConnectionResolver(E7)
│   │   ├── Layout/               LayoutEngine(H1–H5)
│   │   ├── Editing/              DocumentEditing / UndoHistory(A6)
│   │   ├── File/                 OmnidraftFile(.graffle)
│   │   ├── Export/               DocumentRenderer(共享渲染器) / PNGRenderer(A2)
│   │   └── Search/               DocumentSearch(K4)
│   └── Tests/OhMyGraffleCoreTests/   122 个 XCTest（macOS 直接可跑）
├── OhMyGraffle/                  macOS App（SwiftUI 外壳 + AppKit 画布）
│   ├── App/                      OhMyGraffleApp(DocumentGroup) / OmnidraftDocument(FileDocument) / EditorModel / Shortcuts
│   ├── Canvas/                   CanvasNSView(绘制 + 鼠标键盘交互) / MinimapView
│   └── Views/                    EditorRootView / InspectorPanel / LayerPanel / SearchView / ShortcutsSettingsView
├── Config/Info.plist             文档类型与 .graffle UTI
└── OhMyGraffle.xcodeproj
```

## 构建与测试

```bash
# 1) Core 单元测试（macOS 本机直接运行）
cd Core && swift test

# 2) 构建 macOS App
xcodebuild -project OhMyGraffle.xcodeproj -scheme OhMyGraffle \
  -destination 'platform=macOS' -configuration Debug CODE_SIGNING_ALLOWED=NO build

# 或者直接用 Xcode 打开 OhMyGraffle.xcodeproj 运行
open OhMyGraffle.xcodeproj
```

## 默认快捷键

| 快捷键 | 功能 |
|---|---|
| V（按住） | 选择模式（默认模式） |
| S（按住） | 形状模式：按住拖动绘制形状，松开回到选择模式 |
| C（按住） | 连接线模式：按住从形状拖到形状，松开回到选择模式 |
| T（按住） | 文本模式：按住点击画布创建文字块，松开回到选择模式 |
| 空格（按住） | 抓手：鼠标拖拽平移画布，松开回到选择模式 |
| D（按住 + 点击画布） | D 模式：在点击位置创建形状（每次从矩形开始；按住 D 时按 ↑/↓ 切换形状）——若已选中形状且与所选形状同种，复制其样式与尺寸；若种类不同，只复制颜色/边线/阴影等样式、不复制尺寸；自动连到所有选中形状（连续点击可链式创建）。松开回到选择模式 |
| ⌘Z / ⌘⌥Z / ⌘⇧Z | 合并撤销 / 逐步撤销 / 重做 |
| ⌫ | 删除（选中折点时删除折点） |
| ⌘C / ⌘X / ⌘V / ⌘A | 复制 / 剪切 / 粘贴 / 全选 |
| ⌘G / ⇧⌘G | 创建分组 / 解散分组 |
| ⌘+ / ⌘- / ⌘0 / ⌘1 | 放大 / 缩小 / 100% / 适应内容 |
| ⌘] / ⌘[ / ⇧⌘] / ⇧⌘[ | 上移一层 / 下移一层 / 置顶 / 置底 |
| 方向键 | 移动选中对象（连续移动合并为一次撤销） |
| Esc | 退出分组 / 取消选择 |

以上模式键都是「按住生效、松开回到默认选择模式」；底栏工具按钮则是持久切换。快捷键可在「⋯ → 快捷键设置…」中自定义（保存在 UserDefaults）。

## 常用操作

- **形状**：顶部「形状」按钮已合并形状选择菜单（点击展开可选形状）；按住 D 时按钮显示当前形状与 ↑↓ 符号，按方向键上 / 下即可切换形状（每次按 D 都从第一个「矩形」开始，松开 D 回到选择并重置）。在画布拖拽绘制（或点按画布创建默认大小）；右上「＋」也可直接插入。
- **连接线**：选择「连接线」工具后从一个形状拖到另一个形状（相同形状即自环），自动吸附连接点。
- **折点**：选中连接线 → 检查器切到「手工折线」；双击连接线加折点，拖动折点手柄移动，选中折点按 ⌫ 删除。
- **文字标签**：双击自动优化连接线（或右键「添加文字标签」），标签吸附到三个正式位置（起点附近 / 正中 / 终点附近）。
- **分组**：⌘G / ⇧⌘G；双击分组进入组内编辑，Esc 或「退出分组」返回。
- **图层**：右上「⋯ → 图层」；长按拖动排序，拖到图层组上放入组内，拖到「移到顶层」拖出组外。
- **复制为图片**：选中元素按 ⌘C，剪贴板同时写入本应用内部数据与透明底 PNG，可粘贴到其它应用。
