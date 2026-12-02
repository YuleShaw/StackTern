import SwiftUI
import CloudCore

struct DomainsView: View {
    let client: CFClient
    let workerNames: [String]
    @State private var showBindings = false
    @State private var revision = 0
    @State private var zones: [DNSZone] = []
    @State private var zoneError: String?
    @State private var zoneID = ""
    @State private var loadingZones = true
    @State private var addingZone = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !client.allowsChanges {
                Label(L10n.text("当前为只读。要修改域名，请在「账号」中重新授权并选择「管理域名」。"),
                      systemImage: "lock").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Picker(L10n.text("资源"), selection: $showBindings) {
                    Text(L10n.text("DNS 记录")).tag(false)
                    Text(L10n.text("Worker 自定义域名")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)
                Spacer()
                if !showBindings {
                    Button { addingZone = true } label: { Label(L10n.text("新增域名区域"), systemImage: "plus") }
                        .disabled(!client.allowsChanges)
                }
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .help(L10n.text("刷新域名列表")).accessibilityLabel(L10n.text("刷新域名列表"))
            }
            if let zoneError {
                Label(L10n.text("域名区域读取失败 · ") + L10n.message(zoneError), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
            }
            if showBindings {
                BindingList(client: client, zones: zones, workerNames: workerNames, refresh: revision)
            } else if loadingZones && zones.isEmpty {
                ProgressView(L10n.text("正在读取域名区域…"))
            } else if zones.isEmpty {
                if zoneError == nil {
                    ContentUnavailableView(L10n.text("当前账号没有可见的区域"), systemImage: "globe",
                        description: Text(L10n.text("请检查账号授权的 Zone 读取权限和区域范围。")))
                }
            } else {
                Picker(L10n.text("域名区域"), selection: $zoneID) {
                    ForEach(zones) { Text($0.name).tag($0.id) }
                }
                if let zone = zones.first(where: { $0.id == zoneID }) {
                    if zone.status != "active" { ZoneStatus(zone: zone) }
                    DNSList(client: client, zone: zone, refresh: revision).id(zone.id)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .sheet(isPresented: $addingZone) {
            ZoneAdder(client: client) { newZone in
                zones.removeAll { $0.id == newZone.id }
                zones.append(newZone)
                zones.sort { $0.name < $1.name }
                zoneID = newZone.id
                zoneError = nil
            }
        }
        .task(id: revision) {
            loadingZones = true
            do {
                let result = try await client.dnsZones()
                try Task.checkCancellation()
                zones = result
                if !result.contains(where: { $0.id == zoneID }) { zoneID = result.first?.id ?? "" }
                zoneError = nil
            } catch {
                guard !Task.isCancelled else { return }
                zones = []
                zoneError = error.localizedDescription
            }
            loadingZones = false
        }
    }
}

private struct ZoneStatus: View {
    let zone: DNSZone
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(zone.name) · \(zone.status)").font(.callout.weight(.semibold))
            if zone.status == "pending", zone.type == "full" {
                Text(L10n.text("待激活。请先核对 DNS 记录，再到域名注册商处设置以下名称服务器。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let servers = zone.name_servers, !servers.isEmpty {
                Text(servers.joined(separator: "    ")).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
}

private struct ZoneAdder: View {
    let client: CFClient
    let didCreate: (DNSZone) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var name: String?
    @State private var created: DNSZone?
    @State private var verified: DNSZone?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(L10n.text("新增域名区域")).font(.title2.bold())
            LabeledContent(L10n.text("账号 ID"), value: client.accountID).font(.caption).foregroundStyle(.secondary)
            if let verified {
                Label(L10n.text("已从 Cloudflare 读回区域"), systemImage: "checkmark.circle")
                ZoneStatus(zone: verified)
            } else if let name {
                LabeledContent(L10n.text("根域名"), value: name)
                LabeledContent(L10n.text("接入类型"), value: L10n.text("完整 DNS 托管"))
            } else {
                TextField(L10n.text("已持有的根域名，例如 example.com"), text: $input).textFieldStyle(.roundedBorder)
            }
            if let error { Text(L10n.message(error)).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button(created == nil ? L10n.text("取消") : L10n.text("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if name != nil && created == nil { Button(L10n.text("返回编辑")) { name = nil; error = nil } }
                if verified == nil {
                    Button(name == nil ? L10n.text("预览区域") : (created == nil ? L10n.text("确认新增") : L10n.text("重新读取"))) {
                        if let name {
                            busy = true
                            Task {
                                defer { busy = false }
                                do {
                                    let zone: DNSZone
                                    if let created { zone = created }
                                    else {
                                        zone = try await client.createDNSZone(name: name)
                                        created = zone
                                        didCreate(zone)
                                    }
                                    let detail = try await client.readDNSZone(zone)
                                    verified = detail
                                    didCreate(detail)
                                    error = nil
                                } catch {
                                    self.error = created == nil ? domainWriteMessage(error) : L10n.text("区域已创建，回读失败。\(L10n.message(error.localizedDescription))")
                                }
                            }
                        } else {
                            let host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
                            guard labels.count >= 2, host.utf8.count <= 253, labels.allSatisfy({ label in
                                !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                                    && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                            }) else { error = L10n.text("请输入完整的域名，例如 example.com。"); return }
                            name = host
                            error = nil
                        }
                    }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .disabled(busy).interactiveDismissDisabled(busy)
        .padding(24).frame(width: 470)
    }
}

private struct DomainEditorTarget<Item>: Identifiable {
    let id = UUID()
    let item: Item?
}

private struct DomainResultList<Item: Identifiable, ItemRow: View>: View {
    let items: [Item]
    let loading: Bool
    let error: String?
    let emptyTitle: String
    @ViewBuilder let row: (Item) -> ItemRow

    var body: some View {
        if let error {
            Text(L10n.message(error)).foregroundStyle(.red).textSelection(.enabled)
        } else if loading {
            ProgressView(L10n.text("正在读取…"))
        } else if items.isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: "globe")
        } else {
            List(items) { item in row(item).padding(.vertical, 3) }
                .listStyle(.inset)
        }
    }
}

private struct DNSList: View {
    let client: CFClient
    let zone: DNSZone
    let refresh: Int
    @State private var records: [DNSRecord] = []
    @State private var loading = true
    @State private var error: String?
    @State private var saved: String?
    @State private var writes = 0
    @State private var editor: DomainEditorTarget<DNSRecord>?
    @State private var lastWrite: DNSRecord?

    var body: some View {
        HStack {
            Text(L10n.text("\(records.count) 条记录")).foregroundStyle(.secondary)
            Spacer()
            Button { editor = DomainEditorTarget(item: nil) } label: {
                Label(L10n.text("新增记录"), systemImage: "plus")
            }.disabled(!client.allowsChanges)
        }
        if let saved { Text(L10n.message(saved)).foregroundStyle(.secondary).font(.caption) }
        DomainResultList(items: records, loading: loading, error: error, emptyTitle: L10n.text("还没有 DNS 记录")) { record in
            HStack(spacing: 10) {
                Text(record.type).font(.system(.caption, design: .monospaced)).frame(width: 55, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.name).fontWeight(.medium).textSelection(.enabled)
                    if let content = record.content {
                        Text(content).foregroundStyle(.secondary).font(.callout).lineLimit(2).textSelection(.enabled)
                    }
                }
                Spacer()
                if record.proxied == true {
                    Image(systemName: "cloud.fill").foregroundStyle(.orange).help(L10n.text("Cloudflare 代理已开启"))
                }
                if EditableDNSKind(rawValue: record.type) != nil {
                    Button(L10n.text("编辑")) { editor = DomainEditorTarget(item: record) }.buttonStyle(.borderless)
                        .disabled(!client.allowsChanges)
                }
            }
        }
        .task(id: [refresh, writes]) {
            loading = true
            error = nil
            do {
                let result = try await client.dnsRecords(in: zone)
                try Task.checkCancellation()
                records = result
                if let lastWrite {
                    saved = result.contains(lastWrite) ? L10n.text("已回读确认 · \(lastWrite.type) \(lastWrite.name)")
                        : L10n.text("写入已受理，列表尚未显示相同的记录，请刷新核对。")
                }
            } catch {
                guard !Task.isCancelled else { return }
                records = []
                if lastWrite != nil { saved = L10n.text("写入已受理，列表回读失败。") }
                self.error = error.localizedDescription
            }
            loading = false
        }
        .sheet(item: $editor) { target in
            DNSEditor(client: client, zone: zone, record: target.item) { record in
                lastWrite = record
                saved = L10n.text("写入已受理，正在回读 \(record.name)…")
                writes += 1
                editor = nil
            }
        }
    }
}

private struct BindingList: View {
    let client: CFClient
    let zones: [DNSZone]
    let workerNames: [String]
    let refresh: Int
    @State private var bindings: [WorkerDomain] = []
    @State private var loading = true
    @State private var error: String?
    @State private var saved: String?
    @State private var writes = 0
    @State private var editor: DomainEditorTarget<WorkerDomain>?
    @State private var lastWrite: WorkerDomain?

    private var activeZones: [DNSZone] { zones.filter { $0.status == "active" } }

    var body: some View {
        HStack {
            Text(L10n.text("\(bindings.count) 个绑定")).foregroundStyle(.secondary)
            Spacer()
            Button { editor = DomainEditorTarget(item: nil) } label: { Label(L10n.text("绑定域名"), systemImage: "plus") }
                .disabled(!client.allowsChanges || activeZones.isEmpty || workerNames.isEmpty || loading || error != nil)
                .help(L10n.text("需要可用的域名区域和 Worker"))
        }
        if let saved { Text(L10n.message(saved)).foregroundStyle(.secondary).font(.caption) }
        DomainResultList(items: bindings, loading: loading, error: error, emptyTitle: L10n.text("还没有 Worker 自定义域名")) { binding in
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(binding.hostname).fontWeight(.medium).textSelection(.enabled)
                    Text(binding.service).foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if binding.enabled == false { Text(L10n.text("仅预览")).foregroundStyle(.secondary).font(.caption) }
                if binding.canChangeService {
                    Button(L10n.text("更换 Worker")) { editor = DomainEditorTarget(item: binding) }
                        .buttonStyle(.borderless)
                        .disabled(!client.allowsChanges || !activeZones.contains { $0.id == binding.zone_id } || workerNames.isEmpty)
                } else if let environment = binding.environment {
                    Text(L10n.text("\(environment) · 只读")).foregroundStyle(.secondary).font(.caption)
                        .help(L10n.text("旧版 Service Environment 绑定请在 Cloudflare 控制台修改"))
                }
            }
        }
        .task(id: [refresh, writes]) {
            loading = true
            error = nil
            do {
                let result = try await client.workerDomains()
                try Task.checkCancellation()
                bindings = result
                if let lastWrite {
                    let confirmed = result.contains {
                        $0.id == lastWrite.id && $0.hostname == lastWrite.hostname && $0.service == lastWrite.service
                    }
                    saved = confirmed ? L10n.text("已回读确认 · \(lastWrite.hostname) → \(lastWrite.service)")
                        : L10n.text("绑定已受理，列表尚未显示目标 Worker，请刷新核对。")
                }
            } catch {
                guard !Task.isCancelled else { return }
                bindings = []
                if lastWrite != nil { saved = L10n.text("绑定已受理，列表回读失败。") }
                self.error = error.localizedDescription
            }
            loading = false
        }
        .sheet(item: $editor) { target in
            BindingEditor(client: client, binding: target.item, zones: activeZones, workerNames: workerNames,
                          knownHostnames: Set(bindings.map { $0.hostname.lowercased() })) { binding in
                lastWrite = binding
                saved = L10n.text("绑定已受理，正在回读 \(binding.hostname)…")
                writes += 1
                editor = nil
            }
        }
    }
}

private struct DNSEditor: View {
    let client: CFClient
    let zone: DNSZone
    let record: DNSRecord?
    let didSave: (DNSRecord) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: EditableDNSKind
    @State private var name: String
    @State private var content: String
    @State private var ttl: String
    @State private var proxied: Bool
    @State private var priority: String
    @State private var preview: DNSRecordChange?
    @State private var error: String?
    @State private var saving = false

    init(client: CFClient, zone: DNSZone, record: DNSRecord?, didSave: @escaping (DNSRecord) -> Void) {
        self.client = client
        self.zone = zone
        self.record = record
        self.didSave = didSave
        _kind = State(initialValue: EditableDNSKind(rawValue: record?.type ?? "") ?? .a)
        _name = State(initialValue: record?.name ?? "")
        _content = State(initialValue: record?.content ?? "")
        _ttl = State(initialValue: String(record?.ttl ?? 1))
        _proxied = State(initialValue: record?.proxied ?? false)
        _priority = State(initialValue: String(record?.priority ?? 10))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(record == nil ? L10n.text("新增 DNS 记录") : L10n.text("编辑 DNS 记录")).font(.title2.bold())
            LabeledContent(L10n.text("区域"), value: zone.name)
            LabeledContent(L10n.text("账号 ID"), value: client.accountID).font(.caption).foregroundStyle(.secondary)
            if let preview {
                Divider()
                LabeledContent(L10n.text("主机名"), value: preview.name)
                LabeledContent(L10n.text("类型"), value: preview.type)
                LabeledContent(L10n.text("记录值")) { ScrollView { Text(preview.content).textSelection(.enabled) }.frame(maxHeight: 90) }
                LabeledContent("TTL", value: preview.ttl == 1 ? L10n.text("自动") : L10n.text("\(preview.ttl) 秒"))
                if let value = preview.proxied { LabeledContent(L10n.text("Cloudflare 代理"), value: value ? L10n.text("开启") : L10n.text("关闭")) }
                if let value = preview.priority { LabeledContent(L10n.text("优先级"), value: String(value)) }
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                    GridRow {
                        Text(L10n.text("类型"))
                        Picker(L10n.text("类型"), selection: $kind) {
                            ForEach(EditableDNSKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().disabled(record != nil)
                    }
                    GridRow { Text(L10n.text("主机名")); TextField(L10n.text("www.\(zone.name) 或 @"), text: $name) }
                    GridRow { Text(L10n.text("记录值")); TextField(L10n.text("记录内容"), text: $content, axis: .vertical).lineLimit(1...4) }
                    if kind == .mx {
                        GridRow { Text(L10n.text("优先级")); TextField("10", text: $priority) }
                    }
                    if kind.supportsProxy {
                        GridRow {
                            Text(L10n.text("代理"))
                            Toggle(L10n.text("通过 Cloudflare 代理"), isOn: $proxied)
                                .disabled(record?.proxiable == false)
                        }
                    }
                    GridRow {
                        Text("TTL")
                        if kind.supportsProxy && proxied { Text(L10n.text("自动")) }
                        else { TextField(L10n.text("秒，1 为自动"), text: $ttl) }
                    }
                }.textFieldStyle(.roundedBorder)
            }
            if let error { Text(L10n.message(error)).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if preview != nil { Button(L10n.text("返回编辑")) { preview = nil; error = nil } }
                Button(preview == nil ? L10n.text("预览变更") : (saving ? L10n.text("正在保存…") : L10n.text("确认保存"))) {
                    if let preview {
                        saving = true
                        Task {
                            do { didSave(try await client.saveDNS(preview, in: zone, recordID: record?.id)) }
                            catch { self.error = domainWriteMessage(error); saving = false }
                        }
                    } else {
                        do {
                            preview = try DNSRecordChange(kind: kind, name: name, zoneName: zone.name, content: content,
                                                          ttl: Int(ttl) ?? 0, proxied: proxied, priority: Int(priority))
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .disabled(saving).interactiveDismissDisabled(saving)
        .padding(24).frame(width: 460)
    }
}

private struct BindingEditor: View {
    let client: CFClient
    let binding: WorkerDomain?
    let zones: [DNSZone]
    let workerNames: [String]
    let knownHostnames: Set<String>
    let didSave: (WorkerDomain) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoneID: String
    @State private var hostname: String
    @State private var worker: String
    @State private var preview: WorkerDomainChange?
    @State private var error: String?
    @State private var saving = false

    init(client: CFClient, binding: WorkerDomain?, zones: [DNSZone], workerNames: [String],
         knownHostnames: Set<String>, didSave: @escaping (WorkerDomain) -> Void) {
        self.client = client
        self.binding = binding
        self.zones = zones
        self.workerNames = workerNames.sorted()
        self.knownHostnames = knownHostnames
        self.didSave = didSave
        _zoneID = State(initialValue: binding?.zone_id ?? zones.first?.id ?? "")
        _hostname = State(initialValue: binding?.hostname ?? "")
        _worker = State(initialValue: binding?.service ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(binding == nil ? L10n.text("绑定 Worker 自定义域名") : L10n.text("更换域名的 Worker")).font(.title2.bold())
            LabeledContent(L10n.text("账号 ID"), value: client.accountID).font(.caption).foregroundStyle(.secondary)
            if let preview {
                Divider()
                LabeledContent(L10n.text("域名"), value: preview.hostname)
                if let binding { LabeledContent(L10n.text("当前 Worker"), value: binding.service) }
                LabeledContent(L10n.text("目标 Worker"), value: preview.service)
                Text(binding?.enabled == false ? L10n.text("此绑定当前仅用于预览子域名。") : L10n.text("保存后，Cloudflare 会将该主机名的请求路由至目标 Worker。"))
                    .foregroundStyle(.secondary)
            } else {
                Picker(L10n.text("域名区域"), selection: $zoneID) {
                    ForEach(zones) { Text($0.name).tag($0.id) }
                }.disabled(binding != nil)
                LabeledContent(L10n.text("主机名")) {
                    TextField(L10n.text("完整域名或 @"), text: $hostname).textFieldStyle(.roundedBorder).disabled(binding != nil)
                }
                Picker(L10n.text("目标 Worker"), selection: $worker) {
                    Text(L10n.text("选择 Worker")).tag("")
                    ForEach(workerNames, id: \.self) { Text($0).tag($0) }
                }
            }
            if let error { Text(L10n.message(error)).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if preview != nil { Button(L10n.text("返回编辑")) { preview = nil; error = nil } }
                Button(preview == nil ? L10n.text("预览变更") : (saving ? L10n.text("正在保存…") : L10n.text("确认绑定"))) {
                    if let preview {
                        saving = true
                        Task {
                            do { didSave(try await client.saveWorkerDomain(preview)) }
                            catch { self.error = domainWriteMessage(error); saving = false }
                        }
                    } else if let zone = zones.first(where: { $0.id == zoneID }) {
                        do {
                            let change = try WorkerDomainChange(hostname: hostname, service: worker, zone: zone, existing: binding)
                            guard binding != nil || !knownHostnames.contains(change.hostname) else {
                                throw DomainInputError(L10n.text("此域名已绑定 Worker，请从列表选择“更换 Worker”。"))
                            }
                            preview = change
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(worker.isEmpty || worker == binding?.service)
                .keyboardShortcut(.defaultAction)
            }
        }
        .disabled(saving).interactiveDismissDisabled(saving)
        .padding(24).frame(width: 460)
    }
}

private func domainWriteMessage(_ error: Error) -> String {
    if error is URLError || error is DecodingError {
        return L10n.text("\(L10n.message(error.localizedDescription)) 保存结果待确认，请关闭编辑窗口，刷新列表后核对。")
    }
    return error.localizedDescription
}
