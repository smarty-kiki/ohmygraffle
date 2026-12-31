# OhMyGraffle

![OhMyGraffle 图标](OhMyGraffle/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png)

![CI](https://github.com/smarty-kiki/ohmygraffle/actions/workflows/ci.yml/badge.svg)
![Release](https://github.com/smarty-kiki/ohmygraffle/actions/workflows/release.yml/badge.svg)

**OhMyGraffle** 是一款用 **Swift / SwiftUI + AppKit** 原生实现的 macOS 概念图与流程图工具，定位为 **OmniGraffle 的轻量简化版**：保留画流程图真正需要的形状、连接线、分组、自动布局和属性编辑能力，去掉学习成本高、使用频率低的复杂功能，同时**原生读写 `.graffle` 文件，与 OmniGraffle 双向兼容**。

> 最新版本：**1.0.2** · [下载 Release](https://github.com/smarty-kiki/ohmygraffle/releases/latest) · 支持 macOS 14+ · Universal（Apple Silicon + Intel）

---

## 为什么选择 OhMyGraffle

### 1. 真正的 macOS 原生应用，轻快直接

- 纯 Swift 实现：**SwiftUI** 负责外壳与属性浮层，**AppKit** 负责画布交互，**CoreGraphics / CoreText** 负责绘制，不依赖 Electron、WebView 或浏览器运行时。
- 单画布无限空间，没有画板 / 多画布切换的负担；滚轮 / 双指平移、捏合或 ⌘滚轮缩放、标尺坐标读数和小地图一应俱全。
- 命令全部围绕键盘设计：按住式工具快捷键、直接打字编辑、方向键微调、可自定义快捷键，让高频操作尽量不离开键盘。

### 2. 与 OmniGraffle 双向兼容的 `.graffle`

- 保存为真正的 OmniGraffle 兼容 `.graffle` 包：二进制 `data.plist`、`preview.jpeg` 预览图、内嵌 `image<N>.png`，并附带 `ohmygraffle.json` 无损快照。
  - 本应用保存的 `.graffle` 可直接用 OmniGraffle 打开；
  - OmniGraffle 保存的 `.graffle` 也可在本应用中打开（不支持的类与属性安全忽略）；
  - 旧版 JSON 文档容器仍可读取。
- 应用声明自己的 `.graffle` UTI（`com.ohmygraffle.graffle`）并兼容 OmniGraffle UTI，**不依赖本机是否安装 OmniGraffle**。
- 属性浮层、路由、标签、分组等完整模型保存在无损快照中，本应用内往返不丢信息。

> 兼容边界：OmniGraffle 的复杂特性（如多画板、型版、表格、旋转、母版等）不在本应用支持范围内；跨 OmniGraffle 保存后，图层会拍平、连接线标签会作为独立文本形状存在、泳道按矩形处理。详见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)。

### 3. 为流程图而生的连接线与 D20 自动连接点

- **只有正交折线**：自动优化走线（绕开障碍、自动选择最优路径）与手工折线（拖动、增加、删除折点）两种模式。
- **自研 D20 自动排列连接点**：同一节点同一条边上的多条连接线，会自动集中在该边中部并**等距排布**；增删连接线、换边或移动形状都会实时重排，不需要手动对齐端点。
- **连接边自动换面**：自动优化连接线会根据两个形状的相对方向自动选择所在边（上 / 下 / 左 / 右），移动形状时边走线自动跟随。
- **三位置文字标签**：起点附近 / 正中 / 终点附近三个独立标签，点击线段三段即可添加或编辑，清空文字即删除；支持多标签与独立样式。
- 起点 / 终点箭头、颜色、粗细、虚线 / 点线、拐角圆角、透明度均可按单条或批量连接线调整。

### 4. 高效且符合直觉的绘制交互

- **D 形状模式**：按住 `D` 进入形状模式，在画布任意位置点击即可创建形状；按住 `D` 期间按 `↑ / ↓` 切换矩形、圆角矩形、菱形、横向 / 纵向泳道。
  - 若已选中同种形状，复制其样式与尺寸；不同种形状则只复制样式，不复制尺寸；
  - 新形状自动用连接线连接到所有选中形状，连续点击即可链式绘制流程图；
  - 松开 `D` 立即回到选择模式。
- **按住式模式切换**：`V` 选择、`D` 形状、`C` 连接线、`T` 文本、`空格` 抓手；按住生效、松开复位，不需要手动切回选择工具。工具栏上的模式按钮点击会展示提示，避免误触改变状态。
- **直接打字编辑**：选中单个形状 / 文本框后直接打字，会清空原文并以输入字符立即进入编辑弹层；选中单个连接线后直接打字会编辑它的标签；点击已有标签进入编辑并全选原文，可直接替换。
- **文字排版**：字体、字号、粗体 / 斜体 / 下划线、文字颜色、九宫格水平 + 垂直对齐；支持双击编辑、自动换行。编辑弹层里回车确定，`⌘↩` 换行。
- **智能辅助**：拖动时显示对齐参考线与网格吸附；连续方向键移动 10 像素、`⇧` + 方向键 1 像素；窗口位置与尺寸跨启动记忆。

### 5. 一键整理，自动布局覆盖常见图形场景

在右侧属性浮层（选中 ≥2 个形状类对象时）直接执行：

- **层级布局（向下 / 向右）**：按连接关系自动分层与排布，类似 Graphviz dot；
- **思维导图布局**：以最早创建的形状为根节点居中，分支向左右两侧均衡展开；
- **网格布局**：根据文字最多的形状统一计算所有形状尺寸（≤6 字单行、>6 字恰好两行），再按当前包围区域均匀铺满网格；
- **一键自动走线**：将连接线切换为自动优化正交折线；
- **自动连线**：按文档顺序把多个形状串成流程；
- 另有**对齐（6 方向）与等距分布**、**层级与组合**拖拽排序和创建 / 解散分组。

### 6. 聚焦“下一步可执行操作”的属性浮层

- 选中元素后显示与当前选择匹配的操作卡片，未选中时不展示无关的预设与调色板。
- 多选时顶部出现类型 tab：`全部` 以及按类型计数的 tab（如 `矩形 2`、`线条 1`、`文字 1`）；切换 tab 后只编辑该类型元素。
- 批量和单品属性编辑：位置 / 尺寸 / 圆角 / 透明度，填充、描边、阴影，文字内容与排版，连接线走向与连接边、箭头、颜色、粗细、虚实与拐角。
- 调色板、样式预设、最近使用颜色与吸管取色；连接线批量设置与单条设置保持同一套控件。
- 属性浮层头部固定、内容独立滚动，tab 不会随内容滚走。

### 7. 搜索、撤销重做与复制粘贴都贴合日常习惯

- **内联搜索**：工具栏放大镜 / `⌘F` 展开即聚焦，回车搜索并显示 `1/N`，继续回车在结果间循环跳转；清空 / 收起后焦点自动还给画布。搜索覆盖形状文字与所有连接线标签，文档变化后结果自动刷新。
- **多步撤销重做**：`⌘Z` 合并同类连续操作（如连续 20 次移动一次撤销），`⌘⌥Z` 逐步撤销，`⌘⇧Z` 重做；撤销栈记录完整文档快照。
- **复制为透明 PNG**：选中元素按 `⌘C`，应用内保留可编辑 JSON；同时把透明底 2x PNG（以及 TIFF 回退）写入系统剪贴板，可直接粘贴到其它应用，无需额外导出面板。
- **粘贴智能处理**：在单选形状 / 文本框时粘贴文字会直接替换其文字；粘贴图片会作为图片形状插入到最后一次鼠标点击位置；否则粘贴为新的文本框。
- **完整快捷键设置**：应用菜单「OhMyGraffle › 快捷键设置…」（`⌘,`）提供分类侧栏、搜索过滤、按键录制、冲突检测、单项恢复默认与全部恢复；系统 Edit 菜单（撤销 / 重做 / 剪切 / 复制 / 粘贴 / 删除 / 全选）也跟着自定义快捷键动态更新。

### 8. 工程化与持续交付

- **本地 Swift Package**：`OhMyGraffleCore` 包含模型、几何、路由、布局、编辑、文件、渲染、搜索等纯 Swift 模块，**139 个 XCTest 单元测试**可直接在 macOS 运行。
- **GitHub Actions CI**：每次推送 `main` 或 PR 自动运行 Core 测试、构建 `omg` CLI 并构建 Debug 版 App。
- **GitHub Actions Release**：推送 `vX.Y.Z` tag 自动运行测试、构建 **Universal（arm64 + x86_64）** App 与 `omg` CLI、校验版本与签名、生成 DMG / ZIP / CLI 包 / SKILL 包 / `SHA256SUMS.txt`，并自动发布 GitHub Release（支持发布说明文件与自动生成 notes）。
- 完整发布流程见 [`docs/RELEASING.md`](docs/RELEASING.md)。

---

## Agent 调用：无界面 CLI + SKILL

除了给人用的 App，OhMyGraffle 还提供面向 Agent 的无界面能力：

### `omg` CLI

`omg` 复用同一个 `OhMyGraffleCore`，无需打开 App 即可读写 `.graffle`：

```bash
# 查看文件结构、对象 ID、锁状态
omg info diagram.graffle --json

# 从 JSON 规格生成流程图 / 思维导图 / 网格图，并自动布局
omg build spec.json -o diagram.graffle --layout hierarchical-down --json

# 在一个原子事务里批量添加 / 修改 / 删除对象并重新布局
omg patch diagram.graffle --ops ops.json --json

# 自动布局、校验、搜索、渲染 PNG 预览
omg layout diagram.graffle --type mindmap --root "根节点" --json
omg validate diagram.graffle --json
omg search diagram.graffle "验证" --json
omg render diagram.graffle -o preview.png --scale 2 --json
```

- 写命令：`build` / `patch` / `layout` / `route`；读命令：`info` / `validate` / `render` / `search`。
- 写文件使用同一套 `OmnidraftFile.encode` + 原子替换，生成的文件同时兼容 OmniGraffle 并保留无损快照。
- 所有命令均支持 `--json`，错误返回结构化错误码（`LOCKED_BY_CLIENT`、`INVALID_SPEC` 等）。

### 一键复制安装提示词（推荐）

打开 OhMyGraffle，点击应用菜单 **「OhMyGraffle › 复制 Agent SKILL 安装提示词」**，把剪贴板内容粘贴给本机 Agent，Agent 即可按自己运行时的规范自动完成安装：

- 新版本 App 包内自带完整 SKILL（`Contents/Resources/AgentSkill/ohmygraffle/`）与 Universal `omg` 二进制（`Contents/Resources/omg/omg`），无需联网或本地编译；
- 提示词里的 App 内资源路径由当前运行中的 App 通过 `Bundle.main` 动态获取，安装版即是 `/Applications/OhMyGraffle.app/...` 自身路径；Agent 会自行安装 SKILL、配置 `omg` 到 PATH 并验证；如果 App 内资源不存在则回退到 GitHub 仓库获取/构建。

### SKILL 包

[`skill/ohmygraffle/`](skill/ohmygraffle/) 提供可直接安装给 Agent 的 `SKILL.md` 与参考资料：

- `SKILL.md`：触发条件、标准工作流、锁规则与错误处理规范；
- `references/spec-schema.md`：`build` 的 JSON 规格；
- `references/operations.md`：`patch` 操作、选择器、`info` 返回结构；
- `references/examples.md`：流程图、思维导图、增量修改与锁定处理示例；
- `scripts/ensure-omg.sh`：定位或从源码构建 `omg`。

### 单写者模式与只读同步

同一个 `.graffle` 文件同一时刻只允许一个编辑者，保证不会出现双端覆盖：

- 每个文档旁边有隐藏锁文件 `.<文件名>.omg-lock`，编辑者用 `flock` 独占，进程崩溃时由系统自动释放。
- **CLI 正在编辑 → App 打开同一文件**：App 进入「只读同步」模式，禁用全部编辑操作，监听文件变化并自动刷新画面；即使 CLI 命令之间短暂释放锁，App 也保持粘性只读，不抢占编辑权。CLI 结束后横幅提示，可手动点击「切换为编辑」。
- **App 正在编辑 → CLI 写命令**：CLI 立即失败并返回 `LOCKED_BY_CLIENT`，提示「文件正被 OhMyGraffle 客户端打开，CLI 只能读取」；CLI 的读取、校验、搜索和渲染命令仍然可用。
- 打开文件编辑时 App 与 CLI 都通过 `DocumentLockController` / `FileEditLock` 协调状态，避免自动保存与外部写入互相覆盖。
- App 菜单提供一键「复制 Agent SKILL 安装提示词」；新 Release 的 App 包内同时内嵌 SKILL 与 `omg` CLI，Agent 直接复制本机资源即可完成安装。

---

## 下载与安装

前往 [Releases](https://github.com/smarty-kiki/ohmygraffle/releases/latest) 下载：

| 文件 | 说明 |
|---|---|
| `OhMyGraffle-1.0.2-macOS-universal.dmg` | 推荐：打开后拖入 Applications 安装（App 内已内置 SKILL 与 `omg` CLI） |
| `OhMyGraffle-1.0.2-macOS-universal.zip` | 解压即用的 App 压缩包 |
| `OhMyGraffle-1.0.2-macOS-universal-omg.zip` | 独立 Universal `omg` CLI 二进制 |
| `OhMyGraffle-1.0.2-ohmygraffle-skill.zip` | 独立 Agent SKILL 包 |
| `OhMyGraffle-latest-macOS-universal.dmg`（及 `latest` 同系列） | 始终指向最新版的稳定命名别名；可用 `https://github.com/smarty-kiki/ohmygraffle/releases/latest/download/OhMyGraffle-latest-macOS-universal.dmg` 直接下载最新版 |
| `SHA256SUMS.txt` | 下载文件校验和 |

- **系统要求**：macOS 14.0 或更高版本；Universal 二进制支持 Apple Silicon 与 Intel Mac。
- **签名说明**：当前 Release 使用 ad-hoc 签名，未经过 Apple Developer ID 公证。首次打开请右键点击 App →「打开」，或执行：
  ```bash
  xattr -dr com.apple.quarantine /Applications/OhMyGraffle.app
  ```

---

## 功能速览

- 形状：矩形、圆角矩形、菱形、纯文字块、横向 / 纵向泳道、图片
- 连接线：自动优化正交折线、手工折线 / 折点、D20 自动连接点、三位置标签、箭头、虚线 / 点线、拐角圆角
- 分组：创建 / 解散、嵌套分组、进入组内编辑、整组移动 / 缩放
- 画布：无限空间、网格与吸附、智能对齐参考线、标尺、坐标读数、小地图、适应内容 / 100% / 缩放
- 编辑：选择 / 框选 / 多选、复制 / 剪切 / 粘贴 / 删除、对齐 / 分布、层级拖拽排序、吸管、调色板、样式预设
- 自动布局：层级向下 / 向右、思维导图、网格布局、一键自动走线、自动连线
- 文档：OmniGraffle 兼容 `.graffle` 读写、自动保存、窗口 frame 记忆、新 / 打开 / 保存 / 另存、文档标题菜单
- 快捷键：按住式工具快捷键、D 形状模式、文字与标签编辑、搜索、39 项可自定义操作与动态系统 Edit 菜单
- Agent 能力：`omg` 无界面 CLI（build / info / patch / layout / route / validate / render / search）、SKILL 包、单写者编辑锁与只读同步模式

不支持 / 明确不做：多画布 / 画板、旋转 / 翻转、渐变填充、型版库、自由绘制多边形、只读演示模式、图层显示 / 隐藏与锁定、模板、中英文切换、iPad 分屏、插件 / 脚本。

---

## 默认快捷键

| 快捷键 | 功能 |
|---|---|
| `V`（按住） | 选择模式 |
| `D`（按住） | 形状模式：点击画布创建形状；按住期间 `↑ / ↓` 切换形状种类；松开回到选择模式 |
| `C`（按住） | 连接线模式：从形状拖到另一个形状创建连接线 |
| `T`（按住） | 文本模式：点击或拖动创建文本框 |
| `空格`（按住） | 抓手：拖拽平移画布（可在快捷键设置中修改） |
| `↑ ↓ ← →` / `⇧ + 方向键` | 移动选中对象 10 像素 / 1 像素（连续移动合并撤销） |
| `⌘Z` / `⌘⌥Z` / `⌘⇧Z` | 合并撤销 / 逐步撤销 / 重做 |
| `⌫` | 删除选中对象（选中折点时删除折点） |
| `⌘C` / `⌘X` / `⌘V` / `⌘A` | 复制（同时写入透明 PNG）/ 剪切 / 粘贴 / 全选 |
| `⌘G` / `⇧⌘G` | 创建分组 / 解散分组 |
| `⌘+` / `⌘-` / `⌘0` / `⌘1` | 放大 / 缩小 / 100% / 适应内容 |
| `Esc` | 取消文字编辑 / 取消吸管 / 退出分组 / 取消选择 / 折叠搜索 |
| `⌘,` | 打开快捷键设置 |

完整快捷键列表、冲突规则与固定快捷键说明可在应用内「OhMyGraffle › 快捷键设置…」查看。

---

## 常用操作

- **D 形状模式**：按住 `D`，顶部「形状」按钮显示当前形状与 ↑↓ 符号；每次按 `D` 从矩形开始，按住期间 `↑ / ↓` 循环切换五种形状；点击画布在点击位置创建形状并自动连接到当前选中的形状。
- **文字编辑**：双击形状 / 文本框进入编辑；选中单个形状 / 文本框后直接打字会清空原文并以该字符开始编辑；`Esc` 或「取消」放弃修改；空文本框退出编辑后自动移除。
- **连接线标签**：选中连接线后点击线段起点 / 正中 / 终点三段之一，在对应位置添加或编辑标签；点击已有标签时原文全选，可直接打字替换，清空文字即删除标签；双击自动优化连接线也可添加标签；单选连接线后直接打字会编辑其标签。
- **手工折线**：属性浮层将连接线切到「手工折线」；双击连接线添加折点，拖动折点手柄调整，选中折点按 `⌫` 删除；修改连接边时保留已有折点并自动补正交拐角。
- **分组**：`⌘G` / `⇧⌘G`；右键菜单仅在选中 ≥2 个形状类对象时显示「创建分组」、仅单选 1 个分组时显示「解散分组」；双击分组进入组内编辑。
- **搜索**：点击工具栏放大镜 / `⌘F` 展开，回车执行并显示 `1/N`，继续回车循环跳转；`Esc` 或 `×` 清空收起并把焦点还给画布。
- **属性浮层**：通过工具栏最右侧按钮或快捷键显示 / 隐藏；选中元素后按类型 tab 查看可执行的下一步操作；多选 ≥2 个形状类对象时在「全部」tab 提供对齐与分布、层级与组合拖拽、自动布局。
- **复制为图片**：选中元素按 `⌘C`，可直接粘贴到其它应用得到透明底 2x PNG。

---

## 架构与目录

```
ohmygraffle/
├── .github/workflows/             ci.yml（CI 测试/构建）、release.yml（tag 自动发布）
├── Config/Info.plist              文档类型、自有 .graffle UTI 与 OmniGraffle UTI 兼容声明
├── OhMyGraffle/                   macOS App（SwiftUI 外壳 + AppKit 画布）
│   ├── App/                       OhMyGraffleApp / OmnidraftDocument / EditorModel / Shortcuts / WindowFramePersistence / DocumentLockController
│   ├── Canvas/                    CanvasNSView（绘制 + 鼠标键盘交互）/ MinimapView
│   ├── Views/                     EditorRootView / InspectorPanel / InlineSearchBar / ShortcutsSettingsView / TextEditArea
│   └── Resources/Assets.xcassets  应用图标
├── Core/                          OhMyGraffleCore（本地 Swift Package，纯 swift + CoreGraphics/CoreText/ImageIO）
│   ├── Sources/OhMyGraffleCore/
│   │   ├── Model/                 OmniDocument / Canvas / LayerNode / Graphic / ShapeObject / ConnectorObject / Style
│   │   ├── Geometry/              ConnectionPointCalculator(D20) / OrthogonalRouter / ConnectionResolver
│   │   ├── Layout/                LayoutEngine（层级 / 思维导图 / 网格 / 自动连线 / 自动走线）
│   │   ├── Editing/               DocumentEditing / UndoHistory
│   │   ├── File/                  OmnidraftFile / OmniGraffleArchive / ZipArchive / FileEditLock（编辑锁 / 原子写 / 文件监听）
│   │   ├── Export/                DocumentRenderer / PNGRenderer
│   │   └── Search/                DocumentSearch
│   ├── Sources/omg/               无界面 CLI 可执行目标（build / info / patch / layout / render / validate / search）
│   └── Tests/OhMyGraffleCoreTests/ 139 个 XCTest 单元测试
├── skill/ohmygraffle/             Agent SKILL 包（SKILL.md、references、scripts）
├── scripts/build-release.sh       通用 Universal Release 构建、打包 DMG/ZIP/CLI/SKILL 与校验和脚本
├── release-notes/                 版本发布说明（vX.Y.Z.md，供 Release workflow 使用）
├── docs/                          REQUIREMENTS / ARCHITECTURE / RELEASING 等文档
├── CHANGELOG.md                   版本变更记录
└── OhMyGraffle.xcodeproj          Xcode 工程（macOS 14+）
```

原理与模块设计详见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)；需求清单与废弃标注见 [`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md)；发布流程见 [`docs/RELEASING.md`](docs/RELEASING.md)。

---

## 构建与测试

```bash
# 运行 Core 单元测试（macOS 本机）
cd Core && swift test

# 构建无界面 CLI（产物在 swift build --show-bin-path 下：omg）
cd Core && swift build --product omg

# 构建 Debug 版 App
xcodebuild -project OhMyGraffle.xcodeproj -scheme OhMyGraffle \
  -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build

# 本地复现发布构建（可选，输出到 dist/）
./scripts/build-release.sh 1.0.2
```

> 正式 Release 由 GitHub Actions 在 GitHub 托管 macOS runner 上构建并发布，不依赖本地产物。

## 发布

```bash
git tag -a v1.0.2 -m "OhMyGraffle 1.0.2"
git push origin v1.0.2
```

推送 tag 后，`Release` workflow 会自动运行测试、构建 Universal App 与 `omg` CLI、生成 DMG / ZIP / CLI 包 / SKILL 包 / `SHA256SUMS.txt` 并创建 GitHub Release。详细步骤见 [`docs/RELEASING.md`](docs/RELEASING.md)。
