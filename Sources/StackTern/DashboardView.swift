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

    private struct Editor: Identifiable {
        let page: DashboardPage
        let home: Bool
        var id: UUID { page.id }
    }

    @State private var editing: Editor?

    private var displayPins: [DashboardPin]? { store.selected?.pins ?? store.homePins }

    private func editHome() {
        let pins = store.homePins ?? homeSources.flatMap { source -> [DashboardPin] in
            let ids: [String]
            switch source {
            case .cloudflare(let id): ids = desk.workerModel(for: id).workers.prefix(5).map(\.id)
            case .service(let id):
                let rows = services.snapshots[id]?.resources ?? []
                if let router = services.routerSnapshot(for: id) { ids = RouterResourceSection.overviewIDs(rows, router: router) }
                else { ids = Array(rows.prefix(5).map(\.id)) }
            case .inventory: ids = []
            }
            return [DashboardPin(source: source, resourceID: nil)] + ids.map { DashboardPin(source: source, resourceID: $0) }
        }
        editing = Editor(page: DashboardPage(name: "首页", pins: pins), home: true)
    }

    private func edit(_ page: DashboardPage) {
        editing = Editor(page: page, home: false)
    }

    private var homeSources: [DashboardSource] {
        var sources = desk.current.map { [DashboardSource.cloudflare($0.id)] } ?? []
        for kind in ServiceKind.allCases {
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
                    Button(action: manage) { Label(L10n.text("管理页面"), systemImage: "slider.horizontal.3") }
                        .buttonStyle(.borderless).font(.caption)
                } else {
                    if let page = store.selected {
                        Button { edit(page) } label: { Label(L10n.text("编辑"), systemImage: "pencil") }
                    } else {
                        Button(action: editHome) { Label(L10n.text("编辑首页"), systemImage: "slider.horizontal.3") }
                    }
                    Button { edit(DashboardPage()) } label: { Label(L10n.text("新建页面"), systemImage: "plus") }
                }
            }
            .padding(.horizontal, compact ? 12 : 18).frame(height: compact ? 37 : 43)
            Divider()

            let sources = displayPins.map(DashboardPage.sources(for:)) ?? homeSources
            if sources.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: store.selected == nil ? "square.stack.3d.up" : "folder")
                        .font(.largeTitle).foregroundStyle(.secondary)
                    Text(displayPins == nil ? L10n.text("连接账号后即可查看服务概览") : L10n.text("此页面尚未关联资源"))
                        .font(.headline).multilineTextAlignment(.center)
                    if displayPins != nil {
                        Button(L10n.text("选择资源")) {
                            if compact { manage() }
                            else if let page = store.selected { edit(page) }
                            else { editHome() }
                        }
                    } else {
                        Button(L10n.text("连接服务"), action: openServices)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    let cards = ForEach(sources, id: \.self) { source in
                        card(for: source, pins: displayPins?.filter { $0.source == source })
                    }
                    Group {
                        if compact || sources.count == 1 {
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
        .sheet(item: $editing) { editor in
            DashboardPageEditor(desk: desk, services: services, store: store, draft: editor.page, isHome: editor.home)
        }
    }

    private var selector: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    tab(L10n.text("首页"), id: nil)
                    ForEach(store.pages) { page in tab(page.name, id: page.id) }
                }
                .padding(.vertical, 3)
            }
            .onAppear { proxy.scrollTo(store.selectedPageID?.uuidString ?? "home", anchor: .center) }
            .onChange(of: store.selectedPageID) { _, id in
                proxy.scrollTo(id?.uuidString ?? "home", anchor: .center)
            }
        }
        .accessibilityLabel(L10n.text("页面标签"))
    }

    private func tab(_ title: String, id: UUID?) -> some View {
        let selected = id == store.selectedPageID
        return Button { store.select(id) } label: {
            HStack(spacing: 4) {
                if id == nil { Image(systemName: "house") }
                Text(title).lineLimit(1).truncationMode(.middle)
            }
            .font(.callout.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 9).frame(height: 24)
            .foregroundStyle(selected ? Color.primary : .secondary)
            .background(selected ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.27)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).frame(maxWidth: compact ? 154 : 240)
        .accessibilityLabel(title).accessibilityAddTraits(selected ? [.isSelected] : [])
        .id(id?.uuidString ?? "home")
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
        case .inventory(let id, let kind):
            if let account = desk.profiles.first(where: { $0.id == id }) {
                InventoryDashboardCard(account: account, kind: kind, model: desk.inventory(for: id, kind: kind),
                                       pins: pins ?? [], compact: compact,
                                       refresh: { await desk.refreshInventory(for: id, kind: kind) })
            } else {
                missingAccount("Cloudflare")
            }
        case .service(let id):
            if let profile = services.profiles.first(where: { $0.id == id }) {
                ServiceDashboardCard(services: services, profile: profile, pins: pins, compact: compact, open: {
                    services.select(profile)
                    openServices()
                }, openPulls: { mode, repository in
                    manage()
                    desk.pullRoute = GitHubPullRoute(mode: mode, profile: profile, repository: repository,
                                                     revision: services.githubAccessRevision(for: profile.id))
                })
            } else {
                missingAccount(L10n.text("服务"))
            }
        }
    }

    private func missingAccount(_ kind: String) -> some View {
        Label(L10n.text("\(kind)连接已移除 · 编辑页面可取消关联"), systemImage: "link.badge.plus")
            .foregroundStyle(.secondary).font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }
}

