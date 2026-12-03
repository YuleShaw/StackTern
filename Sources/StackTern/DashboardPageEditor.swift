import CloudCore
import SwiftUI

struct DashboardPageEditor: View {
    @ObservedObject var desk: Desk
    @ObservedObject var services: ExternalServices
    @ObservedObject var store: DashboardStore
    @State var draft: DashboardPage
    let isHome: Bool
    @State private var selected: DashboardSource?
    @State private var inventoryKind: CFInventoryKind?
    @State private var search = ""
    @State private var reviewing = false
    @State private var confirmingDelete = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var accounts: [DashboardSource] {
        desk.profiles.map { .cloudflare($0.id) } + services.profiles.map { .service($0.id) }
    }

    private var selectedAccount: DashboardSource? {
        selected.flatMap { accounts.contains($0) ? $0 : nil } ?? accounts.first
    }

    private var source: DashboardSource? {
        if case .cloudflare(let id) = selectedAccount, let inventoryKind { return .inventory(id, inventoryKind) }
        return selectedAccount
    }

    private var existing: Bool { store.pages.contains(where: { $0.id == draft.id }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isHome ? L10n.text("编辑首页") : existing ? L10n.text("编辑页面") : L10n.text("新建页面")).font(.title3.weight(.semibold))
                Spacer()
                Button(reviewing ? L10n.text("返回资源列表") : L10n.text("查看已选（\(draft.pins.count)）")) { reviewing.toggle() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 18).frame(height: 45)
            Divider()
            if !isHome {
                HStack(spacing: 10) {
                    Text(L10n.text("页面名称")).font(.callout)
                    TextField(L10n.text("例如：StackTern"), text: $draft.name)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                Divider()
            }
            if reviewing {
                chosenResources
            } else {
                HStack(spacing: 0) {
                    accountList.frame(minWidth: 148, idealWidth: 176, maxWidth: 196)
                    Divider()
                    if let source {
                        VStack(alignment: .leading, spacing: 8) {
                            if case .cloudflare = selectedAccount {
                                Picker(L10n.text("资源列表"), selection: $inventoryKind) {
                                    Text("Workers").tag(Optional<CFInventoryKind>.none)
                                    ForEach([CFInventoryKind.r2, .zones, .domains], id: \.self) { kind in
                                        Text(kind.title).tag(Optional(kind))
                                    }
                                    Section(L10n.text("其他 R2 管辖区")) {
                                        ForEach([CFInventoryKind.r2EU, .r2US, .r2FedRAMP, .r2FedRAMPHigh], id: \.self) { kind in
                                            Text(kind.title).tag(Optional(kind))
                                        }
                                    }
                                }
                                .onChange(of: inventoryKind) { _, _ in search = "" }
                            }
                            TextField(L10n.text("筛选资源名称"), text: $search).textFieldStyle(.roundedBorder)
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    available(source)
                                }
                                .padding(.bottom, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        Text(L10n.text("请先在「服务连接」中添加账号。")).font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            Divider()
            if let error { Text(L10n.message(error)).font(.callout).foregroundStyle(.red).padding(.horizontal, 14).padding(.top, 5) }
            HStack {
                if isHome && store.homePins != nil {
                    Button(L10n.text("恢复自动首页")) {
                        do { try store.updateHome(nil); dismiss() } catch { self.error = error.localizedDescription }
                    }
                } else if existing {
                    Button(L10n.text("删除页面"), role: .destructive) { confirmingDelete = true }
                }
                Spacer()
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("保存")) {
                    do {
                        if isHome { try store.updateHome(draft.pins) } else { try store.save(draft) }
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction).disabled(!isHome && draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
        }
        .frame(minWidth: 480, idealWidth: 620, minHeight: 342, idealHeight: 435)
        .alert(L10n.text("删除「\(draft.name)」？"), isPresented: $confirmingDelete) {
            Button(L10n.text("取消"), role: .cancel) {}
            Button(L10n.text("删除页面"), role: .destructive) {
                do { try store.remove(draft.id); dismiss() } catch { self.error = error.localizedDescription }
            }
        } message: { Text(L10n.text("云资源和账号会继续保留。")) }
    }

    private var accountList: some View {
        List(selection: Binding(get: { selectedAccount }, set: {
            guard let account = $0 else { return }
            selected = account
            inventoryKind = nil
            search = ""
        })) {
            if !desk.profiles.isEmpty {
                Section("Cloudflare") {
                    ForEach(desk.profiles) { account in
                        Text(account.name).lineLimit(1).tag(DashboardSource.cloudflare(account.id))
                    }
                }
            }
            ForEach(ServiceKind.allCases, id: \.self) { kind in
                let profiles = services.profiles.filter { $0.kind == kind }
                if !profiles.isEmpty {
                    Section(kind.title) {
                        ForEach(profiles) { profile in
                            Text(profile.name).lineLimit(1).tag(DashboardSource.service(profile.id))
                        }
                    }
                }
            }
        }.listStyle(.sidebar).accessibilityLabel(L10n.text("选择服务账号"))
    }

    private var chosenResources: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if draft.pins.isEmpty { Text(L10n.text("尚未选择资源")).font(.callout).foregroundStyle(.secondary) }
                ForEach(draft.pins, id: \.self) { pin in
                    let label = label(for: pin)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(label).font(.callout).lineLimit(1).truncationMode(.middle)
                            Text(name(for: pin.source)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { draft.pins.removeAll { $0 == pin } } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless).accessibilityLabel(L10n.text("取消关联 ") + label)
                    }
                    Divider()
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func name(for source: DashboardSource) -> String {
        switch source {
        case .cloudflare(let id):
            return "Workers · " + (desk.profiles.first { $0.id == id }?.name ?? L10n.text("已移除账号"))
        case .inventory(let id, let kind):
            return kind.title + " · " + (desk.profiles.first { $0.id == id }?.name ?? L10n.text("已移除账号"))
        case .service(let id):
            return services.profiles.first { $0.id == id }.map { $0.kind.title + " · " + $0.name } ?? L10n.text("已移除连接")
        }
    }

    private func label(for pin: DashboardPin) -> String {
        guard let id = pin.resourceID else { return L10n.text("资源概览") }
        switch pin.source {
        case .service(let profile):
            return services.snapshots[profile]?.resources.first { $0.id == id }?.name ?? id
        case .inventory(let account, let kind):
            return desk.inventory(for: account, kind: kind).items.first { $0.id == id }?.name ?? id
        case .cloudflare:
            return id
        }
    }

    @ViewBuilder private func available(_ source: DashboardSource) -> some View {
        switch source {
        case .cloudflare(let id):
            WorkerOptions(model: desk.workerModel(for: id)) { rows, loading, error in options(source, rows, loading, error) }
                .task(id: id) {
                    if desk.workerModel(for: id).lastUpdated == nil { await desk.refreshWorkers(for: id) }
                }
        case .inventory(let id, let kind):
            InventoryOptions(model: desk.inventory(for: id, kind: kind)) { rows, loading, error in options(source, rows, loading, error) }
                .task(id: source) {
                    if desk.inventory(for: id, kind: kind).updated == nil { await desk.refreshInventory(for: id, kind: kind) }
                }
        case .service(let id):
            let snapshot = services.snapshots[id]
            let isRouter = services.profiles.first { $0.id == id }?.kind == .router
            let router = services.routerSnapshot(for: id)
            let rows = (router?.resources ?? snapshot?.resources ?? []).map {
                Choice(id: $0.id, name: $0.name, section: isRouter ? RouterResourceSection.category(of: $0.id) : nil)
            }
            let issue = snapshot?.error ?? router.flatMap { $0.issues.isEmpty ? nil : $0.issues.map(L10n.message).joined(separator: " · ") }
            VStack(alignment: .leading, spacing: 8) {
                if isRouter, issue != nil {
                    Button(L10n.text("重试读取")) { Task { await services.refresh(id) } }
                        .controlSize(.small).disabled(snapshot?.loading == true)
                }
                options(source, rows, snapshot?.loading ?? true, issue,
                        lastRead: snapshot?.error == nil ? nil : snapshot?.updated)
            }
            .task(id: id) { if services.snapshots[id]?.updated == nil { await services.refresh(id) } }
        }
    }

    private func options(_ source: DashboardSource, _ rows: [Choice], _ loading: Bool, _ issue: String?, lastRead: Date? = nil) -> some View {
        let visible = rows.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        return VStack(alignment: .leading, spacing: 8) {
            pinToggle(L10n.text("资源概览"), pin: DashboardPin(source: source, resourceID: nil))
            Divider()
            if let issue {
                let detail = L10n.message(issue)
                let text = lastRead.map { L10n.text("显示上次结果（\($0.appFormatted(date: .omitted, time: .shortened))）· \(detail)") } ?? detail
                Text(text).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            if loading { ProgressView().controlSize(.small) }
            if !visible.isEmpty {
                Button(L10n.text("全选当前结果（\(visible.count)）")) {
                    let known = Set(draft.pins)
                    draft.pins += visible.map { DashboardPin(source: source, resourceID: $0.id) }.filter { !known.contains($0) }
                }.buttonStyle(.borderless).font(.caption)
            } else if !loading && issue == nil {
                Text(L10n.text("没有匹配的资源")).font(.caption).foregroundStyle(.secondary)
            }
            if visible.contains(where: { $0.section != nil }) {
                ForEach(RouterResourceSection.allCases, id: \.self) { section in
                    let matches = visible.filter { $0.section == section }
                    if !matches.isEmpty {
                        Text(section.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        resourceChoices(matches, source: source)
                    }
                }
            } else {
                resourceChoices(visible, source: source)
            }
        }
    }

    private func resourceChoices(_ rows: [Choice], source: DashboardSource) -> some View {
        ForEach(rows) { row in
            pinToggle(row.name, pin: DashboardPin(source: source, resourceID: row.id))
        }
    }

    private func pinToggle(_ label: String, pin: DashboardPin) -> some View {
        Toggle(label, isOn: Binding(
            get: { draft.pins.contains(pin) },
            set: { on in
                if on && !draft.pins.contains(pin) { draft.pins.append(pin) }
                else if !on { draft.pins.removeAll { $0 == pin } }
            }))
            .toggleStyle(.checkbox).font(.callout).lineLimit(1).truncationMode(.middle).help(label)
    }
}

private struct Choice: Identifiable {
    let id: String
    let name: String
    var section: RouterResourceSection? = nil
}

private struct WorkerOptions<Content: View>: View {
    @ObservedObject var model: WorkersModel
    @ViewBuilder var content: ([Choice], Bool, String?) -> Content
    var body: some View { content(model.workers.map { Choice(id: $0.id, name: $0.name) }, model.loading, model.error) }
}

private struct InventoryOptions<Content: View>: View {
    @ObservedObject var model: CFInventoryModel
    @ViewBuilder var content: ([Choice], Bool, String?) -> Content
    var body: some View { content(model.items.map { Choice(id: $0.id, name: $0.name) }, model.loading, model.error) }
}
