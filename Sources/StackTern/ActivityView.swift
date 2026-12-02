import CloudCore
import SwiftUI
import UserNotifications

struct ActivityView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var monitor: ActivityMonitor
    @State private var issue: String?
    @State private var opening = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle(L10n.text("启用进度提醒"), isOn: Binding(get: { monitor.enabled }, set: { value in
                    Task { await monitor.setEnabled(value) }
                })).toggleStyle(.switch)
                Spacer()
                if monitor.checking { ProgressView().controlSize(.small) }
                Button(L10n.text("刷新进度")) { Task { await monitor.poll() } }
                    .disabled(!monitor.enabled || monitor.checking)
            }
            Text(L10n.text("当前 Cloudflare 账号随 Worker 刷新；首页和分组中逐个勾选的 GitHub 仓库每两分钟检查一次。新出现的非草稿开放 PR 和新成功构建会产生提醒。"))
                .font(.caption).foregroundStyle(.secondary)
            if monitor.enabled {
                if monitor.authorization == .denied {
                    HStack {
                        Text(L10n.text("系统通知已关闭，仍会记录进度。"))
                        Link(L10n.text("打开通知设置"), destination: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }.font(.caption)
                } else {
                    Text(L10n.text("桌面横幅和提示音遵循 macOS 通知及专注模式设置。")).font(.caption).foregroundStyle(.secondary)
                }
                if monitor.deliveryFailed { Text(L10n.text("系统通知发送失败，事件已保存在此处。")).font(.caption).foregroundStyle(.orange) }
                if !monitor.errors.isEmpty {
                    DisclosureGroup(L10n.text("部分来源读取失败")) {
                        ForEach(Array(monitor.errors.enumerated()), id: \.offset) { _, error in Text(error.description).textSelection(.enabled) }
                    }.font(.caption).foregroundStyle(.orange)
                }
            }
            Divider()
            let current = monitor.ledger.currentPulls
            let activeIDs = Set(current.map(\.id))
            let history = monitor.ledger.events.filter { !activeIDs.contains($0.id) }
            if monitor.enabled {
                if monitor.watchedCount == 0 {
                    Text(L10n.text("在首页或分组中勾选具体的 GitHub 仓库，即可跟踪待处理 PR。")).font(.caption)
                } else {
                    Text(L10n.text("当前待处理 PR · \(current.count)（已读取 \(monitor.ledger.loadedRepoCount)/\(monitor.watchedCount) 个仓库）")).font(.headline)
                }
                Text(L10n.text("按上次成功读取的开放非草稿 PR 统计。CI 和合并条件可在 PR 详情中查看。")).font(.caption).foregroundStyle(.secondary)
            }
            if current.isEmpty && history.isEmpty {
                ContentUnavailableView(L10n.text("暂无进度事件"), systemImage: "bell", description:
                    Text(monitor.enabled ? L10n.text("首次读取建立基线，新的变化会显示在这里。") : L10n.text("启用提醒后将跟踪已关联的资源。")))
            } else {
                ScrollViewReader { proxy in
                    List(selection: $monitor.selectedID) {
                        if !current.isEmpty {
                            Section(L10n.text("当前待处理")) { ForEach(current) { row($0, isCurrent: true) } }
                        }
                        if !history.isEmpty {
                            Section(L10n.text("最近进度")) { ForEach(history) { row($0, isCurrent: false) } }
                        }
                    }.listStyle(.inset)
                    .onAppear { if let id = monitor.selectedID { proxy.scrollTo(id, anchor: .center) } }
                    .onChange(of: monitor.selectedID) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
                }
                if let event = (current + history).first(where: { $0.id == monitor.selectedID }) {
                    Divider()
                    HStack {
                        Text(label(event, isCurrent: activeIDs.contains(event.id)) + " · " + event.resourceName).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if opening { ProgressView().controlSize(.mini) }
                        Button(event.kind == .pull ? L10n.text("查看此 PR") : L10n.text("查看此 Worker")) {
                            Task { await open(event) }
                        }.disabled(opening)
                    }
                    if let issue { Text(issue).font(.caption).foregroundStyle(.orange) }
                }
            }
        }.padding(16)
        .onChange(of: monitor.selectedID) { _, _ in issue = nil }
        .task { await monitor.updateAuthorization() }
    }

    private func row(_ event: ActivityEvent, isCurrent: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: event.kind == .pull ? "arrow.triangle.branch" : "checkmark.circle")
                .foregroundStyle(event.kind == .pull ? Color.accentColor : .green)
            VStack(alignment: .leading, spacing: 3) {
                Text(label(event, isCurrent: isCurrent)).font(.callout.weight(.medium))
                Text(accountName(event) + " · " + event.resourceName).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(event.observed.appFormatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 3).tag(event.id)
    }

    private func label(_ event: ActivityEvent, isCurrent: Bool) -> String {
        if event.kind == .build { return L10n.text("Worker 构建成功") }
        if isCurrent { return L10n.text("待处理 PR #\(event.reference)") }
        return event.pending ? L10n.text("曾收到 PR #\(event.reference)") : L10n.text("已离开待处理列表 · PR #\(event.reference)")
    }

    private func accountName(_ event: ActivityEvent) -> String {
        if event.kind == .pull { return desk.services.profiles.first { $0.id == event.accountID }?.name ?? "GitHub" }
        return desk.profiles.first { $0.id == event.accountID }?.name ?? "Cloudflare"
    }

    @MainActor private func open(_ event: ActivityEvent) async {
        guard !opening else { return }
        opening = true; issue = nil
        defer { opening = false }
        switch event.kind {
        case .build:
            guard let account = desk.profiles.first(where: { $0.id == event.accountID }) else { break }
            let model = desk.workerModel(for: account.id)
            if !model.workers.contains(where: { $0.tag == event.resourceID }) { await desk.refreshWorkers(for: account.id) }
            guard monitor.selectedID == event.id else { return }
            guard let current = desk.profiles.first(where: { $0.id == event.accountID }),
                  let worker = desk.workerModel(for: current.id).workers.first(where: { $0.tag == event.resourceID }) else { break }
            desk.showWorker(worker, account: current)
            return
        case .pull:
            guard let account = desk.services.profiles.first(where: { $0.id == event.accountID && $0.kind == .github }),
                  let number = Int(event.reference) else { break }
            if desk.services.snapshots[account.id]?.resources.contains(where: { $0.id == event.resourceID }) != true {
                await desk.services.refresh(account.id)
            }
            guard monitor.selectedID == event.id else { return }
            guard let current = desk.services.profiles.first(where: { $0.id == account.id && $0.kind == .github }),
                  let repo = desk.services.snapshots[account.id]?.resources.first(where: { $0.id == event.resourceID }) else { break }
            desk.pullRoute = GitHubPullRoute(mode: .merge, profile: current, repository: repo,
                revision: desk.services.githubAccessRevision(for: account.id), preferredPullNumber: number)
            return
        }
        issue = L10n.text("此账号或资源当前不可见，请检查服务连接。")
    }
}
