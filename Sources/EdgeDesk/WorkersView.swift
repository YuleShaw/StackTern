import CloudCore
import SwiftUI

@MainActor
final class WorkersModel: ObservableObject {
    @Published private(set) var workers: [WorkerScript] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    @Published private(set) var lastUpdated: Date?
    @Published var selectedWorkerID: String?
    private var builds: [String: WorkerBuild] = [:]
    private var issues: [String: String] = [:]

    var failureCount: Int { builds.values.filter { $0.state.isFailure }.count }
    var activeCount: Int { builds.values.filter { $0.state.isActive }.count }
    var unreadableCount: Int { issues.count }

    func build(for worker: WorkerScript) -> WorkerBuild? {
        worker.tag.flatMap { builds[$0] }
    }

    func buildIssue(for worker: WorkerScript) -> String? { issues[worker.name] }

    func reload(client: CFClient) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let overview = try await client.workerOverview()
            try Task.checkCancellation()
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
            Label("读取失败", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).help(issue)
        } else if let build {
            Label(build.state.label, systemImage: build.state.icon)
                .foregroundStyle(build.state.color)
        } else {
            Label("无构建记录", systemImage: "minus.circle").foregroundStyle(.secondary)
        }
    }
}

private func workerDate(_ raw: String) -> String {
    let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let date = (try? fractional.parse(raw)) ?? (try? Date.ISO8601FormatStyle().parse(raw))
    return date?.formatted(date: .abbreviated, time: .standard) ?? raw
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索 Worker 名称", text: $query).textFieldStyle(.plain)
                if model.loading { ProgressView().controlSize(.small) }
                Button {
                    Task { await model.reload(client: client) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless).disabled(model.loading)
                .help("刷新构建状态").accessibilityLabel("刷新构建状态")
            }
            Picker("筛选构建状态", selection: $filter) {
                Text("全部 \(model.workers.count)").tag(0)
                Text("失败 \(model.failureCount)").tag(1)
                Text("进行中 \(model.activeCount)").tag(2)
            }
            .labelsHidden().pickerStyle(.segmented)

            if let error = model.error {
                Label("刷新失败 · \(error)", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            if model.unreadableCount > 0 {
                Text("\(model.unreadableCount) 个 Worker 的构建状态无法读取，打开详情可查看原因。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if filteredWorkers.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up").font(.title).foregroundStyle(.secondary)
                    Text(emptyMessage).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filteredWorkers) { worker in
                            let build = model.build(for: worker)
                            Button {
                                model.selectedWorkerID = worker.id
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(worker.name).fontWeight(.semibold).lineLimit(1)
                                        if let build {
                                            Text(buildSummary(build)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 6)
                                    BuildBadge(build: build, issue: model.buildIssue(for: worker)).font(.caption)
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 9).padding(.horizontal, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
            if let date = model.lastUpdated {
                Text("列表更新于 \(date.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .sheet(item: selection) { worker in
            WorkerDetail(worker: worker, client: client)
        }
    }

    private var emptyMessage: String {
        if model.loading { return "正在读取 Workers…" }
        if model.error != nil && model.workers.isEmpty { return "暂时无法读取 Worker 列表" }
        return model.workers.isEmpty ? "此账号没有可见的 Worker" : "没有匹配的 Worker"
    }

    private func buildSummary(_ build: WorkerBuild) -> String {
        var parts: [String] = []
        if build.git?.trigger == "pull_request" || build.pullRequest?.url != nil { parts.append("PR") }
        if let branch = build.git?.branch { parts.append(branch) }
        if let commit = build.git?.commit { parts.append(String(commit.prefix(7))) }
        if let raw = build.createdOn { parts.append(workerDate(raw)) }
        return parts.joined(separator: "  ·  ")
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
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(worker.name).font(.title3.bold()).textSelection(.enabled)
                Spacer()
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loadingDeployment || loadingHistory).help("刷新详情")
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    if loadingDeployment {
                        ProgressView().controlSize(.small)
                    } else if let deploymentError {
                        Text(deploymentError).foregroundStyle(.red)
                    } else if let deployment {
                        HStack {
                            Text(workerDate(deployment.createdOn))
                            if let source = deployment.source { Text(source).foregroundStyle(.secondary) }
                        }
                        ForEach(deployment.versions, id: \.id) { version in
                            Text("\(version.id.prefix(8))  ·  \(version.percentage.formatted())% 流量")
                                .font(.caption.monospaced())
                        }
                    } else {
                        Text("无部署记录").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                .padding(4)
            } label: { Text("当前承载流量的部署").fontWeight(.semibold) }
            .task(id: revision) { await loadDeployment() }

            Text("最近构建 · 最多 20 条").font(.headline)
            if loadingHistory {
                ProgressView().controlSize(.small)
            } else if let historyError {
                Text(historyError).foregroundStyle(.red).textSelection(.enabled)
            } else if history.isEmpty {
                Text("过去 90 天没有 Workers Builds 记录。").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, build in
                            historyRow(build)
                            Divider()
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .task(id: revision) { await loadHistory() }
        .padding(20).frame(minWidth: 440, idealWidth: 510, minHeight: 370, idealHeight: 470)
    }

    private func historyRow(_ build: WorkerBuild) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                BuildBadge(build: build, issue: nil)
                Spacer()
                if let raw = build.createdOn { Text(workerDate(raw)).foregroundStyle(.secondary) }
            }
            HStack {
                if let branch = build.git?.branch { Text(branch) }
                if let commit = build.git?.commit { Text(commit.prefix(7)).font(.caption.monospaced()) }
                if let value = build.pullRequest?.url, let url = URL(string: value), url.scheme == "https" {
                    Link("打开 PR ↗", destination: url)
                } else if build.git?.trigger == "pull_request" {
                    Text("PR")
                }
            }
            if let message = build.git?.message { Text(message).foregroundStyle(.secondary).lineLimit(2) }
        }
        .font(.callout).textSelection(.enabled)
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
            historyError = "Cloudflare 未返回此 Worker 的 tag。"
            loadingHistory = false
            return
        }
        do {
            let builds = try await client.recentBuilds(tag: tag)
            guard !Task.isCancelled else { return }
            history = builds
        } catch {
            guard !Task.isCancelled else { return }
            historyError = error.localizedDescription + "。请检查当前授权是否包含 Workers CI Read。"
        }
        loadingHistory = false
    }
}
