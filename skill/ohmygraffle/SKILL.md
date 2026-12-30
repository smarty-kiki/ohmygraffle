---
name: ohmygraffle
description: Create, inspect, edit, auto-layout, validate and render OhMyGraffle / OmniGraffle (.graffle) diagrams with the `omg` CLI. Use when the user asks to draw flowcharts, concept maps, mind maps, swimlane diagrams or org charts, or to modify, lay out, validate or render an existing .graffle file.
---

# OhMyGraffle (`omg` CLI)

使用 `omg` 无界面 CLI 创建、读取、修改、自动布局、校验和渲染 `.graffle` 文件（OhMyGraffle 与 OmniGraffle 双向兼容）。全部命令支持 `--json`，Agent 应始终使用 `--json` 获取结构化输出。

## 前置检查

```bash
command -v omg || ./scripts/ensure-omg.sh
omg --version
```

若本机还没有 `omg`：优先从 OhMyGraffle GitHub Releases 下载 `omg` 到 `PATH`；没有 Release 二进制时可在仓库 `Core/` 目录执行 `swift build -c release --product omg`，产物位于 `swift build -c release --show-bin-path` 下的 `omg`。

## 单写者规则（必须遵守）

同一个 `.graffle` 文件同一时刻只能有一个编辑者：

- App 或 CLI 写入时会独占 `.<文件名>.omg-lock` 锁文件（`flock`），其他端只能读。
- **写命令**：`build`、`patch`、`layout`、`route`。
- **读命令**：`info`、`validate`、`render`、`search`，始终不受锁限制。

遇到写锁错误时：

| 退出码 | 错误码 | 含义与做法 |
|---|---|---|
| `3` | `LOCKED_BY_CLIENT` | 文件正在 OhMyGraffle 客户端里以可编辑模式打开。**停止写入**，告诉用户先关闭该文档窗口（或在客户端让出编辑权），不要重试绕过、不要删除锁文件、不要强杀 App。读命令仍可继续使用。 |
| `3` | `LOCKED_BY_CLI` | 另一个 `omg` 进程正在编辑。等待它结束后重试写入。 |
| `3` | `LOCKED_BY_OTHER` | 锁被未知进程持有；同样不要绕过。 |

如果文件是在 CLI 编辑期间被 OhMyGraffle 打开的，App 会自动进入「只读同步」模式并跟随文件变化刷新画面，CLI 可以继续编辑，不需要关闭 App。CLI 每次写完命令会释放锁；App 打开期间的粘性只读不会抢占编辑权。

注意：读命令（`info` / `render` / `validate` / `search`）在文件被客户端打开时也始终可用（可用于检查或截图，但不要修改文件）。绝不直接编辑 `.graffle` ZIP / `data.plist` / `ohmygraffle.json`，也不要删除 `.omg-lock`。

## 核心工作流

### 新建一张图（推荐）

1. 把需求整理成节点/边 JSON（见 [`references/spec-schema.md`](references/spec-schema.md)），写到临时文件 `spec.json`（或 stdin `-`）。
2. 用一条写命令生成并布局：

```bash
omg build spec.json -o output.graffle --layout hierarchical-down --json
```

3. 校验并渲染预览：

```bash
omg validate output.graffle --json
omg render output.graffle -o preview.png --scale 2 --json
```

4. 如支持读图，查看 `preview.png` 核对文字、连线和布局；交付 `.graffle` 路径与预览图路径。需要调整时用 `patch` 修改而不是重画整张图（或重新 `build` 同一输出路径）。

### 修改已有 `.graffle`

1. 先读取结构与对象 ID：

```bash
omg info file.graffle --json
```

2. 根据 `info` 返回的 `id` 或唯一 `text` 编写操作数组 `ops.json`（见 [`references/operations.md`](references/operations.md)），把需要的布局操作也放进同一次 `patch`，避免多次切换锁所有权：

```bash
omg patch file.graffle --ops ops.json --json
```

3. 校验并渲染确认：

```bash
omg validate file.graffle --json
omg render file.graffle -o preview.png --json
```

若返回 `LOCKED_BY_CLIENT`，暂停修改并告知用户文件正在客户端中编辑；不要覆盖或删除文件。

