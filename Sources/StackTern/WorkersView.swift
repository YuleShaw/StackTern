import CloudCore
import SwiftUI

@MainActor
final class WorkersModel: ObservableObject {
    @Published private(set) var workers: [WorkerScript] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    @Published private(set) var lastUpdated: Date?
    private(set) var refreshResult: DashboardRefresh = .pending
    @Published var selectedWorkerID: String?
    private var lastCompleteOverview: WorkerOverview?
    private var builds: [String: WorkerBuild] = [:]
    private var issues: [String: String] = [:]

    var failureCount: Int { builds.values.filter { $0.state.isFailure }.count }
    var activeCount: Int { builds.values.filter { $0.state.isActive }.count }
    var unreadableCount: Int { issues.count }
    var hasBuildData: Bool { !builds.isEmpty }

    func build(for worker: WorkerScript) -> WorkerBuild? {
        worker.tag.flatMap { builds[$0] }
    }

    func buildIssue(for worker: WorkerScript) -> String? { issues[worker.name] }

    func reportCredentialError(_ error: Error) {
        self.error = error.localizedDescription
    }

    func reload(client: CFClient) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let overview = try await client.workerOverview()
            try Task.checkCancellation()
            if overview.issuesByName.isEmpty {
                refreshResult = DashboardRefresh(sameAsPrevious: lastCompleteOverview.map {
                    sameResources($0.scripts, overview.scripts) && $0.buildsByTag == overview.buildsByTag
                })
                lastCompleteOverview = overview
            } else {
                refreshResult = .partial
            }
            builds = overview.buildsByTag
            issues = overview.issuesByName
            workers = overview.scripts.sorted { lhs, rhs in
                let left = build(for: lhs)
                let right = build(for: rhs)
                let leftPriority = priority(left)
                let rightPriority = priority(right)
                if leftPriority != rightPriority { return leftPriority < rightPriority }
                let leftDate = left?.createdOn ?? ""
                let rightDate = right?.createdOn ?? ""
                if leftDate != rightDate { return leftDate > rightDate }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            error = nil
            lastUpdated = Date()
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    private func priority(_ build: WorkerBuild?) -> Int {
        if build?.state.isFailure == true { return 0 }
        if build?.state.isActive == true { return 1 }
        return build == nil ? 3 : 2
    }
}

private extension WorkerBuildState {
    var color: Color {
        if isFailure { return .red }
        if isActive { return .orange }
        return self == .succeeded ? .green : .secondary
    }

    var icon: String {
        if isFailure { return "xmark.circle.fill" }
        if isActive { return self == .queued ? "clock" : "arrow.triangle.2.circlepath" }
        return self == .succeeded ? "checkmark.circle.fill" : "circle.dashed"
    }
}

struct BuildBadge: View {
    let build: WorkerBuild?
    let issue: String?

    var body: some View {
        if let issue {
            Label(L10n.text("读取失败"), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).help(L10n.message(issue))
        } else if let build {
            Label(L10n.message(build.state.label), systemImage: build.state.icon)
                .foregroundStyle(build.state.color)
        } else {
            Label(L10n.text("无构建记录"), systemImage: "minus.circle").foregroundStyle(.secondary)
        }
    }
}

private func workerDate(_ raw: String) -> String {
    let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let date = (try? fractional.parse(raw)) ?? (try? Date.ISO8601FormatStyle().parse(raw))
    return date?.appFormatted(date: .abbreviated, time: .standard) ?? raw
}

extension WorkerBuild {
    var summaryLine: String {
        var parts: [String] = []
        if git?.trigger == "pull_request" || pullRequest?.url != nil { parts.append("PR") }
        if let branch = git?.branch, !branch.isEmpty { parts.append(branch) }
        if let commit = git?.commit, !commit.isEmpty { parts.append(String(commit.prefix(7))) }
        if let raw = createdOn, !raw.isEmpty { parts.append(workerDate(raw)) }
        return parts.joined(separator: "  ·  ")
    }
}

struct WorkersView: View {
    @ObservedObject var model: WorkersModel
    let client: CFClient
    @State private var query = ""
    @State private var filter = 0
    private var selection: Binding<WorkerScript?> {
        Binding(
            get: { model.workers.first { $0.id == model.selectedWorkerID } },
            set: { model.selectedWorkerID = $0?.id }
        )
    }

