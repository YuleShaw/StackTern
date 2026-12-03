import CloudCore
import SwiftUI

struct RouterConnectionForm: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var services: ExternalServices
    let profile: ServiceProfile?
    let hasPassword: Bool
    let hasSecret: Bool
    let recoveryMessage: String?

    @State private var name: String
    @State private var config: RouterConfiguration
    @State private var password = ""
    @State private var secret = ""
    @State private var useSecret: Bool
    @State private var pluginNames: String
    @State private var job: Task<Void, Never>?
    @State private var problem: String?
    @State private var credentialRejected = false

    init(services: ExternalServices, profile: ServiceProfile?, configuration: RouterConfiguration?,
         hasPassword: Bool, hasSecret: Bool, recoveryMessage: String?) {
        self.services = services
        self.profile = profile
        self.hasPassword = hasPassword
        self.hasSecret = hasSecret
        self.recoveryMessage = recoveryMessage
        _name = State(initialValue: profile?.name ?? "")
        _config = State(initialValue: configuration ?? RouterConfiguration(rpcURL: "", username: "root"))
        _pluginNames = State(initialValue: configuration?.plugins.joined(separator: ", ") ?? "")
        _useSecret = State(initialValue: hasSecret)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(profile == nil ? L10n.text("添加路由器连接") : L10n.text("编辑路由器连接"), systemImage: "wifi.router")
                .font(.title3.weight(.semibold)).padding(18)
            Divider()
            Form {
                if let recoveryMessage { Text(recoveryMessage).foregroundStyle(.secondary) }
                Section {
                    TextField(L10n.text("本机显示名称"), text: $name, prompt: Text(L10n.text("例如，家中路由器")))
                    TextField(L10n.text("管理地址"), text: $config.rpcURL, prompt: Text("http://192.168.1.1"))
                    if !config.rpcURL.isEmpty {
                        TextField(L10n.text("管理账号"), text: $config.username)
                        SecureField(L10n.text("路由器密码"), text: $password, prompt: Text(hasPassword ? L10n.text("留空沿用已保存的密码") : L10n.text("输入管理密码")))
                        TextField(L10n.text("插件名称（可选）"), text: $pluginNames, prompt: Text("openclash, mihomo"))
                    }
                } header: { Text("ImmortalWrt") } footer: {
                    Text(L10n.text("填写管理地址或下方的控制器地址，也可以同时连接两者。"))
                }
                Section {
                    TextField(L10n.text("控制器地址"), text: $config.controllerURL, prompt: Text("http://192.168.1.1:9090"))
                    if !config.controllerURL.isEmpty {
                        Toggle(L10n.text("使用控制器密钥"), isOn: $useSecret)
                        if useSecret {
                            SecureField(L10n.text("控制器密钥"), text: $secret,
                                        prompt: Text(hasSecret ? L10n.text("留空沿用已保存的密钥") : L10n.text("输入控制器密钥")))
                        }
                    }
                } header: { Text("Clash / Mihomo") }
                Section {
                    TextField(L10n.text("代理入口（可选）"), text: $config.forwardProxyURL, prompt: Text("socks5://127.0.0.1:1080"))
                } footer: { Text(L10n.text("留空时直接连接。支持已有的 HTTP、HTTPS CONNECT 或 SOCKS5 入口。")) }
                if let problem { Text(L10n.message(problem)).foregroundStyle(.red).textSelection(.enabled) }
            }.formStyle(.grouped).disabled(job != nil)
            Divider()
            HStack {
                Button(L10n.text("取消")) { job?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if job != nil { ProgressView().controlSize(.small) }
                Button(L10n.text("离线保存")) { save(offline: true) }
                    .disabled(!canSave || job != nil || credentialRejected)
                    .help(L10n.text("保存为待验证连接，下次刷新时测试。"))
                Button(L10n.text("验证并保存")) { save(offline: false) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!canSave || job != nil)
            }.padding(14)
        }.frame(width: 480, height: 475).interactiveDismissDisabled(job != nil)
            .onChange(of: config) { _, _ in credentialRejected = false; problem = nil }
            .onChange(of: password) { _, _ in credentialRejected = false; problem = nil }
            .onChange(of: secret) { _, _ in credentialRejected = false; problem = nil }
            .onChange(of: useSecret) { _, _ in credentialRejected = false; problem = nil }
            .onDisappear { job?.cancel() }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!config.rpcURL.isEmpty || !config.controllerURL.isEmpty)
            && (config.rpcURL.isEmpty || (!config.username.isEmpty && (hasPassword || !password.isEmpty)))
            && (config.controllerURL.isEmpty || !useSecret || hasSecret || !secret.isEmpty)
    }

    private func save(offline: Bool) {
        var configuration = config
        configuration.plugins = pluginNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let newSecret: String? = useSecret ? (secret.isEmpty ? nil : secret) : ""
        problem = nil
        job = Task { @MainActor in
            defer { job = nil }
            do {
                try await services.saveRouter(existing: profile, name: name, config: configuration,
                                              password: password.isEmpty ? nil : password, controllerSecret: newSecret, offline: offline)
                try Task.checkCancellation()
                password = ""
                secret = ""
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                if case .permission = error as? RouterClientError { credentialRejected = true }
                problem = error.localizedDescription
            }
        }
    }
}
