import CloudCore
import SwiftUI

struct GitHubRepositoryRow: View {
    @ObservedObject var services: ExternalServices
    let connectionID: String
    let repository: ServiceResource
    let openPulls: (GitHubPullMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(repository.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    .help(repository.name)
                Spacer(minLength: 2)
                Menu {
                    Button(L10n.text("创建 PR…")) { openPulls(.create) }
                    Button(L10n.text("检查与合并 PR…")) { openPulls(.merge) }
                } label: { Label("PR", systemImage: "arrow.triangle.pull") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(repository.name + L10n.text(" 的 PR 操作"))
                if let url = repository.url {
                    Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                        .accessibilityLabel(L10n.text("在 GitHub 打开 ") + repository.name)
                }
            }
            let detail = [repository.defaultBranch, repository.pushedAt.map { L10n.text("推送 \($0.appFormatted(date: .abbreviated, time: .shortened))") }].compactMap { $0 }.joined(separator: " · ")
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(detail)
            }
            GitHubActionsDisclosure(repository: repository) {
                try await services.latestGitHubRun(for: connectionID, repository: repository)
            }
            .id("\(connectionID):\(repository.id):\(services.githubAccessRevision(for: connectionID))")
        }
    }
}

private struct GitHubActionsDisclosure: View {
    let repository: ServiceResource
    let load: () async throws -> GitHubWorkflowRun?
    @State private var request: UUID?
    @State private var result: Result<GitHubWorkflowRun?, Error>?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    result = nil
                    request = request == nil ? UUID() : nil
                } label: {
                    Label(L10n.text("最近 Actions 运行"), systemImage: request == nil ? "chevron.right" : "chevron.down")
                }
                .buttonStyle(.borderless).accessibilityLabel(repository.name + L10n.text(" 最近 Actions 运行"))
                .accessibilityValue(request == nil ? L10n.text("已折叠") : L10n.text("已展开"))
                if request != nil {
                    Spacer(minLength: 2)
                    if result != nil {
                        Button { result = nil; request = UUID() } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).help(L10n.text("刷新最近运行")).accessibilityLabel(L10n.text("刷新 ") + repository.name + L10n.text(" 最近运行"))
                    } else { ProgressView().controlSize(.mini) }
                }
            }
            if request != nil, let result {
                switch result {
                case .success(let run?):
                    HStack(spacing: 5) {
                        let state = run.displayState
                        Image(systemName: state.symbol).foregroundStyle(state.tint).accessibilityHidden(true)
                        Text(L10n.label(state.label)).foregroundStyle(state.tint).fixedSize()
                        Link(run.name, destination: run.url).lineLimit(1).truncationMode(.middle)
                            .help(L10n.text("在 GitHub 打开此运行")).accessibilityLabel(L10n.text("在 GitHub 打开运行 ") + run.name)
                    }
                    Text(run.summaryLine).foregroundStyle(.secondary).lineLimit(1).help(run.summaryLine)
                case .success(nil):
                    Text(L10n.text("暂无工作流运行记录")).foregroundStyle(.secondary)
                case .failure(let error):
                    Label(L10n.message(error.localizedDescription), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if let url = repository.url {
                    Link(L10n.text("所有工作流 ↗"), destination: url.appending(component: "actions"))
                        .accessibilityLabel(repository.name + L10n.text(" 所有工作流"))
                }
            }
        }
        .font(.caption)
        .task(id: request) {
            guard request != nil else { return }
            do {
                let run = try await load()
                if !Task.isCancelled { result = .success(run) }
            } catch {
                if !Task.isCancelled { result = .failure(error) }
            }
        }
    }
}

extension GitHubWorkflowRun {
    var summaryLine: String {
        [branch, sha.isEmpty ? nil : String(sha.prefix(7)), updatedAt.appFormatted(date: .abbreviated, time: .standard)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    var displayState: (label: String, symbol: String, tint: Color) {
        Self.presentation(for: conclusion ?? status)
    }

    static func presentation(for value: String) -> (label: String, symbol: String, tint: Color) {
        switch value {
        case "success": return ("成功", "checkmark.circle.fill", .green)
        case "failure", "error": return ("失败", "xmark.circle.fill", .red)
        case "timed_out": return ("超时", "clock.badge.exclamationmark", .red)
        case "in_progress": return ("进行中", "arrow.triangle.2.circlepath", .blue)
        case "queued", "pending", "requested", "waiting": return ("等待中", "clock", .orange)
        case "action_required": return ("需要操作", "hand.raised", .orange)
        case "startup_failure": return ("启动失败", "xmark.circle.fill", .red)
        case "cancelled": return ("已取消", "minus.circle", .secondary)
        case "skipped": return ("已跳过", "arrowshape.turn.up.right", .secondary)
        case "stale": return ("已过期", "clock", .secondary)
        case "neutral": return ("中性", "minus.circle", .secondary)
        case "completed": return ("已结束", "stop.circle", .secondary)
        default: return (value, "circle", .secondary)
        }
    }
}
