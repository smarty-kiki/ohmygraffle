# 发布流程

## 自动化

- **CI**（`.github/workflows/ci.yml`）：推送到 `main` 或提交 PR 时运行 Core 单元测试，并构建 App Debug 版本。
- **Release**（`.github/workflows/release.yml`）：推送符合 `vX.Y.Z` 格式的 tag 时自动触发（也可在 Actions 页面手动指定已有 tag 运行）：
  1. 检出 tag 对应代码；
  2. 运行 `scripts/build-release.sh`：执行 Core 测试、构建 arm64 + x86_64 的 Release App（ad-hoc 签名）、校验签名与版本；
  3. 生成 `dist/OhMyGraffle-X.Y.Z-macOS-universal.dmg`、`dist/OhMyGraffle-X.Y.Z-macOS-universal.zip`、`dist/OhMyGraffle-X.Y.Z-macOS-universal-omg.zip`、`dist/OhMyGraffle-X.Y.Z-ohmygraffle-skill.zip`，并复制一份不带版本号的稳定命名别名 `OhMyGraffle-latest-macOS-universal.dmg` / `.zip` / `-omg.zip` 与 `OhMyGraffle-latest-ohmygraffle-skill.zip`，连同 `SHA256SUMS.txt` 一起发布；其中 App 包内同时内嵌 `Contents/Resources/AgentSkill/ohmygraffle/` 与 `Contents/Resources/omg/omg`，供 App 菜单一键复制 Agent 安装提示词使用；

   网站与外部链接统一使用 `https://github.com/smarty-kiki/ohmygraffle/releases/latest/download/OhMyGraffle-latest-macOS-universal.dmg`（或其它 `latest` 别名）即可始终拿到最新正式版，无需随版本改链接。
  4. 上传 workflow artifacts，并创建（或补传附件到）GitHub Release；存在 `release-notes/vX.Y.Z.md` 时使用该说明文件，否则使用 GitHub 自动生成的 release notes。
  5. 所有 tag 通过同仓库 `GITHUB_TOKEN` 发布（workflow 声明 `permissions: contents: write`）。

## 本地复现发布构建

```bash
./scripts/build-release.sh 1.0.2
```

产物输出到 `dist/`（已加入 `.gitignore`）。

## 打新版本步骤

1. 更新 `OhMyGraffle.xcodeproj/project.pbxproj` 中 Debug / Release 的 `MARKETING_VERSION`（例如 `1.0.2`），并同步更新 `Core/Sources/omg/CLI.swift` 的 `omgVersion`；必要时更新 `CURRENT_PROJECT_VERSION`。
2. 更新 `CHANGELOG.md`，并新增 `release-notes/v1.0.2.md` 作为 Release 说明。
3. 提交并推送到 `main`。
4. 创建并推送 tag：`git tag v1.0.2 && git push origin v1.0.2`。
5. 等待 **Release** workflow 完成，检查 GitHub Releases 中的 DMG / ZIP / omg CLI / SKILL / SHA256SUMS 附件。

## 签名说明

当前项目使用 ad-hoc 签名（`CODE_SIGN_IDENTITY="-"`，无 Developer ID / 公证）。如需面向普通用户免 Gatekeeper 提示分发，可在 workflow 中注入 Developer ID Application 证书并执行 `notarytool` 公证与 stapling。
