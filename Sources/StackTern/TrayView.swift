import CloudCore
import SwiftUI

struct TrayView: View {
    @ObservedObject var desk: Desk
    let open: (SectionTab) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                DeskMark()
                Text("StackTern").font(.headline).fixedSize()
                Spacer(minLength: 6)
                if desk.showingTrayWorkers, desk.current != nil {
                    AccountPicker(desk: desk)
                        .menuStyle(.borderlessButton)
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 168, alignment: .trailing)
                        .help(desk.current?.name ?? L10n.text("切换账号"))
                }
                if desk.showingTrayWorkers {
                    Button { desk.showingTrayWorkers = false } label: {
                        Image(systemName: "house")
                    }.buttonStyle(.borderless).help(L10n.text("返回首页")).accessibilityLabel(L10n.text("返回首页"))
                } else {
                    Button { desk.showingTrayWorkers = true } label: {
                        Label("Workers", systemImage: SectionTab.workers.icon)
                    }.buttonStyle(.borderless)
                    .help(L10n.text("查看 Cloudflare Workers"))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            if !desk.showingTrayWorkers {
                DashboardView(desk: desk, store: desk.dashboard, services: desk.services, compact: true,
                              manage: { open(.home) }, openWorkers: { desk.showingTrayWorkers = true },
                              openServices: { open(.services) }, openWorker: { account, worker in
                                  desk.showWorker(worker, account: account)
                                  open(desk.section)
                              })
            } else if let client = desk.client {
                TrayBuilds(model: desk.workers, client: client) { worker in
                    desk.workers.selectedWorkerID = worker.id
                    open(.workers)
                }
                .id(ObjectIdentifier(desk.workers))
            } else {
                VStack(spacing: 10) {
                    Text(desk.credentialProblem.map(L10n.message) ?? L10n.text("连接 Cloudflare 账号即可查看构建状态。"))
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).multilineTextAlignment(.center)
                        .help(desk.credentialProblem.map(L10n.message) ?? "")
                    Button(L10n.text("连接账号")) { open(.services) }
                        .buttonStyle(.borderedProminent).controlSize(.regular)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 12) {
                Button { open(desk.showingTrayWorkers ? .workers : .home) } label: {
                    Label(L10n.text("管理窗口"), systemImage: "macwindow")
                }
                Button { open(.domains) } label: {
                    Label(L10n.text("域名"), systemImage: "globe")
                }.disabled(desk.client == nil)
                Spacer(minLength: 2)
                Button { open(.activity) } label: { Image(systemName: "bell") }
                    .help(L10n.text("通知")).accessibilityLabel(L10n.text("通知"))
                Button { open(.services) } label: {
                    Image(systemName: "square.stack.3d.up")
                }
                .help(L10n.text("服务连接（⌘,）")).accessibilityLabel(L10n.text("服务连接")).keyboardShortcut(",")
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power")
                }
                .help(L10n.text("退出 StackTern")).accessibilityLabel(L10n.text("退出 StackTern"))
            }
            .font(.callout).buttonStyle(.borderless).controlSize(.small)
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6))
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct TrayStatusStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title.foregroundStyle(Color(nsColor: .labelColor))
        }
    }
}

private struct TrayBuilds: View {
    enum Filter { case all, failed, active }
    enum Focus: Hashable { case search, row(String) }

    @ObservedObject var model: WorkersModel
    let client: CFClient
    let show: (WorkerScript) -> Void
    @State private var query = ""
    @State private var filter = Filter.all
    @FocusState private var focus: Focus?
    @State private var hovered: String?

