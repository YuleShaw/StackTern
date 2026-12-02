import Foundation

struct GitHubCLI {
    let executable: URL?

    init(executable: URL? = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh"]
        .first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }) {
        self.executable = executable
    }

    private func process(_ arguments: [String]) throws -> Process {
        guard let executable else { throw ServiceFormError("未找到 GitHub CLI。可用个人访问令牌连接，或安装 GitHub CLI。") }
        let child = Process()
        child.executableURL = executable
        child.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        for key in ["GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN", "GH_HOST", "GH_DEBUG", "GH_FORCE_TTY"] {
            env.removeValue(forKey: key)
        }
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["NO_COLOR"] = "1"
        child.environment = env
        child.standardInput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        return child
    }

    private func output(_ arguments: [String]) async throws -> String {
        let child = try process(arguments)
        let pipe = Pipe()
        child.standardOutput = pipe
        try child.run()
        return try await withTaskCancellationHandler {
            let text = await Task.detached {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                child.waitUntilExit()
                return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            try Task.checkCancellation()
            guard child.terminationStatus == 0 else { throw ServiceFormError("GitHub CLI 无法读取账号，请在浏览器中重新登录。") }
            return text
        } onCancel: { if child.isRunning { child.terminate() } }
    }

    func accounts() async throws -> [String] {
        let names = try await output(["auth", "status", "--hostname", "github.com", "--json", "hosts", "--jq",
                                      ".hosts[\"github.com\"][]? | select(.state == \"success\") | .login"])
        return names.split(separator: "\n").map(String.init).sorted()
    }

    func token(for login: String) async throws -> String {
        guard !login.isEmpty else { throw ServiceFormError("请选择要绑定的 GitHub 账号。") }
        let token = try await output(["auth", "token", "--hostname", "github.com", "--user", login])
        guard !token.isEmpty else { throw ServiceFormError("此 GitHub 账号没有可用凭据，请重新登录。") }
        return token
    }

    func signIn(showCode: @MainActor (String) -> Void) async throws {
        let child = try process(["auth", "login", "--hostname", "github.com", "--web", "--skip-ssh-key"])
        let pipe = Pipe()
        child.standardError = pipe
        try child.run()
        try await withTaskCancellationHandler {
            for try await line in pipe.fileHandleForReading.bytes.lines {
                // Display only the device code. CLI diagnostics can contain private account details.
                if line.localizedCaseInsensitiveContains("one-time code"),
                   let range = line.range(of: #"\b[A-Z0-9]{4}-[A-Z0-9]{4}\b"#, options: .regularExpression) {
                    await showCode(String(line[range]))
                }
            }
            await Task.detached { child.waitUntilExit() }.value
            try Task.checkCancellation()
            guard child.terminationStatus == 0 else { throw ServiceFormError("GitHub CLI 登录未完成。可重新授权，或改用个人访问令牌。") }
        } onCancel: { if child.isRunning { child.terminate() } }
    }
}
