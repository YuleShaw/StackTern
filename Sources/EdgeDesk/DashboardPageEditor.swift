import CloudCore
import SwiftUI

struct DashboardPageEditor: View {
    @ObservedObject var desk: Desk
    @ObservedObject var services: ExternalServices
    @ObservedObject var store: DashboardStore
    @State var draft: DashboardPage
    @State private var selected: DashboardSource?
    @State private var search = ""
    @State private var confirmingDelete = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var sources: [DashboardSource] {
        desk.profiles.map { .cloudflare($0.id) } + services.profiles.map { .service($0.id) }
    }

    private func name(for source: DashboardSource) -> String {
        switch source {
        case .cloudflare(let id):
            return desk.profiles.first { $0.id == id }.map { "Cloudflare · \($0.name)" } ?? "Cloudflare（已移除）"
        case .service(let id):
            return services.profiles.first { $0.id == id }.map { "\($0.kind.title) · \($0.name)" } ?? "服务连接（已移除）"
        }
    }

    private var selection: DashboardSource? { selected.flatMap { sources.contains($0) ? $0 : nil } ?? sources.first }
    private var existing: Bool { store.pages.contains(where: { $0.id == draft.id }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(existing ? "编辑页面" : "新建页面").font(.title3.weight(.semibold))
                .padding(.horizontal, 18).frame(height: 47)
            Divider()
            HStack(spacing: 10) {
                Text("页面名称").font(.callout)
                TextField("例如：生产环境", text: $draft.name)
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    if !sources.isEmpty {
                        Picker("账号", selection: Binding(get: { selection }, set: { selected = $0; search = "" })) {
                            ForEach(sources, id: \.self) { source in
                                Text(name(for: source)).tag(Optional(source))
                            }
                        }
                        .lineLimit(1).accessibilityLabel("选择资源账号")
                        TextField("筛选资源", text: $search).textFieldStyle(.roundedBorder)
                        if let source = selection {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    pinToggle("账号概览", pin: DashboardPin(source: source, resourceID: nil))
                                    Divider()
                                    available(source)
                                }.padding(.vertical, 3)
                            }
                        }
                    } else {
                        Text("请先在账号管理中连接服务。").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("已关联 · \(draft.pins.count)").font(.headline)
                    if draft.pins.isEmpty {
                        Text("从左侧选择账号概览或单项资源。").font(.callout).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(draft.pins, id: \.self) { pin in
                                    HStack(spacing: 4) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(label(for: pin)).font(.callout).lineLimit(1).truncationMode(.middle)
                                            Text(name(for: pin.source)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        Button { draft.pins.removeAll { $0 == pin } } label: {
                                            Image(systemName: "xmark.circle")
                                        }
                                        .buttonStyle(.borderless).accessibilityLabel("取消关联 \(label(for: pin))")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(12).frame(minWidth: 165, idealWidth: 205, maxWidth: 235, maxHeight: .infinity, alignment: .topLeading)
                .background(.bar)
            }
            Divider()
            if let error { Text(error).font(.callout).foregroundStyle(.red).padding(.horizontal, 14).padding(.top, 5) }
            HStack {
                if existing {
                    Button("删除页面", role: .destructive) { confirmingDelete = true }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do { try store.save(draft); dismiss() } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction).disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
        }
        .frame(minWidth: 425, idealWidth: 565, minHeight: 320, idealHeight: 410)
        .alert("删除「\(draft.name)」？", isPresented: $confirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除页面", role: .destructive) {
                do { try store.remove(draft.id); dismiss() } catch { self.error = error.localizedDescription }
            }
        } message: { Text("云资源和账号会继续保留。") }
    }

    private func label(for pin: DashboardPin) -> String {
        guard let id = pin.resourceID else { return "账号概览" }
        if case .service(let profileID) = pin.source {
            return services.snapshots[profileID]?.resources.first(where: { $0.id == id })?.name ?? id
        }
        return id
    }

    @ViewBuilder private func available(_ source: DashboardSource) -> some View {
        switch source {
        case .cloudflare(let id):
            CloudPinOptions(model: desk.workerModel(for: id), query: search) { worker in
                pinToggle(worker.name, pin: DashboardPin(source: source, resourceID: worker.id))
            }
            .task(id: id) {
                if desk.workerModel(for: id).lastUpdated == nil { await desk.refreshWorkers(for: id) }
            }
        case .service(let id):
            let snapshot = services.snapshots[id]
            if let issue = snapshot?.error { Text(issue).font(.caption).foregroundStyle(.orange) }
            if snapshot?.loading == true { ProgressView().controlSize(.small) }
            let filtered = (snapshot?.resources ?? []).filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            if filtered.isEmpty && snapshot?.updated != nil { Text("没有匹配的资源").font(.caption).foregroundStyle(.secondary) }
            ForEach(filtered) { resource in
                pinToggle(resource.name, pin: DashboardPin(source: source, resourceID: resource.id))
            }
            Color.clear.frame(height: 0).task(id: id) {
                if services.snapshots[id]?.updated == nil { await services.refresh(id) }
            }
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

private struct CloudPinOptions<Row: View>: View {
    @ObservedObject var model: WorkersModel
    let query: String
    @ViewBuilder let row: (WorkerScript) -> Row
    var body: some View {
        if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
        if model.loading { ProgressView().controlSize(.small) }
        let filtered = model.workers.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        if filtered.isEmpty && model.lastUpdated != nil { Text("没有匹配的 Worker").font(.caption).foregroundStyle(.secondary) }
        ForEach(filtered) { row($0) }
    }
}
