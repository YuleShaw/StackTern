import CloudCore
import SwiftUI

struct DashboardView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var store: DashboardStore
    @ObservedObject var services: ExternalServices
    let compact: Bool
    let manage: () -> Void
    let openWorkers: () -> Void
    let openServices: () -> Void
    let openWorker: (Account, WorkerScript) -> Void

    @State private var editing: DashboardPage?

    private var homeSources: [DashboardSource] {
        var sources = desk.current.map { [DashboardSource.cloudflare($0.id)] } ?? []
        for kind in [ServiceKind.neon, .upstash, .custom] {
            if let profile = services.current(kind) { sources.append(.service(profile.id)) }
        }
        return sources
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                selector
                Spacer(minLength: 0)
                if compact {
                    Button(action: manage) { Label("管理页面", systemImage: "slider.horizontal.3") }
                        .buttonStyle(.borderless).font(.caption)
                } else {
                    if let page = store.selected {
                        Button { editing = page } label: { Label("编辑", systemImage: "pencil") }
                    }
                    Button { editing = DashboardPage() } label: { Label("新建页面", systemImage: "plus") }
                }
            }
            .padding(.horizontal, compact ? 12 : 18).frame(height: compact ? 37 : 43)
            Divider()

            let sources = store.selected?.sources ?? homeSources
            if sources.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: store.selected == nil ? "square.stack.3d.up" : "folder")
                        .font(.largeTitle).foregroundStyle(.secondary)
                    Text(store.selected == nil ? "连接账号后即可查看服务概览" : "此页面尚未关联资源")
                        .font(.headline).multilineTextAlignment(.center)
                    if let page = store.selected {
                        Button("选择资源") { if compact { manage() } else { editing = page } }
                    } else {
                        Button("连接服务", action: openServices)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    let cards = ForEach(sources, id: \.self) { source in
                        card(for: source, pins: store.selected?.pins.filter { $0.source == source })
                    }
                    Group {
                        if compact {
                            VStack(alignment: .leading, spacing: 8) { cards }
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12, alignment: .topLeading)],
                                      alignment: .leading, spacing: 12) { cards }
                        }
                    }
                    .padding(compact ? 9 : 16).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $editing) { page in
            DashboardPageEditor(desk: desk, services: services, store: store, draft: page)
        }
    }

    @ViewBuilder private var selector: some View {
        if store.pages.isEmpty {
            if compact {
                Label("首页", systemImage: "house.fill").font(.headline)
            } else {
                Text("当前连接").font(.headline)
            }
        } else if store.pages.count <= 2 {
            ViewThatFits(in: .horizontal) {
                Picker("切换页面", selection: Binding(get: { store.selectedPageID }, set: { store.select($0) })) {
                    Text("首页").tag(Optional<UUID>.none)
                    ForEach(store.pages) { page in Text(page.name).tag(Optional(page.id)) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                pageMenu
            }
        } else {
            pageMenu
        }
    }

    private var pageMenu: some View {
        Menu {
            Button { store.select(nil) } label: {
                Label("首页", systemImage: store.selectedPageID == nil ? "checkmark" : "house")
            }
            ForEach(store.pages) { page in
                Button { store.select(page.id) } label: {
                    Label(page.name, systemImage: page.id == store.selectedPageID ? "checkmark" : "folder")
                }
            }
        } label: {
            Label(store.selected?.name ?? "首页", systemImage: store.selected == nil ? "house.fill" : "folder.fill")
                .lineLimit(1).truncationMode(.middle).font(.headline)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: compact ? 210 : 260, alignment: .leading)
        .accessibilityLabel("切换页面，当前为 \(store.selected?.name ?? "首页")")
    }

    @ViewBuilder private func card(for source: DashboardSource, pins: [DashboardPin]?) -> some View {
        switch source {
        case .cloudflare(let id):
            if let account = desk.profiles.first(where: { $0.id == id }) {
                CloudDashboardCard(desk: desk, account: account, model: desk.workerModel(for: id), pins: pins,
                                   compact: compact, open: {
                    if desk.current?.id != id { desk.select(account) }
                    openWorkers()
                }, openWorker: { worker in
                    openWorker(account, worker)
                })
            } else {
                missingAccount("Cloudflare")
            }
        case .service(let id):
            if let profile = services.profiles.first(where: { $0.id == id }) {
                ServiceDashboardCard(services: services, profile: profile, pins: pins, compact: compact, open: {
                    services.select(profile)
                    openServices()
                })
            } else {
                missingAccount("服务")
            }
        }
    }

    private func missingAccount(_ kind: String) -> some View {
        Label("\(kind)连接已移除 · 编辑页面可取消关联", systemImage: "link.badge.plus")
            .foregroundStyle(.secondary).font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }
}

private struct CardHeader<Switcher: View>: View {
    let provider: String
    let account: String
    let symbol: String
    let tint: Color
    let compact: Bool
    let loading: Bool
    let open: () -> Void
    let refresh: () -> Void
    @ViewBuilder var switcher: () -> Switcher

    var body: some View {
        HStack(spacing: compact ? 7 : 10) {
            Image(systemName: symbol).font(.system(size: compact ? 15 : 18, weight: .medium))
                .frame(width: compact ? 28 : 34, height: compact ? 28 : 34)
                .foregroundStyle(tint).background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider).font(.headline)
                    Text(account).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            switcher()
            if loading { ProgressView().controlSize(.mini) }
            else {
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("刷新 \(provider)").accessibilityLabel("刷新 \(provider)")
            }
        }
    }
}