private struct CollapsibleCard<Header: View, Content: View>: View {
    @AppStorage private var collapsed: Bool
    let compact: Bool
    @ViewBuilder let header: (Binding<Bool>) -> Header
    @ViewBuilder let content: () -> Content

    init(key: String, compact: Bool, @ViewBuilder header: @escaping (Binding<Bool>) -> Header,
         @ViewBuilder content: @escaping () -> Content) {
        _collapsed = AppStorage(wrappedValue: true, "stacktern.dashboard.folded." + key)
        self.compact = compact
        self.header = header
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            header($collapsed)
            if !collapsed { content() }
        }
        .modifier(CardSurface(compact: compact))
    }
}

private struct CardHeader<Switcher: View>: View {
    let provider: String
    let account: String
    let symbol: String
    let tint: Color
    let compact: Bool
    @Binding var collapsed: Bool
    let result: DashboardRefresh
    let updated: Date?
    let open: (() -> Void)?
    let refresh: () -> Void
    @ViewBuilder var switcher: () -> Switcher

    private var statusTint: Color {
        switch result {
        case .failed: return .red
        case .partial: return .orange
        case .changed, .loading: return .accentColor
        default: return .secondary
        }
    }

    var body: some View {
        let fold = (collapsed ? L10n.text("展开 ") : L10n.text("收起 ")) + provider + " · " + account
        HStack(spacing: compact ? 5 : 6) {
            Button { collapsed.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.caption2.weight(.semibold)).frame(width: 9).foregroundStyle(.secondary)
                    Image(systemName: symbol).font(.system(size: compact ? 13 : 15, weight: .medium))
                        .frame(width: compact ? 23 : 27, height: compact ? 23 : 27)
                        .foregroundStyle(tint).background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(fold).accessibilityLabel(fold)
            Button { if let open { open() } else { collapsed.toggle() } } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(account).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }.buttonStyle(.plain).help(open == nil ? fold : L10n.text("管理 ") + account)
            Spacer(minLength: 1)
            switcher()
            Text(L10n.label(result.rawValue)).font(.caption2.weight(.medium)).foregroundStyle(statusTint)
                .fixedSize().help(updated.map { L10n.text("上次读取 ") + $0.appFormatted(date: .abbreviated, time: .standard) } ?? L10n.label(result.rawValue))
            if result == .loading { ProgressView().controlSize(.mini) }
            else {
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help(L10n.text("刷新 ") + provider).accessibilityLabel(L10n.text("刷新 ") + provider)
            }
        }
    }
}

