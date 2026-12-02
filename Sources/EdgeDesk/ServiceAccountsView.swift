import CloudCore
import SwiftUI

private struct ServiceEditor: Identifiable {
    let id = UUID()
    let kind: ServiceKind
    var profile: ServiceProfile?
    var config = ServiceConfig()
    var hasKey = false
    var recoveryMessage: String?
}

struct ServiceAccountsView: View {
    @ObservedObject var services: ExternalServices
    @State private var editor: ServiceEditor?
    @State private var inspecting: ServiceProfile?
    @State private var removing: ServiceProfile?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let problem { Text(problem).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
                ForEach(ServiceKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(kind.title, systemImage: kind.symbol).font(.headline)
                            Spacer()
                            Button { editor = ServiceEditor(kind: kind) } label: {
                                Label("添加连接", systemImage: "plus")
                            }.controlSize(.small).accessibilityLabel("添加 \(kind.title) 连接")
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
        .sheet(item: $editor) { draft in ServiceConnectionForm(services: services, editor: draft) }
        .sheet(item: $inspecting) { profile in ServiceInventory(services: services, profile: profile) }
        .alert("移除本机连接？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { profile in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                do { try services.remove(profile); problem = nil } catch { problem = error.localizedDescription }
            }
        } message: { profile in Text("将从 EdgeDesk 移除「\(profile.name)」及其本机凭据。") }
    }

    private func emptyLabel(_ kind: ServiceKind) -> String {
        switch kind {
        case .neon: return "连接账号后查看 Postgres 项目、版本和区域。"
        case .upstash: return "连接账号后查看 Redis 数据库和部署区域。"
        case .custom: return "从 HTTPS JSON 接口选取名称和摘要字段。"
        }
    }

    private func accountRow(_ profile: ServiceProfile) -> some View {
        HStack(spacing: 10) {
            Button { inspecting = profile } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text("查看\(profile.kind.resourceTitle)").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("查看 \(profile.name) 的\(profile.kind.resourceTitle)")
            if services.current(profile.kind)?.id == profile.id {
                Label("当前", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accentColor)
            } else {
                Button("切换") { services.select(profile) }.controlSize(.small)
            }
            Menu {
                Button("编辑连接") {
                    do {
                        let info = try services.editingConfig(profile)
                        editor = ServiceEditor(kind: profile.kind, profile: profile, config: info.config, hasKey: info.hasKey)
                        problem = nil
                    } catch {
                        editor = ServiceEditor(kind: profile.kind, profile: profile,
                                               recoveryMessage: "无法读取已存凭据。可以重新填写连接参数和密钥。")
                    }
                }
                Button("从此 Mac 移除", role: .destructive) { removing = profile }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("管理 \(profile.name)")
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
    @State private var busy = false
    @State private var problem: String?
    private var kind: ServiceKind { editor.kind }

    init(services: ExternalServices, editor: ServiceEditor) {
        self.services = services
        self.editor = editor
        _name = State(initialValue: editor.profile?.name ?? "")
        _config = State(initialValue: editor.config)
        _usesKey = State(initialValue: editor.hasKey || editor.recoveryMessage != nil || editor.kind != .custom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("\(editor.profile == nil ? "添加" : "编辑") \(kind.title) 连接", systemImage: kind.symbol)
                .font(.title3.weight(.semibold)).padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = editor.recoveryMessage { Text(message).font(.callout).foregroundStyle(.secondary) }
                    field("本机显示名称") { TextField("例如，生产环境", text: $name) }
                    switch kind {
                    case .neon:
                        field("组织 ID") { TextField("组织密钥可留空", text: $config.organizationID) }
                        Text("个人密钥访问组织项目时，请填写该组织的 ID。")
                            .font(.caption).foregroundStyle(.secondary)
                    case .upstash:
                        field("Upstash 账号邮箱") { TextField("name@example.com", text: $config.email) }
                    case .custom:
                        field("HTTPS 接口地址") { TextField("https://api.example.com/status", text: $config.endpoint) }
                        field("JSON 列表路径") { TextField("例如 data.items，根数组可留空", text: $config.listPath) }
                        HStack {
                            field("名称字段") { TextField("例如 name", text: $config.namePath) }
                            field("摘要字段（可选）") { TextField("例如 status", text: $config.detailPath) }
                        }
                        Picker("认证方式", selection: $usesKey) {
                            Text("公开访问").tag(false)
                            Text("API Key").tag(true)
                        }.pickerStyle(.segmented)
                        if usesKey {
                            field("认证请求头") { TextField("Authorization 或 X-API-Key", text: $config.keyHeader) }
                            Text("Authorization 使用 Bearer，其它密钥头直接传递所填密钥。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if usesKey {
                        field(kind == .upstash ? "Developer API Key" : "API Key") {
                            SecureField(editor.hasKey ? "留空沿用已保存的密钥" : "粘贴密钥", text: $apiKey)
                        }
                    }
                    if kind == .neon {
                        Link("打开 Neon 控制台创建 API Key ↗", destination: URL(string: "https://console.neon.tech/")!)
                    } else if kind == .upstash {
                        Link("打开 Upstash 控制台 ↗", destination: URL(string: "https://console.upstash.com/")!)
                        Text("在 Account › Developer API 创建 Read Only 密钥。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let problem { Text(problem).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(18).textFieldStyle(.roundedBorder)
                .disabled(busy)
            }
            Divider()
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(busy ? "正在验证…" : "验证并保存") {
                    busy = true
                    problem = nil
                    Task { @MainActor in
                        defer { busy = false }
                        do {
                            let key: String? = !usesKey ? "" : apiKey.isEmpty ? nil : apiKey
                            try await services.save(existing: editor.profile, name: name, kind: kind, config: config, replacementKey: key)
                            apiKey = ""
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!canSave || busy)
            }.padding(14)
        }.frame(width: 426, height: kind == .custom ? 432 : 375).interactiveDismissDisabled(busy)
    }

    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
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
    private var snapshot: ServiceSnapshot { services.snapshots[profile.id] ?? ServiceSnapshot() }

    var body: some View {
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
                    .disabled(snapshot.loading).accessibilityLabel("刷新\(profile.kind.resourceTitle)")
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(15)
            Divider()
            if let error = snapshot.error { Text(error).foregroundStyle(.red).textSelection(.enabled).padding(12) }
            if !snapshot.resources.isEmpty {
                List(snapshot.resources) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name).fontWeight(.medium).lineLimit(1)
                            if !row.detail.isEmpty { Text(row.detail).font(.caption).foregroundStyle(.secondary) }
                        }.textSelection(.enabled)
                        Spacer()
                        if let url = row.url {
                            Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                                .accessibilityLabel("在控制台打开 \(row.name)")
                        }
                    }.padding(.vertical, 3)
                }.listStyle(.inset)
            } else {
                Text(snapshot.loading ? "正在读取…" : snapshot.error == nil ? "没有可见的\(profile.kind.resourceTitle)" : "暂时无法读取\(profile.kind.resourceTitle)")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let updated = snapshot.updated {
                Divider()
                Text("最近更新 \(updated.formatted(date: .omitted, time: .standard)) · \(snapshot.resources.count) 个\(profile.kind.resourceTitle)")
                    .font(.caption).foregroundStyle(.secondary).padding(10)
            }
        }.frame(width: 450, height: 350).task(id: profile.id) { await services.refresh(profile.id) }
    }
}
