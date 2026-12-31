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
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.2"
    }

    static var prompt: String {
        """
        请帮我在这台 Mac 上安装 OhMyGraffle 的 Agent SKILL，并确保 `omg` CLI 可以直接运行。

        优先使用本机 OhMyGraffle App 自带的文件（以下路径由当前 App 自动获取；安装版即 /Applications/OhMyGraffle.app 自身）：
        - App 路径：\(appPath)
        - SKILL 源目录：\(bundledSkillPath)
        - omg CLI 二进制：\(bundledCLIPath)

        如果上面的 App 内置路径不存在（例如旧版 App 或从源码运行），请从 GitHub 获取：
        - 仓库：\(repositoryURL)
        - SKILL 目录：仓库里的 skill/ohmygraffle/
        - 构建 CLI：cd <仓库>/Core && swift build -c release --product omg

        请完成以下步骤：
        1. 安装 SKILL：请按你所在 Agent 运行时的规范，把完整的 ohmygraffle 目录安装到你的 skills 目录（用户级优先）。必须保留 SKILL.md、references/、scripts/ 的完整结构，不要只复制 SKILL.md。
        2. 安装 `omg` CLI，让它能在 PATH 中直接运行：
           - 优先使用 App 自带的 omg 二进制；如果 App 内没有，再用上面的源码命令构建；
           - 请按你所在环境合适的位置安装并确保在 PATH 中可用；如果为了 PATH 需要修改我的 shell 配置文件，请先告诉我。
        3. 验证安装：
           - 运行 `omg --version`（应用版本：\(appVersion)）；
           - 确认 SKILL 的完整目录结构已安装到位。
        4. 完成后告诉我 SKILL 与 omg 的实际安装路径和验证结果。不要修改无关文件，不要删除现有内容。
        """
    }

    static func copyToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(prompt, forType: .string)
    }
}