    private var filteredWorkers: [WorkerScript] {
        model.workers.filter { worker in
            let state = model.build(for: worker)?.state
            let matchesSearch = query.isEmpty || worker.name.localizedCaseInsensitiveContains(query)
            let matchesFilter = filter == 0 || (filter == 1 && state?.isFailure == true)
                || (filter == 2 && state?.isActive == true)
            return matchesSearch && matchesFilter
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                WorkerSearchField(text: $query)
                    .frame(minWidth: 110, maxWidth: .infinity).frame(height: 24)
                Picker(L10n.text("构建状态"), selection: $filter) {
                    Text(L10n.text("全部 \(model.workers.count)")).tag(0)
                    Text(L10n.text("失败 \(model.failureCount)")).tag(1)
                    Text(L10n.text("进行中 \(model.activeCount)")).tag(2)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Button {
                    Task { await model.reload(client: client) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered).disabled(model.loading)
                .help(L10n.text("刷新构建状态")).accessibilityLabel(L10n.text("刷新构建状态"))
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            Divider()
            if let error = model.error {
                Label(L10n.text("刷新失败 · \(L10n.message(error))"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.red).textSelection(.enabled)
                    .padding(.horizontal, 18).padding(.top, 10)
            }
            if model.unreadableCount > 0 {
                Label(L10n.text("\(model.unreadableCount) 个 Worker 的构建状态读取失败"), systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.top, 10)
            }

            if filteredWorkers.isEmpty {
                if model.loading {
                    ProgressView(L10n.text("正在读取 Workers…")).controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(emptyMessage,
                        systemImage: model.error == nil ? "square.stack.3d.up" : "icloud.slash")
                }
            } else {
                List(filteredWorkers) { worker in
                    let build = model.build(for: worker)
                    Button {
                        model.selectedWorkerID = worker.id
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(worker.name).font(.body.weight(.semibold))
                                    .lineLimit(1).truncationMode(.middle)
                                if let build {
                                    let summary = build.summaryLine
                                    if !summary.isEmpty {
                                        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 4)
                            BuildBadge(build: build, issue: model.buildIssue(for: worker))
                                .font(.callout).lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    .buttonStyle(.plain).help(L10n.text("查看 \(worker.name) 的构建与部署"))
                }.listStyle(.inset)
            }
            Divider()
            HStack(spacing: 8) {
                Text(L10n.text("\(filteredWorkers.count) 个 Worker")).monospacedDigit()
                Spacer()
                if model.loading {
                    ProgressView().controlSize(.mini)
                }
                if let date = model.lastUpdated {
                    Text(L10n.text("更新于 \(date.appFormatted(date: .omitted, time: .standard))")).monospacedDigit()
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 18).padding(.vertical, 7).background(.bar)
        }
        .sheet(item: selection) { worker in WorkerDetail(worker: worker, client: client) }
    }

    private var emptyMessage: String {
        if model.loading { return L10n.text("正在读取 Workers…") }
        if model.error != nil && model.workers.isEmpty { return L10n.text("暂时无法读取 Worker 列表") }
        return model.workers.isEmpty ? L10n.text("此账号没有可见的 Worker") : L10n.text("没有匹配的 Worker")
    }


}

// A persistent native search field works in an AppKit-hosted management window, including its clear button and Escape handling.
private struct WorkerSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = L10n.text("搜索 Worker 名称")
        field.setAccessibilityLabel(L10n.text("搜索 Worker 名称"))
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

private struct WorkerDetail: View {
    let worker: WorkerScript
    let client: CFClient
    @Environment(\.dismiss) private var dismiss
    @State private var revision = 0
    @State private var deployment: WorkerDeployment?
    @State private var deploymentError: String?
    @State private var loadingDeployment = true
    @State private var history: [WorkerBuild] = []
    @State private var historyError: String?
    @State private var loadingHistory = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up").font(.title3).foregroundStyle(.secondary)
                Text(worker.name).font(.title3.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(worker.name)
                Spacer(minLength: 8)
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loadingDeployment || loadingHistory).help(L10n.text("刷新详情")).accessibilityLabel(L10n.text("刷新详情"))
                Button(L10n.text("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18).frame(height: 53).background(.bar)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            if loadingDeployment {
                                ProgressView().controlSize(.small)
                            } else if let deploymentError {
                                Text(L10n.message(deploymentError)).foregroundStyle(.red)
                            } else if let deployment {
                                Text(workerDate(deployment.createdOn)).fontWeight(.medium)
                                if let source = deployment.source { Text(source).foregroundStyle(.secondary) }
                                ForEach(deployment.versions, id: \.id) { version in
                                    HStack {
                                        Text(version.id.prefix(8)).font(.callout.monospaced())
                                        Spacer()
                                        Text(L10n.text("\(version.percentage.formatted())% 流量"))
                                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }
                            } else {
                                Text(L10n.text("无部署记录")).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        .padding(5)
                    } label: {
                        Label(L10n.text("当前承载流量的部署"), systemImage: "arrow.up.to.line").font(.headline)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(L10n.text("最近构建")).font(.headline)
                            Spacer()
                            Text(L10n.text("最多 20 条")).font(.caption).foregroundStyle(.secondary)
                        }
                        if loadingHistory {
                            ProgressView().controlSize(.small)
                        } else if let historyError {
                            Text(L10n.message(historyError)).foregroundStyle(.red).textSelection(.enabled)
                        } else if history.isEmpty {
                            Text(L10n.text("过去 90 天没有 Workers Builds 记录。")).foregroundStyle(.secondary)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(history.enumerated()), id: \.offset) { _, build in
                                    Divider()
                                    historyRow(build).padding(.vertical, 9)
                                }
                            }
                        }
                    }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: revision) { await loadDeployment() }
        .task(id: revision) { await loadHistory() }
        .frame(minWidth: 420, idealWidth: 510, minHeight: 345, idealHeight: 455)
    }

    private func historyRow(_ build: WorkerBuild) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                BuildBadge(build: build, issue: nil).font(.callout.weight(.medium))
                Spacer()
                if let raw = build.createdOn {
                    Text(workerDate(raw)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 9) {
                if let branch = build.git?.branch {
                    Label(branch, systemImage: "arrow.triangle.branch").lineLimit(1).truncationMode(.middle)
                }
                if let commit = build.git?.commit { Text(commit.prefix(7)).font(.caption.monospaced()) }
                if let value = build.pullRequest?.url, let url = URL(string: value), url.scheme == "https" {
                    Link(L10n.text("打开 PR ↗"), destination: url).fixedSize()
                } else if build.git?.trigger == "pull_request" {
                    Text("PR")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if let message = build.git?.message { Text(message).font(.callout).lineLimit(2).help(message) }
        }
        .textSelection(.enabled)
    }

    private func loadDeployment() async {
        loadingDeployment = true
        deploymentError = nil
        do {
            let current = try await client.activeDeployment(scriptName: worker.name)
            guard !Task.isCancelled else { return }
            deployment = current
        } catch {
            guard !Task.isCancelled else { return }
            deploymentError = error.localizedDescription
        }
        loadingDeployment = false
    }

    private func loadHistory() async {
        loadingHistory = true
        historyError = nil
        guard let tag = worker.tag, !tag.isEmpty else {
            historyError = L10n.text("Cloudflare 未返回此 Worker 的 tag。")
            loadingHistory = false
            return
        }
        do {
            let builds = try await client.recentBuilds(tag: tag)
            guard !Task.isCancelled else { return }
            history = builds
        } catch {
            guard !Task.isCancelled else { return }
            historyError = L10n.message(error.localizedDescription) + L10n.text("。请检查当前授权是否包含 Workers CI Read。")
        }
        loadingHistory = false
    }
}
