import AppKit

/// Builds the one-click "install Agent SKILL" prompt copied from the app menu.
/// The prompt points the local agent at the app's bundled SKILL + omg CLI (and GitHub as fallback).
enum AgentSkillPrompt {
    static let repositoryURL = "https://github.com/smarty-kiki/ohmygraffle"

    static var appPath: String {
        Bundle.main.bundleURL.path
    }

    static var resourcesPath: String {
        Bundle.main.resourceURL?.path
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources").path
    }

    static var bundledSkillPath: String {
        resourcesPath + "/AgentSkill/ohmygraffle"
    }

    static var bundledCLIPath: String {
        resourcesPath + "/omg/omg"
    }

    static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    static var prompt: String {
        """
        请帮我在这台 Mac 上安装 OhMyGraffle 的 Agent SKILL，并确保 `omg` CLI 可以直接运行。

        优先使用本机 OhMyGraffle App 自带的文件：
        - App 路径：\(appPath)
        - SKILL 源目录：\(bundledSkillPath)
        - omg CLI 二进制：\(bundledCLIPath)

        如果上面的 App 内置路径不存在（例如旧版 App 或从源码运行），请从 GitHub 获取：
        - 仓库：\(repositoryURL)
        - SKILL 目录：仓库里的 skill/ohmygraffle/
        - 构建 CLI：cd <仓库>/Core && swift build -c release --product omg

        请完成以下步骤：
        1. 安装 SKILL：把完整的 ohmygraffle 目录复制到你的 skills 目录。
           - Claude Code 用户级目录：~/.claude/skills/ohmygraffle/
           - 如果你运行在其他 Agent 运行时，请使用该运行时的用户级 skills 目录（或项目内 .claude/skills/ohmygraffle/）。
           - 必须保留 SKILL.md、references/、scripts/ 的完整目录结构，不要只复制 SKILL.md。
        2. 安装 `omg` CLI，让它能在 PATH 中运行：
           - 优先把 App 自带的 omg 复制到 ~/.local/bin/omg 并执行 chmod +x；
           - 如果 App 内没有 omg，请用上面的源码命令构建，再把 omg 复制到 ~/.local/bin/omg；
           - 如果 ~/.local/bin 不在 PATH，请告诉我需要添加的 PATH 配置，不要擅自修改我的 shell 配置文件。
        3. 验证安装：
           - 运行 `omg --version`（应用版本：\(appVersion)）；
           - 确认 skills 目录中存在 SKILL.md、references/、scripts/。
        4. 完成后告诉我 SKILL 与 omg 的实际安装路径和验证结果。不要修改无关文件，不要删除现有内容。
        """
    }

    static func copyToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(prompt, forType: .string)
    }
}
