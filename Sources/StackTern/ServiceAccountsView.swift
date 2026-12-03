import CloudCore
import SwiftUI

private struct ServiceEditor: Identifiable {
    let id = UUID()
    let kind: ServiceKind
    var profile: ServiceProfile?
    var config = ServiceConfig()
    var hasKey = false
    var hasControllerSecret = false
    var githubLogin: String?
    var recoveryMessage: String?
}

struct ServiceAccountsView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var services: ExternalServices
    @State private var editor: ServiceEditor?
    @State private var inspecting: ServiceProfile?
    @State private var removing: ServiceProfile?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                AccountView(desk: desk)
                if let issue = services.profileReadError ?? problem { Text(L10n.message(issue)).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
                ForEach(ServiceKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(kind.title, systemImage: kind.symbol).font(.headline)
                            Spacer()
                            Button { editor = ServiceEditor(kind: kind) } label: {
                                Label(L10n.text("添加连接"), systemImage: "plus")
                            }.controlSize(.small).accessibilityLabel(L10n.text("添加 \(kind.title) 连接"))
                        }
                        let profiles = services.profiles.filter { $0.kind == kind }
                        if profiles.isEmpty {
                            Text(emptyLabel(kind)).font(.callout).foregroundStyle(.secondary)
                        } else {
                            GroupBox {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(profiles) { profile in
                                        if profile.id != profiles.first?.id { Divider() }
                                        accountRow(profile)
                                    }
                                }
                            }
                        }
                    }
                }
            }.padding(20).frame(maxWidth: 720, alignment: .leading)
        }
        .sheet(item: $editor) { draft in
            if draft.kind == .router {
                RouterConnectionForm(services: services, profile: draft.profile, configuration: draft.config.router,
                                     hasPassword: draft.hasKey, hasSecret: draft.hasControllerSecret,
                                     recoveryMessage: draft.recoveryMessage)
            } else { ServiceConnectionForm(services: services, editor: draft) }
        }
        .sheet(item: $inspecting) { profile in ServiceInventory(services: services, profile: profile) }
        .alert(L10n.text("移除本机连接？"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { profile in
            Button(L10n.text("取消"), role: .cancel) {}
            Button(L10n.text("移除"), role: .destructive) {
                do { try services.remove(profile); problem = nil } catch { problem = error.localizedDescription }
            }
        } message: { profile in Text(L10n.text("将从 StackTern 移除「\(profile.name)」及其本机凭据。")) }
    }

    private func emptyLabel(_ kind: ServiceKind) -> String {
        switch kind {
        case .github: return L10n.text("通过 GitHub CLI 网页授权或个人访问令牌，查看仓库和 Actions 运行。")
        case .neon: return L10n.text("通过浏览器授权或 API Key 连接，查看 Postgres 项目、版本和区域。")
        case .upstash: return L10n.text("通过浏览器授权或 Developer API Key 连接，查看 Redis 数据库和区域。")
        case .router: return L10n.text("连接 ImmortalWrt 路由器或 Clash 控制器，查看设备状态并切换节点。")
        case .custom: return L10n.text("从 HTTPS JSON 接口选取名称和摘要字段。")
        }
    }

    private func accountRow(_ profile: ServiceProfile) -> some View {
        HStack(spacing: 10) {
            Button { inspecting = profile } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    if profile.kind == .router && profile.routerVerificationPending == true {
                        Text(L10n.text("已离线保存 · 待验证")).font(.caption).foregroundStyle(.secondary)
                    } else if profile.kind == .router, services.snapshots[profile.id]?.error != nil {
                        Text(L10n.text("刷新失败")).font(.caption).foregroundStyle(.secondary)
                    } else if profile.kind == .router, let state = services.routerSnapshot(for: profile.id), !state.issues.isEmpty {
                        Text(L10n.text("部分资源暂不可用")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(profile.browserAuthorized == true ? L10n.text("浏览器授权 · 查看") + profile.kind.resourceTitle : L10n.text("查看\(profile.kind.resourceTitle)"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(L10n.text("查看 \(profile.name) 的\(profile.kind.resourceTitle)"))
            if services.current(profile.kind)?.id == profile.id {
                Label(L10n.text("当前"), systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accentColor)
            } else {
                Button(L10n.text("切换")) { services.select(profile) }.controlSize(.small)
            }
            Menu {
                Button(profile.kind.browserProvider != nil || profile.kind == .github ? L10n.text("编辑连接或重新授权…") : L10n.text("编辑连接或更新密钥…")) {
                    do {
                        let info = try services.editingConfig(profile)
                        editor = ServiceEditor(kind: profile.kind, profile: profile, config: info.config, hasKey: info.hasKey, hasControllerSecret: info.hasControllerSecret, githubLogin: info.githubLogin)
                        problem = nil
                    } catch {
                        editor = ServiceEditor(kind: profile.kind, profile: profile,
                                               recoveryMessage: L10n.text("无法读取已存凭据。可以重新填写连接参数和密钥。"))
                    }
                }
                if profile.kind == .github {
                    Link(L10n.text("在 GitHub 管理授权"), destination: URL(string: profile.browserAuthorized == true
                           ? "https://github.com/settings/applications" : "https://github.com/settings/personal-access-tokens")!)
                }
                if profile.kind == .upstash && profile.browserAuthorized != true {
                    Link(L10n.text("在 Upstash 管理密钥权限"), destination: URL(string: "https://console.upstash.com/")!)
                }
                Button(L10n.text("从此 Mac 移除"), role: .destructive) { removing = profile }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L10n.text("管理 \(profile.name)"))
        }.padding(.horizontal, 5).padding(.vertical, 8)
    }
}

private struct ServiceConnectionForm: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var services: ExternalServices
    let editor: ServiceEditor
    @State private var name: String
    @State private var config: ServiceConfig
    @State private var apiKey = ""
    @State private var usesKey: Bool
    @State private var useBrowser: Bool
    @State private var browser: BrowserBinding?
    @State private var pendingGrant: CloudGrant?
    @State private var neonOrganizations: [NeonOrganization]?
    @State private var replaceNeonLogin = false
    private var usesSavedNeonLogin: Bool {
        kind == .neon && useBrowser && editor.profile?.browserAuthorized == true && !replaceNeonLogin
    }
    @State private var githubLogin: String
    @State private var githubAccounts: [String] = []
    @State private var deviceCode: String?
    @State private var loginJob: Task<Void, Never>?
    private let cli = GitHubCLI()
    private let githubDeviceURL = URL(string: "https://github.com/login/device")!
    @State private var job: Task<Void, Never>?
    @State private var busy = false
    @State private var problem: String?
    private var kind: ServiceKind { editor.kind }

    init(services: ExternalServices, editor: ServiceEditor) {
        self.services = services
        self.editor = editor
        _githubLogin = State(initialValue: editor.githubLogin ?? "")
        _name = State(initialValue: editor.profile?.name ?? "")
        _config = State(initialValue: editor.config)
        _useBrowser = State(initialValue: (editor.kind.browserProvider != nil || (editor.kind == .github && (cli.executable != nil || editor.githubLogin != nil))) && (editor.profile == nil || editor.profile?.browserAuthorized == true))
        _usesKey = State(initialValue: editor.hasKey || editor.recoveryMessage != nil || editor.kind != .custom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(L10n.text("\(editor.profile == nil ? L10n.text("添加") : L10n.text("编辑")) \(kind.title) 连接"), systemImage: kind.symbol)
                .font(.title3.weight(.semibold)).padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = editor.recoveryMessage { Text(L10n.message(message)).font(.callout).foregroundStyle(.secondary) }
                    field(L10n.text("本机显示名称")) { TextField(L10n.text("例如，生产环境"), text: $name) }
                    if kind.browserProvider != nil || kind == .github {
                        Picker(L10n.text("认证方式"), selection: $useBrowser) {
                            Text(L10n.text("浏览器授权")).tag(true)
                            Text(kind == .github ? L10n.text("个人访问令牌") : "API Key").tag(false)
                        }.pickerStyle(.segmented)
                    }
                    switch kind {
                    case .router: EmptyView()
                    case .github:
                        if useBrowser {
                            githubBrowserOptions
                        } else {
                            Text(L10n.text("选择需要展示的仓库。仓库与分支需要 Metadata、Contents 读取；PR 和 CI 按需启用 Pull requests、Actions、Checks、Commit statuses 读取。创建 PR 需要 Pull requests 写入，合并需要 Contents 写入。"))
                                .font(.caption).foregroundStyle(.secondary)
                            Link(L10n.text("创建细粒度个人访问令牌 ↗"), destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
                        }
                    case .neon:
                        if let organizations = neonOrganizations {
                            if organizations.count == 1, let organization = organizations.first {
                                LabeledContent(L10n.text("关联组织"), value: organization.name)
                            } else {
                                Picker(L10n.text("关联组织"), selection: $config.organizationID) {
                                    Text(L10n.text("选择组织")).tag("")
                                    ForEach(organizations) { org in Text(org.name + " · " + org.id).tag(org.id) }
                                }
                            }
                        } else {
                            Text(L10n.text("连接后将自动读取可访问的组织。")).font(.caption).foregroundStyle(.secondary)
                        }
                    case .upstash:
                        if useBrowser {
                            Text(L10n.text("在网页中选择个人账号或团队，并勾选只读权限。此连接用于查看 Redis 数据库清单。"))
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            field(L10n.text("Upstash 账号邮箱")) { TextField("name@example.com", text: $config.email) }
                        }
                    case .custom:
                        field(L10n.text("HTTPS 接口地址")) { TextField("https://api.example.com/status", text: $config.endpoint) }
                        field(L10n.text("JSON 列表路径")) { TextField(L10n.text("例如 data.items，根数组可留空"), text: $config.listPath) }
                        HStack {
                            field(L10n.text("名称字段")) { TextField(L10n.text("例如 name"), text: $config.namePath) }
                            field(L10n.text("摘要字段（可选）")) { TextField(L10n.text("例如 status"), text: $config.detailPath) }
                        }
                        Picker(L10n.text("认证方式"), selection: $usesKey) {
                            Text(L10n.text("公开访问")).tag(false)
                            Text("API Key").tag(true)
                        }.pickerStyle(.segmented)
                        if usesKey {
                            field(L10n.text("认证请求头")) { TextField(L10n.text("Authorization 或 X-API-Key"), text: $config.keyHeader) }
                            Text(L10n.text("Authorization 使用 Bearer，其它密钥头直接传递所填密钥。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if usesKey && !useBrowser {
                        field(kind == .upstash ? "Developer API Key" : kind == .github ? L10n.text("个人访问令牌") : "API Key") {
                            SecureField(editor.hasKey ? L10n.text("留空沿用已保存的密钥") : L10n.text("粘贴密钥"), text: $apiKey)
                        }
                    }
                    if kind == .neon && !useBrowser {
                        Link(L10n.text("打开 Neon 控制台创建 API Key ↗"), destination: URL(string: "https://console.neon.tech/")!)
                    } else if kind == .upstash && !useBrowser {
                        Link(L10n.text("打开 Upstash 控制台 ↗"), destination: URL(string: "https://console.upstash.com/")!)
                        Text(L10n.text("在 Account › Developer API 创建 Read Only 密钥。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let problem { Text(L10n.message(problem)).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
                    if useBrowser && (pendingGrant != nil || usesSavedNeonLogin) {
                        Button(L10n.text("换账号重新授权")) {
                            pendingGrant = nil
                            replaceNeonLogin = true
                            neonOrganizations = nil
                            problem = nil
                        }.buttonStyle(.link)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(18).textFieldStyle(.roundedBorder)
                .disabled(busy)
            }
            Divider()
            HStack {
                Button(L10n.text("取消")) { job?.cancel(); loginJob?.cancel(); browser?.cancel(); dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(busy && !useBrowser)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(saveLabel) {
                    save()
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!canSave || busy || loginJob != nil)
            }.padding(14)
        }.frame(width: 426, height: kind == .custom ? 432 : 375).interactiveDismissDisabled(busy)
            .onChange(of: apiKey) { _, _ in if kind == .neon { neonOrganizations = nil } }
            .onChange(of: useBrowser) { _, _ in neonOrganizations = nil; problem = nil }
            .task(id: useBrowser) {
                if kind == .github && useBrowser { await refreshGitHubAccounts() }
                else { loginJob?.cancel() }
            }
            .onDisappear { job?.cancel(); loginJob?.cancel(); browser?.cancel() }
    }

    @ViewBuilder private var githubBrowserOptions: some View {
        if cli.executable == nil {
            Text(L10n.text("网页授权使用这台 Mac 的 GitHub CLI。也可以在上方选择个人访问令牌。"))
                .font(.callout).foregroundStyle(.secondary)
            Link(L10n.text("安装 GitHub CLI ↗"), destination: URL(string: "https://cli.github.com/")!)
        } else {
            if !githubAccounts.isEmpty {
                Picker(L10n.text("GitHub 账号"), selection: $githubLogin) {
                    Text(L10n.text("选择账号")).tag("")
                    ForEach(githubAccounts, id: \.self) { Text("@" + $0).tag($0) }
                }.disabled(loginJob != nil)
            }
            if let deviceCode {
                Text(L10n.text("登录验证码　") + deviceCode).font(.body.monospaced()).textSelection(.enabled)
                Link(L10n.text("打开 GitHub 设备验证页 ↗"), destination: githubDeviceURL)
            }
            HStack {
                Button(loginJob == nil ? L10n.text("在浏览器中登录 GitHub") : L10n.text("等待 GitHub 授权…")) {
                    loginJob = Task { @MainActor in
                        defer { deviceCode = nil; loginJob = nil }
                        do {
                            problem = nil
                            try await cli.signIn { code in
                                deviceCode = code
                                NSWorkspace.shared.open(githubDeviceURL)
                            }
                            githubLogin = ""
                            await refreshGitHubAccounts()
                        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
                    }
                }.disabled(loginJob != nil)
                Button(L10n.text("刷新账号")) { Task { await refreshGitHubAccounts() } }.disabled(loginJob != nil)
            }
            Text(L10n.text("登录由 GitHub CLI 完成。授权后选择要绑定的账号，也可以直接选择已登录的账号。"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func refreshGitHubAccounts() async {
        guard cli.executable != nil else { return }
        do {
            let accounts = try await cli.accounts()
            try Task.checkCancellation()
            githubAccounts = accounts
            if !accounts.contains(githubLogin) { githubLogin = accounts.count == 1 ? accounts[0] : "" }
            problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private var saveLabel: String {
        if busy { return browser == nil ? L10n.text("正在验证…") : L10n.text("等待网页授权…") }
        if useBrowser && pendingGrant == nil && kind != .github && !usesSavedNeonLogin { return L10n.text("在浏览器中授权 ") + kind.title }
        if kind == .neon && neonOrganizations == nil { return L10n.text("读取组织") }
        return L10n.text("验证并保存")
    }

    private func save() {
        busy = true
        problem = nil
        job = Task { @MainActor in
            defer { busy = false; job = nil; browser = nil }
            do {
                var grant: CloudGrant?
                if useBrowser, let provider = kind.browserProvider {
                    if usesSavedNeonLogin, let profile = editor.profile {
                        grant = try await services.savedNeonGrant(profile)
                    } else if pendingGrant == nil {
                        let flow = BrowserBinding()
                        browser = flow
                        pendingGrant = try await flow.login(management: false, provider: provider)
                        browser = nil
                    }
                    if grant == nil { grant = pendingGrant }
                }
                try Task.checkCancellation()
                let key: String? = !usesKey ? "" : apiKey.isEmpty ? nil : apiKey
                if kind == .neon && neonOrganizations == nil {
                    let options = try await services.neonOrganizations(existing: editor.profile, replacementKey: key, grant: grant)
                    try Task.checkCancellation()
                    neonOrganizations = options
                    if options.count == 1 {
                        config.organizationID = options[0].id
                        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = options[0].name }
                    } else {
                        if !options.contains(where: { $0.id == config.organizationID }) { config.organizationID = "" }
                        return
                    }
                }
                if kind == .neon, name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    name = neonOrganizations?.first { $0.id == config.organizationID }?.name ?? ""
                }
                try await services.save(existing: editor.profile, name: name, kind: kind, config: config,
                                        replacementKey: key, browserGrant: grant,
                                        githubLogin: kind == .github && useBrowser ? githubLogin : nil)
                apiKey = ""
                dismiss()
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private var canSave: Bool {
        if kind == .neon {
            if let options = neonOrganizations, !options.contains(where: { $0.id == config.organizationID }) { return false }
            return useBrowser || editor.hasKey || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if useBrowser { return kind != .github || githubAccounts.contains(githubLogin) }
        if usesKey && !editor.hasKey && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if kind == .upstash { return !config.email.isEmpty }
        if kind == .custom { return !config.endpoint.isEmpty && !config.namePath.isEmpty }
        return true
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout.weight(.medium))
            content().accessibilityLabel(label)
        }
    }
}

private struct ServiceInventory: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var services: ExternalServices
    let profile: ServiceProfile
    @State private var pullRoute: GitHubPullRoute?
    private var snapshot: ServiceSnapshot { services.snapshots[profile.id] ?? ServiceSnapshot() }

    var body: some View {
        if let pullRoute { GitHubPullSheet(services: services, route: pullRoute) }
        else { inventory }
    }

    private var inventory: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: profile.kind.symbol).font(.title3)
                VStack(alignment: .leading) {
                    Text(profile.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text("\(profile.kind.title) · \(profile.kind.resourceTitle)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if snapshot.loading { ProgressView().controlSize(.small) }
                Button { Task { await services.refresh(profile.id) } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(snapshot.loading).accessibilityLabel(L10n.text("刷新\(profile.kind.resourceTitle)"))
                Button(L10n.text("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(15)
            Divider()
            if let error = snapshot.error { Text(L10n.message(error)).foregroundStyle(.red).textSelection(.enabled).padding(12) }
            if profile.kind == .router, let state = services.routerSnapshot(for: profile.id), !state.issues.isEmpty {
                Text(state.issues.map(L10n.message).joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled).padding(.horizontal, 12)
            }
            if !snapshot.resources.isEmpty {
                List(snapshot.resources) { row in
                    if profile.kind == .github {
                        GitHubRepositoryRow(services: services, connectionID: profile.id, repository: row) { mode in
                            pullRoute = GitHubPullRoute(mode: mode, profile: profile, repository: row,
                                                       revision: services.githubAccessRevision(for: profile.id))
                        }
                            .padding(.vertical, 3)
                    } else if profile.kind == .router {
                        RouterResourceRow(services: services, profile: profile, row: row).padding(.vertical, 3)
                    } else {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.name).fontWeight(.medium).lineLimit(1)
                                if !row.detail.isEmpty { Text(row.detail).font(.caption).foregroundStyle(.secondary) }
                            }.textSelection(.enabled)
                            Spacer()
                            if let url = row.url {
                                Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                                    .accessibilityLabel(L10n.text("在控制台打开 \(row.name)"))
                            }
                        }.padding(.vertical, 3)
                    }
                }.listStyle(.inset)
            } else {
                Text(snapshot.loading ? L10n.text("正在读取…") : snapshot.error == nil ? L10n.text("没有可见的\(profile.kind.resourceTitle)") : L10n.text("暂时无法读取\(profile.kind.resourceTitle)"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let updated = snapshot.updated {
                Divider()
                Text(L10n.text("最近更新 \(updated.appFormatted(date: .omitted, time: .standard)) · \(snapshot.resources.count) 个\(profile.kind.resourceTitle)"))
                    .font(.caption).foregroundStyle(.secondary).padding(10)
            }
        }.frame(width: 450, height: 350).task(id: profile.id) { await services.refresh(profile.id) }
    }
}