    private var matches: [WorkerScript] {
        model.workers.filter { worker in
            let state = model.build(for: worker)?.state
            guard query.isEmpty || worker.name.localizedCaseInsensitiveContains(query) else { return false }
            switch filter {
            case .all: return true
            case .failed: return state?.isFailure == true
            case .active: return state?.isActive == true
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Button { focus = .search } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L10n.text("搜索（⌘F）")).accessibilityLabel(L10n.text("聚焦搜索框")).keyboardShortcut("f")
                TextField(L10n.text("搜索 Worker 名称"), text: $query)
                    .textFieldStyle(.plain).focused($focus, equals: .search)
                    .onSubmit { focus = matches.first.map { .row($0.id) } ?? .search }
                    .onKeyPress(.downArrow) {
                        guard let first = matches.first else { return .ignored }
                        focus = .row(first.id)
                        return .handled
                    }
                if !query.isEmpty {
                    Button { query = ""; focus = .search } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help(L10n.text("清除搜索")).accessibilityLabel(L10n.text("清除搜索"))
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(focus == .search ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 12).padding(.top, 9)

            Picker(L10n.text("筛选构建状态"), selection: $filter) {
                Text(L10n.text("全部 \(model.workers.count)")).tag(Filter.all)
                Text(L10n.text("失败 \(model.failureCount)")).tag(Filter.failed)
                Text(L10n.text("进行中 \(model.activeCount)")).tag(Filter.active)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            .padding(.horizontal, 12).padding(.top, 8)

            HStack(spacing: 7) {
                Text(L10n.text("最近构建")).font(.subheadline.weight(.semibold))
                Spacer(minLength: 2)
                if model.loading {
                    ProgressView().controlSize(.mini).accessibilityLabel(L10n.text("正在刷新"))
                } else if let time = model.lastUpdated {
                    Text(L10n.text("\(time.appFormatted(date: .omitted, time: .shortened)) 更新"))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .help(L10n.text("每分钟自动刷新"))
                }
                Button { Task { await model.reload(client: client) } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(model.loading)
                    .help(L10n.text("刷新构建状态（⌘R）")).accessibilityLabel(L10n.text("刷新构建状态")).keyboardShortcut("r")
            }
            .padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 5)

            if let error = model.error {
                Label(L10n.text("刷新失败 · \(L10n.message(error))"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.primary).font(.caption).lineLimit(2).help(L10n.message(error))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 4)
            }

            let rows = matches
            if rows.isEmpty {
                Text(emptyText).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(rows) { worker in
                                row(worker).id(worker.id)
                                    .onMoveCommand { direction in
                                        guard direction == .up || direction == .down,
                                              let position = rows.firstIndex(where: { $0.id == worker.id }) else { return }
                                        let next = position + (direction == .up ? -1 : 1)
                                        if next < 0 { focus = .search }
                                        else if rows.indices.contains(next) {
                                            let id = rows[next].id
                                            proxy.scrollTo(id)
                                            DispatchQueue.main.async { focus = .row(id) }
                                        }
                                    }
                            }
                        }
                        .padding(.horizontal, 6).padding(.bottom, 4)
                    }
                    .onChange(of: query) { _, _ in if let id = rows.first?.id { proxy.scrollTo(id, anchor: .top) } }
                    .onChange(of: filter) { _, _ in if let id = rows.first?.id { proxy.scrollTo(id, anchor: .top) } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .defaultFocus($focus, .search)
    }

    private var emptyText: String {
        if model.lastUpdated == nil { return model.error == nil ? L10n.text("正在读取 Workers…") : L10n.text("暂时无法读取 Worker 列表") }
        if model.workers.isEmpty { return L10n.text("当前账号没有可见的 Worker") }
        if !query.isEmpty { return L10n.text("没有匹配的 Worker") }
        if model.unreadableCount > 0 {
            return filter == .failed ? L10n.text("已读取的构建中没有失败记录") : L10n.text("已读取的构建中没有进行中的记录")
        }
        return filter == .failed ? L10n.text("没有失败的构建") : L10n.text("没有进行中的构建")
    }

    private func row(_ worker: WorkerScript) -> some View {
        let build = model.build(for: worker)
        let issue = model.buildIssue(for: worker)
        let info = build?.summaryLine ?? ""
        return Button { show(worker) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(worker.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if !info.isEmpty {
                        Text(info).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 2)
                BuildBadge(build: build, issue: issue).font(.caption.weight(.medium)).lineLimit(1)
                    .labelStyle(TrayStatusStyle()).frame(maxWidth: 90, alignment: .trailing).layoutPriority(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(minHeight: 29).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused($focus, equals: .row(worker.id))
        .onKeyPress(.return) { show(worker); return .handled }
        .background(hovered == worker.id || focus == .row(worker.id) ? Color.accentColor.opacity(0.13) : .clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .onHover { inside in
            if inside { hovered = worker.id }
            else if hovered == worker.id { hovered = nil }
        }
        .accessibilityLabel("\(worker.name)，\(issue == nil ? build.map { L10n.message($0.state.label) } ?? L10n.text("无构建记录") : L10n.text("读取失败"))")
        .accessibilityValue(info).accessibilityHint(L10n.text("打开构建历史和当前部署"))
        .help(issue.map(L10n.message) ?? worker.name)
    }
}
