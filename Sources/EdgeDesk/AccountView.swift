import SwiftUI

struct AccountView: View {
    @ObservedObject var desk: Desk
    @State private var editing: Account?
    @State private var reconnecting: Account?
    @State private var adding = false
    @State private var removing: Account?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Label(desk.profiles.isEmpty ? "连接 Cloudflare" : "已连接账号（\(desk.profiles.count)）",
                          systemImage: desk.profiles.isEmpty ? "person.crop.circle.badge.plus" : "person.2")
                        .font(.headline)
                    Spacer()
                    if !desk.profiles.isEmpty {
                        Button { adding = true } label: { Label("添加账号", systemImage: "plus") }
                    }
                }
                if let issue = desk.credentialProblem ?? problem {
                    Text(issue).foregroundStyle(.red).textSelection(.enabled)
                }
                if desk.profiles.isEmpty {
                    ConnectAccount(desk: desk) {}
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.background, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, lineWidth: 0.5) }
                } else {
                    ForEach(desk.profiles) { account in
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.square").font(.title2)
                                .foregroundStyle(.secondary).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(account.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                Text(account.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                Text(account.grantKey == nil ? "个人 Token" : (account.management == true ? "浏览器授权 · 管理域名" : "浏览器授权 · 只查看"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if desk.current?.id == account.id {
                                Label("当前", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                            } else {
                                Button("切换") { desk.select(account) }
                            }
                            Menu {
                                Button(account.grantKey == nil ? "改用浏览器授权" : "重新授权或更改权限") { reconnecting = account }
                                if account.grantKey == nil {
                                    Button("编辑账号或 Token") { editing = account }
                                }
                                Button("从此 Mac 移除", role: .destructive) { removing = account }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("管理 \(account.name)")
                        }.padding(12)
                            .background(.background, in: RoundedRectangle(cornerRadius: 10))
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, lineWidth: 0.5) }
                    }
                }
            }.padding(28).frame(maxWidth: 780, alignment: .leading)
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
        .alert("从此 Mac 移除 \(removing?.name ?? "")？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { account in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                do { try desk.remove(account) } catch { problem = error.localizedDescription }
            }
        } message: { _ in Text("此账号将从 EdgeDesk 移除。若同次授权的其他账号仍在使用，凭据会为它们保留。") }
    }

    private func formSheet(_ account: Account?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(account == nil ? "添加 Cloudflare 账号" : "编辑 Cloudflare 账号")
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
            Text("每个账号使用独立的个人 API Token，保存在这台 Mac 的登录钥匙串中。")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("本机显示名称").font(.headline)
                TextField("例如 工作账号", text: $name)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Account ID").font(.headline)
                    Link("查找账号 ID", destination: URL(string: "https://developers.cloudflare.com/fundamentals/account/find-account-and-zone-ids/")!)
                        .font(.caption)
                }
                TextField("32 位账号 ID", text: $id).disabled(account != nil)
                if !trimmedID.isEmpty && !validID { Text("Account ID 应为 32 位十六进制字符。").font(.caption).foregroundStyle(.orange) }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("个人 API Token").font(.headline)
                    Link("创建 Token", destination: URL(string: "https://dash.cloudflare.com/profile/api-tokens")!)
                        .font(.caption)
                }
                SecureField(account == nil ? "粘贴 Token" : "留空沿用已保存的 Token", text: $token)
                Text("查看构建请在个人资料中创建 Token，并限定到该账号。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Token 需要哪些权限？", isExpanded: $permissions) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Worker 列表与部署　Account · Workers Scripts Read")
                    Text("Git 构建　Account · Workers Builds Configuration Read（Workers CI Read）")
                    Text("列出站点　Zone · Zone Read")
                    Text("新增 DNS 区域　Zone · Zone Edit，资源范围需覆盖新区域")
                    Text("DNS 记录　Zone · DNS Read，编辑时使用 DNS Edit")
                    Text("Worker 自定义域名　绑定时需要 Workers Scripts Edit 和目标区域的 Workers Routes Write")
                }.font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                if sheet {
                    Button("取消", action: finish).keyboardShortcut(.cancelAction).disabled(busy)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(busy ? "正在验证…" : "验证并保存") {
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
