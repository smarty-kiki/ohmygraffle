# ohmygraffle

macOS 原生（Swift / SwiftUI + AppKit）的图表绘制工具，OmniGraffle 的简化版，核心场景为**概念图 / 流程图**。

- 单画布、无限空间（无多画布 / 画板）
- 原生文件格式 `.graffle`（与 OmniGraffle 兼容的 ZIP 包：二进制 `data.plist` + `preview.jpeg` + 可选 `image<N>.png`，并附带无损快照条目 `ohmygraffle.json`）：本应用保存的文件可直接用 OmniGraffle 打开；OmniGraffle 保存的 `.graffle` 也可打开（不支持的类/属性自动忽略）
- 形状（矩形 / 圆角矩形 / 菱形 / 文字块 / 泳道 / 图片）、连接线（正交折线：自动优化 / 手工折点）、**分组**（可嵌套）；数据模型保留图层树，界面不提供单独的图层面板
- 自研 **D20 自动排列连接点**：同一节点某条边上多条连接线时，连接点集中在该边中部、间距均匀，换边 / 增删连线自动重排
- 自动布局（层级向下 / 向右、思维导图、网格布局、一键自动走线、自动连线）、搜索、右侧属性浮层（类型 tab、对齐与分布、层级与组合拖拽排序、自动布局）、样式预设 / 吸管 / 调色板、快捷键可自定义
- 复制选中元素时，同时把透明底 2x PNG（以及 TIFF）写入剪贴板，可直接粘贴到其它应用（不提供独立的导出 PNG 面板）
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
│   │   ├── File/                 OmnidraftFile / OmniGraffleArchive / ZipArchive（.graffle 读写）
│   │   ├── Export/               DocumentRenderer(共享渲染器) / PNGRenderer(2x PNG 渲染)
│   │   └── Search/               DocumentSearch(K4)
│   └── Tests/OhMyGraffleCoreTests/   135 个 Core 单元测试（XCTest，macOS 直接可跑）
├── OhMyGraffle/                  macOS App（SwiftUI 外壳 + AppKit 画布）
│   ├── App/                      OhMyGraffleApp(DocumentGroup) / OmnidraftDocument(FileDocument) / EditorModel / Shortcuts / WindowFramePersistence
│   ├── Canvas/                   CanvasNSView(绘制 + 鼠标键盘交互) / MinimapView
│   └── Views/                    EditorRootView / InspectorPanel / InlineSearchBar / ShortcutsSettingsView / TextEditArea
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
| D（按住） | 形状模式：按住后在画布上点击创建形状；按住期间按 ↑ / ↓ 切换形状种类；松开回到选择模式。若已选中形状且与所选形状同种，复制其样式与尺寸；若种类不同，只复制颜色/边线/阴影等样式、不复制尺寸；自动连到所有选中形状（连续点击可链式创建） |
| C（按住） | 连接线模式：按住从形状拖到另一个形状，松开回到选择模式 |
| T（按住） | 文本模式：按住点击画布创建文本框，松开回到选择模式 |
| 空格（按住） | 抓手：鼠标拖拽平移画布，松开回到选择模式（可在快捷键设置中修改） |
| 方向键 / ⇧ + 方向键 | 移动选中对象 10 像素 / 1 像素（连续移动合并为一次撤销） |
| ⌘Z / ⌘⌥Z / ⌘⇧Z | 合并撤销 / 逐步撤销 / 重做 |
| ⌫ | 删除（选中折点时删除折点） |
| ⌘C / ⌘X / ⌘V / ⌘A | 复制（同时写入透明 PNG）/ 剪切 / 粘贴 / 全选 |
| ⌘G / ⇧⌘G | 创建分组 / 解散分组 |
| ⌘+ / ⌘- / ⌘0 / ⌘1 | 放大 / 缩小 / 100% / 适应内容 |
| Esc | 取消文字编辑 / 取消吸管 / 退出分组 / 取消选择 / 折叠搜索 |

以上模式键都是「按住生效、松开回到默认选择模式」；顶部工具栏的五个模式按钮点击只弹提示，不会切换模式。快捷键可在应用菜单「OhMyGraffle › 快捷键设置…」（⌘,）中自定义并自动保存。

## 常用操作

- **形状**：按住 D 时顶部「形状」按钮显示当前形状与 ↑↓ 符号，按方向键上 / 下切换形状（每次按 D 都从第一个「矩形」开始，松开 D 回到选择并重置）；在画布上点击即可在点击位置创建形状。文字工具 T 点击或拖动创建文本框。
- **连接线**：按住 C 后从一个形状拖到另一个形状（相同形状即自环），自动吸附连接点；选中连接线可在右侧浮层切换自动优化 / 手工折线、设置连接边、箭头和线条样式。
- **折点**：选中连接线 → 属性浮层切到「手工折线」；双击连接线加折点，拖动折点手柄移动，选中折点按 ⌫ 删除。
- **文字标签**：点击已选中连接线的起点 / 正中 / 终点三段添加或编辑对应标签；双击自动优化连接线也可添加标签；点击已有标签进入编辑（原文全选，可直接打字替换或清空删除）；单选连接线后直接打字会编辑其标签。
- **文字编辑**：双击形状 / 文本框编辑；选中单个形状或文本框后直接打字会清空原文并以输入字符开始编辑；Esc 或「取消」取消，退出后空文本框自动移除。
- **分组**：⌘G / ⇧⌘G；右键菜单仅在选中 ≥2 个形状类对象时显示「创建分组」、仅单选 1 个分组时显示「解散分组」；双击分组进入组内编辑，Esc 或「退出分组」返回。
- **搜索**：点击工具栏放大镜（或 ⌘F）展开搜索框，输入后回车执行并显示 `1/N`，继续回车循环跳转结果；Esc 或 × 清空并收起，焦点返回画布。
- **属性浮层**：选中元素后显示「下一步可执行的操作」；多选时按类型 tab（全部 / 各类型计数）筛选可编辑属性；≥2 个形状类对象时在「全部」tab 提供对齐与分布、层级与组合拖拽排序、自动布局（层级 / 思维导图 / 网格布局 / 自动走线 / 自动连线）。
- **复制为图片**：选中元素按 ⌘C，剪贴板同时写入本应用内部数据与透明底 PNG（2x）及 TIFF，可粘贴到其它应用。