private struct CardSurface: ViewModifier {
    let compact: Bool
    func body(content: Content) -> some View {
        content.padding(compact ? 10 : 13).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, lineWidth: 0.5) }
    }
}

private struct CloudDashboardCard: View {
    @ObservedObject var desk: Desk
    let account: Account
    @ObservedObject var model: WorkersModel
    let pins: [DashboardPin]?
    let compact: Bool
    let open: () -> Void
    let openWorker: (WorkerScript) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            CardHeader(provider: "Cloudflare", account: account.name, symbol: "cloud.fill", tint: .orange,
                       compact: compact, loading: model.loading, open: open,
                       refresh: { Task { await desk.refreshWorkers(for: account.id) } }) {
                if pins == nil && desk.profiles.count > 1 {
                    Menu {
                        ForEach(desk.profiles) { item in Button(item.name) { if account.id != item.id { desk.select(item) } } }
                    } label: { Image(systemName: "person.2") }
                    .dashboardAccountSwitcher()
                }
            }
            if let message = (desk.current?.id == account.id ? desk.credentialProblem : nil) ?? model.error {
                warningText(message, lastRead: model.lastUpdated)
            } else if model.lastUpdated == nil {
                Text("正在读取 Worker…").snapshotDetail()
            }
            if model.lastUpdated != nil {
                if pins == nil || pins?.contains(where: { $0.resourceID == nil }) == true {
                    HStack(spacing: 9) {
                        Text("\(model.workers.count) 个 Worker")
                        Text("\(model.failureCount) 失败").foregroundStyle(model.failureCount > 0 ? Color.red : .secondary)
                        Text("\(model.activeCount) 进行中")
                    }.font(.caption.monospacedDigit())
                    if model.unreadableCount > 0 { warningText("\(model.unreadableCount) 个构建状态未读到") }
                }
                let ids = pins?.compactMap(\.resourceID) ?? Array(model.workers.prefix(compact ? 3 : 5).map(\.id))
                ForEach(ids, id: \.self) { id in
                    if let worker = model.workers.first(where: { $0.id == id }) {
                        Divider()
                        Button { openWorker(worker) } label: {
                            HStack(spacing: 6) {
                                Text(worker.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 3)
                                BuildBadge(build: model.build(for: worker), issue: model.buildIssue(for: worker))
                                    .font(.caption).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).font(.callout)
                    } else {
                        Text("\(id) · Worker 已不可见").snapshotDetail()
                    }
                }
            }
        }
        .modifier(CardSurface(compact: compact))
        // The active account already has a refresh loop in Desk.
        .task(id: desk.current?.id == account.id ? nil : account.id) {
            guard desk.current?.id != account.id else { return }
            while !Task.isCancelled {
                if model.lastUpdated.map({ Date().timeIntervalSince($0) >= 55 }) ?? true {
                    await desk.refreshWorkers(for: account.id)
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}

private struct ServiceDashboardCard: View {
    @ObservedObject var services: ExternalServices
    let profile: ServiceProfile
    let pins: [DashboardPin]?
    let compact: Bool
    let open: () -> Void

    private var tint: Color {
        switch profile.kind {
        case .neon: return .teal
        case .upstash: return .green
        case .custom: return .indigo
        }
    }

    var body: some View {
        let snapshot = services.snapshots[profile.id]
        let resources = snapshot?.resources ?? []
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            CardHeader(provider: profile.kind.title, account: profile.name, symbol: profile.kind.symbol, tint: tint,
                       compact: compact, loading: snapshot?.loading == true, open: open,
                       refresh: { Task { await services.refresh(profile.id) } }) {
                let peers = services.profiles.filter { $0.kind == profile.kind }
                if pins == nil && peers.count > 1 {
                    Menu {
                        ForEach(peers) { item in Button(item.name) { services.select(item) } }
                    } label: { Image(systemName: "person.2") }
                    .dashboardAccountSwitcher()
                }
            }
            if let error = snapshot?.error { warningText(error, lastRead: snapshot?.updated) }
            else if snapshot?.updated == nil { Text("正在读取资源…").snapshotDetail() }
            if snapshot?.updated != nil {
                if pins == nil || pins?.contains(where: { $0.resourceID == nil }) == true {
                    let unit = profile.kind == .neon ? "个项目" : profile.kind == .upstash ? "个数据库" : "项资源"
                    Text("\(resources.count) \(unit)").font(.caption.monospacedDigit())
                }
                let ids = pins?.compactMap(\.resourceID) ?? Array(resources.prefix(compact ? 3 : 5).map(\.id))
                ForEach(ids, id: \.self) { id in
                    if let resource = resources.first(where: { $0.id == id }) {
                        Divider()
                        HStack(spacing: 5) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(resource.name).lineLimit(1).truncationMode(.middle).font(.callout)
                                if !resource.detail.isEmpty { Text(resource.detail).snapshotDetail() }
                            }
                            Spacer(minLength: 1)
                            if let url = resource.url, url.scheme == "https" {
                                Link(destination: url) { Image(systemName: "arrow.up.right") }
                                    .font(.caption).accessibilityLabel("在浏览器中打开 \(resource.name)")
                            }
                        }
                    } else { Text("\(id) · 资源已不可见").snapshotDetail() }
                }
            }
        }
        .modifier(CardSurface(compact: compact))
        .task(id: profile.id) {
            while !Task.isCancelled {
                if services.snapshots[profile.id]?.updated.map({ Date().timeIntervalSince($0) >= 55 }) ?? true {
                    await services.refresh(profile.id)
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}

private func warningText(_ message: String, lastRead: Date? = nil) -> some View {
    let text = lastRead.map { "显示上次结果（" + $0.formatted(date: .omitted, time: .shortened) + "）· " + message } ?? message
    return Label(text, systemImage: "exclamationmark.triangle").font(.caption)
        .foregroundStyle(.orange).lineLimit(2).help(text)
}

private extension View {
    func snapshotDetail() -> some View { font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
    func dashboardAccountSwitcher() -> some View {
        menuStyle(.borderlessButton).fixedSize().help("切换账号").accessibilityLabel("切换账号")
    }
}