private struct CardSurface: ViewModifier {
    let compact: Bool
    func body(content: Content) -> some View {
        content.padding(compact ? 8 : 10).frame(maxWidth: .infinity, alignment: .leading)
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
        let issue = (desk.current?.id == account.id ? desk.credentialProblem : nil) ?? model.error
        CollapsibleCard(key: "workers." + account.id, compact: compact) { collapsed in
            CardHeader(provider: "Cloudflare", account: account.name, symbol: "cloud.fill", tint: .orange,
                       compact: compact, collapsed: collapsed, result: model.refreshResult.displayed(loading: model.loading, error: issue),
                       updated: model.lastUpdated, open: open, refresh: { Task { await desk.refreshWorkers(for: account.id) } }) {
                if pins == nil && desk.profiles.count > 1 {
                    Menu {
                        ForEach(desk.profiles) { item in Button(item.name) { if account.id != item.id { desk.select(item) } } }
                    } label: { Image(systemName: "person.2") }
                    .dashboardAccountSwitcher()
                }
            }
        } content: {
            if let message = issue {
                warningText(message, lastRead: model.lastUpdated)
            } else if model.lastUpdated == nil {
                Text(L10n.text("正在读取 Worker…")).snapshotDetail()
            }
            if model.lastUpdated != nil {
                if pins == nil || pins?.contains(where: { $0.resourceID == nil }) == true {
                    HStack(spacing: 9) {
                        Text(L10n.text("\(model.workers.count) 个 Worker"))
                        if model.hasBuildData {
                            Text(L10n.text("\(model.failureCount) 失败")).foregroundStyle(model.failureCount > 0 ? Color.red : .secondary)
                            Text(L10n.text("\(model.activeCount) 进行中"))
                        } else if !model.workers.isEmpty && model.unreadableCount == 0 {
                            Text(L10n.text("暂无构建记录")).foregroundStyle(.secondary)
                        }
                    }.font(.caption.monospacedDigit())
                    if model.unreadableCount > 0 { warningText(L10n.text("\(model.unreadableCount) 个构建状态未读到")) }
                }
                let ids = pins?.compactMap(\.resourceID) ?? Array(model.workers.prefix(compact ? 3 : 5).map(\.id))
                ForEach(ids, id: \.self) { id in
                    if let worker = model.workers.first(where: { $0.id == id }) {
                        Divider()
                        Button { openWorker(worker) } label: {
                            let build = model.build(for: worker)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(worker.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 3)
                                    BuildBadge(build: build, issue: model.buildIssue(for: worker))
                                        .font(.caption).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                }
                                if let line = build?.summaryLine, !line.isEmpty {
                                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(line)
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).font(.callout)
                    } else {
                        Text(L10n.text("\(id) · Worker 已不可见")).snapshotDetail()
                    }
                }
            }
        }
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

private struct InventoryDashboardCard: View {
    let account: Account
    let kind: CFInventoryKind
    @ObservedObject var model: CFInventoryModel
    let pins: [DashboardPin]
    let compact: Bool
    let refresh: () async -> Void

    var body: some View {
        CollapsibleCard(key: "inventory." + kind.rawValue + "." + account.id, compact: compact) { collapsed in
            CardHeader(provider: kind.title, account: account.name, symbol: kind.symbol, tint: .orange,
                       compact: compact, collapsed: collapsed, result: model.refreshResult.displayed(loading: model.loading, error: model.error),
                       updated: model.updated, open: nil, refresh: { Task { await refresh() } }) { EmptyView() }
        } content: {
            if let error = model.error { warningText(error, lastRead: model.updated) }
            else if model.updated == nil { Text(L10n.text("正在读取资源…")).snapshotDetail() }
            if model.updated != nil {
                if pins.contains(where: { $0.resourceID == nil }) {
                    Text(L10n.text("\(model.items.count) 项资源")).font(.caption.monospacedDigit())
                }
                ForEach(pins.compactMap(\.resourceID), id: \.self) { id in
                    Divider()
                    if let item = model.items.first(where: { $0.id == id }) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.callout).lineLimit(1).truncationMode(.middle)
                            if !item.displayDetail.isEmpty { Text(item.displayDetail).snapshotDetail() }
                        }
                    } else { Text(L10n.text("\(id) · 资源已不可见")).snapshotDetail() }
                }
            }
        }
        .task(id: ObjectIdentifier(model)) {
            while !Task.isCancelled {
                if model.updated.map({ Date().timeIntervalSince($0) >= 55 }) ?? true { await refresh() }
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
    let openPulls: (GitHubPullMode, ServiceResource) -> Void

    private var tint: Color {
        switch profile.kind {
        case .neon: return .teal
        case .upstash: return .green
        case .github: return .primary
        case .router: return .teal
        case .custom: return .indigo
        }
    }

    var body: some View {
        let snapshot = services.snapshots[profile.id]
        let router = services.routerSnapshot(for: profile.id)
        let resources = router?.resources ?? snapshot?.resources ?? []
        CollapsibleCard(key: "service." + profile.kind.rawValue + "." + profile.id, compact: compact) { collapsed in
            CardHeader(provider: profile.kind.title, account: profile.name, symbol: profile.kind.symbol, tint: tint,
                       compact: compact, collapsed: collapsed,
                       result: (snapshot?.refreshResult ?? .pending).displayed(loading: snapshot?.loading == true, error: snapshot?.error),
                       updated: snapshot?.updated, open: open, refresh: { Task { await services.refresh(profile.id) } }) {
                let peers = services.profiles.filter { $0.kind == profile.kind }
                if pins == nil && peers.count > 1 {
                    Menu {
                        ForEach(peers) { item in Button(item.name) { services.select(item) } }
                    } label: { Image(systemName: "person.2") }
                    .dashboardAccountSwitcher()
                }
            }
        } content: {
            if let error = snapshot?.error { warningText(error, lastRead: snapshot?.updated) }
            else if let issues = router?.issues, !issues.isEmpty { warningText(issues.map(L10n.message).joined(separator: " · ")) }
            else if snapshot?.updated == nil { Text(L10n.text("正在读取资源…")).snapshotDetail() }
            if snapshot?.updated != nil {
                if pins == nil || pins?.contains(where: { $0.resourceID == nil }) == true {
                    let count = [.custom, .router].contains(profile.kind) ? L10n.text("\(resources.count) 项资源") : L10n.text("\(resources.count) 个\(profile.kind.resourceTitle)")
                    Text(count).font(.caption.monospacedDigit())
                }
                let ids = pins?.compactMap(\.resourceID) ?? (profile.kind == .router
                    ? RouterResourceSection.overviewIDs(resources, router: router)
                    : Array(resources.prefix(compact ? 3 : 5).map(\.id)))
                ForEach(ids, id: \.self) { id in
                    if let resource = resources.first(where: { $0.id == id }) {
                        Divider()
                        if profile.kind == .github {
                            GitHubRepositoryRow(services: services, connectionID: profile.id, repository: resource) { openPulls($0, resource) }
                        } else if profile.kind == .router {
                            RouterResourceRow(services: services, profile: profile, row: resource)
                        } else {
                            HStack(spacing: 5) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(resource.name).lineLimit(1).truncationMode(.middle).font(.callout)
                                    if !resource.detail.isEmpty { Text(resource.detail).snapshotDetail() }
                                }
                                Spacer(minLength: 1)
                                if let url = resource.url, url.scheme == "https" {
                                    Link(destination: url) { Image(systemName: "arrow.up.right") }
                                        .font(.caption).accessibilityLabel(L10n.text("在浏览器中打开 \(resource.name)"))
                                }
                            }
                        }
                    } else if profile.kind == .router && (snapshot?.error != nil || router?.issues.isEmpty == false) {
                        Text(L10n.text("未能读取 \(id)")).snapshotDetail()
                    } else { Text(L10n.text("\(id) · 资源已不可见")).snapshotDetail() }
                }
            }
        }
        .task(id: profile.id) {
            if profile.kind == .github {
                if services.snapshots[profile.id]?.updated.map({ Date().timeIntervalSince($0) >= 300 }) ?? true {
                    await services.refresh(profile.id)
                }
                return
            }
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
    let detail = L10n.message(message)
    let text = lastRead.map { L10n.text("显示上次结果（\($0.appFormatted(date: .omitted, time: .shortened))）· \(detail)") } ?? detail
    return Label(text, systemImage: "exclamationmark.triangle").font(.caption)
        .foregroundStyle(.orange).lineLimit(2).help(text)
}

private extension View {
    func snapshotDetail() -> some View { font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
    func dashboardAccountSwitcher() -> some View {
        menuStyle(.borderlessButton).fixedSize().help(L10n.text("切换账号")).accessibilityLabel(L10n.text("切换账号"))
    }
}