## 命令速查

| 命令 | 写锁 | 作用 |
|---|---|---|
| `omg info <file> --json` | 否 | 查看文件锁状态、所有形状（id/kind/text/frame/style）、连接线（端点/路由/标签/样式）、分组 |
| `omg validate <file> --json` | 否 | 检查重复 ID、无效 frame、悬空连接线；有效退出 0，无效退出 1 |
| `omg render <file> -o <png> [--scale 2] [--background transparent|white] [--selection id1,id2] --json` | 否 | 用与 App 相同的 CoreGraphics 渲染器输出 PNG（固定 2x，默认透明底） |
| `omg search <file> <query> --json` | 否 | 按形状文字 / 连接线标签搜索 |
| `omg build <spec.json> -o <file> [--layout <type>] --json` | 是 | 从 JSON 规格创建 `.graffle`（同时生成 OmniGraffle `data.plist` + 无损快照） |
| `omg patch <file> --ops <ops.json|-> --json` | 是 | 原子事务：一次持锁内执行 addShape/addConnector/updateShape/updateConnector/delete/group/ungroup/layout |
| `omg layout <file> --type <type> [--ids id1,id2] [--root id] --json` | 是 | 对已有文件执行自动布局或自动走线 / 自动连线 |
| `omg route <file> --json` | 是 | `layout --type auto-route` 的简写 |

布局类型（`layout` 选项 / `spec.layout` / `patch` 的 `layout` op）：

- `hierarchical-down`（默认用于有边的 build）：层级向下
- `hierarchical-right`：层级向右
- `mindmap`：思维导图，根节点居中，分支左右展开（可指定 `--root <shape-id|text>`）
- `grid`：网格布局（按最长文字统一尺寸并均匀铺满区域）
- `auto-route`：把所有或指定连接线切换为自动优化正交折线（`--ids` 只能填连接线）
- `auto-connect`：把选中/全部形状按文档顺序串成自动连线
- `none`：不自动布局（使用显式 x/y 或默认网格种子位置）

## 样式约定

- 颜色：`#RRGGBB`、`#RRGGBBAA`、`#RGB` 或常见英文颜色名；填充/描边可用 `"none"` 关闭。
- 形状预设 `preset`：`默认`/`default`、`浅蓝`/`blue`、`浅绿`/`green`、`浅橙`/`orange`、`浅紫`/`purple`、`浅红`/`red`、`深灰`/`dark`、`无填充`/`none`；显式字段（`fill`、`stroke`、`strokeWidth`、`textColor` 等）会覆盖预设。
- 连接线标签可分别设置 `nearStart` / `middle` / `nearEnd`；空字符串删除该位置标签。
- 形状 `kind`：`rectangle`（默认）、`roundedRectangle`、`diamond`、`textBlock`、`swimlaneHorizontal`、`swimlaneVertical`。

## 错误处理

所有失败命令返回非 0 退出码；带 `--json` 时 stderr 输出：

```json
{ "ok": false, "error": { "code": "...", "message": "...", "holder": { ... } } }
```

常见错误码：`LOCKED_BY_CLIENT`（退出 3，任何写入禁止）、`LOCKED_BY_CLI`（退出 3）、`FILE_NOT_FOUND`（退出 4）、`DECODE_ERROR`（退出 2，文件不是有效 `.graffle`）、`INVALID_SPEC` / `INVALID_OPS` / `INVALID_STYLE` / `INVALID_JSON`（退出 1）、`NOT_FOUND` / `AMBIGUOUS_SELECTOR`（选择器找不到或多匹配）。

失败时不要删除或绕过 `.omg-lock`；根据错误码修正参数或告知用户后重试。

## 详细参考

- 构建规格字段：[`references/spec-schema.md`](references/spec-schema.md)
- patch 操作、选择器、返回结构：[`references/operations.md`](references/operations.md)
- 常用示例（流程图、思维导图、网格、修改与锁定处理）：[`references/examples.md`](references/examples.md)
- 安装辅助：[`scripts/ensure-omg.sh`](scripts/ensure-omg.sh)
