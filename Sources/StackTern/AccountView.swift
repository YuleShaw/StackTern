import CloudCore
import SwiftUI

struct AccountView: View {
    @ObservedObject var desk: Desk
    @State private var editing: Account?
    @State private var reconnecting: Account?
    @State private var adding = false
    @State private var removing: Account?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Cloudflare", systemImage: "cloud").font(.headline)
                Spacer()
                Button { adding = true } label: {
                    Label(L10n.text("添加连接"), systemImage: "plus")
                }.controlSize(.small).accessibilityLabel(L10n.text("添加 Cloudflare 连接"))
            }
            if let issue = desk.credentialProblem ?? problem {
                Text(L10n.message(issue)).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            if desk.profiles.isEmpty {
                Text(L10n.text("通过浏览器授权或个人 API Token 连接，查看 Worker、R2 存储桶和域名。"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                GroupBox {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(desk.profiles) { account in
                            if account.id != desk.profiles.first?.id { Divider() }
                            accountRow(account)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $adding) {
            ConnectAccount(desk: desk, inSheet: true) { adding = false }
                .padding(24).frame(width: 530)
        }
        .sheet(item: $reconnecting) { account in
            ConnectAccount(desk: desk, existing: account, inSheet: true) { reconnecting = nil }
                .padding(24).frame(width: 530)
        }
        .sheet(item: $editing) { account in formSheet(account) }
        .alert(L10n.text("从此 Mac 移除 \(removing?.name ?? "")？"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { account in
            Button(L10n.text("取消"), role: .cancel) {}
            Button(L10n.text("移除"), role: .destructive) {
                do { try desk.remove(account) } catch { problem = error.localizedDescription }
            }
        } message: { _ in Text(L10n.text("此账号将从 StackTern 移除。若同次授权的其他账号仍在使用，凭据会为它们保留。")) }
    }

    private func accountRow(_ account: Account) -> some View {
        HStack(spacing: 10) {
            Button {
                if desk.current?.id != account.id { desk.select(account) }
                if desk.client != nil { desk.section = .workers }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(account.grantKey == nil ? L10n.text("个人 API Token") : (account.management == true ? L10n.text("浏览器授权 · 管理域名") : L10n.text("浏览器授权 · 只查看")))
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(L10n.text("查看 \(account.name) 的 Workers\n\(account.id)"))
            if desk.current?.id == account.id {
                Label(L10n.text("当前"), systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accentColor)
            } else {
                Button(L10n.text("切换")) { desk.select(account) }.controlSize(.small)
            }
            Menu {
                Button(account.grantKey == nil ? L10n.text("改用浏览器授权…") : L10n.text("重新授权或更改权限…")) { reconnecting = account }
                if account.grantKey == nil {
                    Button(L10n.text("编辑账号或更新 Token…")) { editing = account }
                    Link(L10n.text("在 Cloudflare 管理 Token 权限"), destination: URL(string: "https://dash.cloudflare.com/profile/api-tokens")!)
                }
                Divider()
                Button(L10n.text("从此 Mac 移除"), role: .destructive) { removing = account }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L10n.text("管理 \(account.name)"))
        }.padding(.horizontal, 5).padding(.vertical, 8)
    }

    private func formSheet(_ account: Account?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(account == nil ? L10n.text("添加 Cloudflare 账号") : L10n.text("编辑 Cloudflare 账号"))
                .font(.title2.weight(.semibold))
            AccountForm(desk: desk, account: account, sheet: true) {
                adding = false
                editing = nil
            }
        }.padding(26).frame(width: 530)
    }
}

struct AccountForm: View {
    @ObservedObject var desk: Desk
    let account: Account?
    var sheet: Bool
    let finish: () -> Void
    @State private var name: String
    @State private var id: String
    @State private var token = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var permissions = false

    init(desk: Desk, account: Account?, sheet: Bool = false, finish: @escaping () -> Void) {
        self.desk = desk
        self.account = account
        self.sheet = sheet
        self.finish = finish
        _name = State(initialValue: account?.name ?? "")
        _id = State(initialValue: account?.id ?? "")
    }

    private var trimmedID: String { id.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validID: Bool { trimmedID.range(of: "^[0-9a-fA-F]{32}$", options: .regularExpression) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(L10n.text("每个账号使用独立的个人 API Token，保存在这台 Mac 的登录钥匙串中。"))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("本机显示名称")).font(.headline)
                TextField(L10n.text("例如 工作账号"), text: $name)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Account ID").font(.headline)
                    Link(L10n.text("查找账号 ID"), destination: URL(string: "https://developers.cloudflare.com/fundamentals/account/find-account-and-zone-ids/")!)
                        .font(.caption)
                }
                TextField(L10n.text("32 位账号 ID"), text: $id).disabled(account != nil)
                if !trimmedID.isEmpty && !validID { Text(L10n.text("Account ID 应为 32 位十六进制字符。")).font(.caption).foregroundStyle(.orange) }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.text("个人 API Token")).font(.headline)
                    Link(L10n.text("创建 Token"), destination: URL(string: "https://dash.cloudflare.com/profile/api-tokens")!)
                        .font(.caption)
                }
                SecureField(account == nil ? L10n.text("粘贴 Token") : L10n.text("留空沿用已保存的 Token"), text: $token)
                Text(L10n.text("查看构建请在个人资料中创建 Token，并限定到该账号。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup(L10n.text("Token 需要哪些权限？"), isExpanded: $permissions) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.text("Worker 列表与部署　Account · Workers Scripts Read"))
                    Text(L10n.text("Git 构建　Account · Workers Builds Configuration Read（Workers CI Read）"))
                    Text(L10n.text("R2 存储桶　Account · Workers R2 Storage Metadata Read 或 Workers R2 Storage Read"))
                    Text(L10n.text("列出站点　Zone · Zone Read"))
                    Text(L10n.text("新增 DNS 区域　Zone · Zone Edit，资源范围需覆盖新区域"))
                    Text(L10n.text("DNS 记录　Zone · DNS Read，编辑时使用 DNS Edit"))
                    Text(L10n.text("Worker 自定义域名　绑定时需要 Workers Scripts Edit 和目标区域的 Workers Routes Write"))
                }.font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            if let problem {
                Text(L10n.message(problem)).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                if sheet {
                    Button(L10n.text("取消"), action: finish).keyboardShortcut(.cancelAction).disabled(busy)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(busy ? L10n.text("正在验证…") : L10n.text("验证并保存")) {
                    busy = true
                    problem = nil
                    Task { @MainActor in
                        defer { busy = false }
                        do {
                            try await desk.save(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                id: trimmedID, newToken: token.trimmingCharacters(in: .whitespacesAndNewlines),
                                                editing: account != nil)
                            token = ""
                            finish()
                        } catch { problem = error.localizedDescription }
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(busy || !validID || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (account == nil && token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }.textFieldStyle(.roundedBorder).controlSize(.large)
            .interactiveDismissDisabled(busy)
    }
}
