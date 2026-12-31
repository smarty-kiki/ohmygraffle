# Changelog

## 1.0.2 — 2027-01-01

- 文字编辑浮层按键改为：回车确定并提交，`⌘↩` 插入换行，`Esc` 取消保持不变；形状文字与连接线标签编辑均生效。
- 弹层刚打开、焦点还在画布上的兜底输入路径同步支持回车提交与 `⌘↩` 换行。
- Release 构建额外产出不带版本号的 `latest` 稳定命名别名（`OhMyGraffle-latest-macOS-universal.dmg` 等），网站可直接引用 `/releases/latest/download/...` 最新版链接。

## 1.0.1 — 2026-12-30

Agent-ready 版本：新增无界面 `omg` CLI、Agent SKILL、单写者只读同步与一键安装提示词。

- 应用菜单新增一键「复制 Agent SKILL 安装提示词」；Release App 包内自带 Agent SKILL（`Contents/Resources/AgentSkill/ohmygraffle/`）与 Universal `omg` CLI（`Contents/Resources/omg/omg`），粘贴提示词给本机 Agent 即可自动安装。
- 新增无界面 `omg` CLI（`build / info / patch / layout / route / validate / render / search`），并提供 Agent SKILL 包（`skill/ohmygraffle/`）。
- 新增单写者编辑锁（`.graffle.omg-lock` + `flock`）：CLI 编辑时 App 以只读同步模式跟随文件变化；App 可编辑打开时 CLI 写入被拒绝（`LOCKED_BY_CLIENT`），读命令仍可用。
- 发布流程新增 Universal `omg` CLI 包与 SKILL 包产物；CI 增加 CLI 构建与文件锁单元测试。

## 1.0.0 — 2026-12-30

首个正式版本。

- 提供 macOS 原生（Swift / SwiftUI + AppKit）概念图与流程图编辑器。
- 支持形状、正交连接线、D20 自动连接点、三位置标签、分组、自动布局、搜索、属性浮层与快捷键自定义。
- 支持与 OmniGraffle 双向兼容的 `.graffle` 文件格式；复制时同时输出透明背景 PNG。
- 提供 Universal 二进制（arm64 + x86_64）的 DMG / ZIP 发布包与 SHA-256 校验和。
