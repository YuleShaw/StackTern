import CloudCore
import SwiftUI

enum GitHubPullMode { case create, merge }

struct GitHubPullRoute: Identifiable {
    let id = UUID()
    let mode: GitHubPullMode
    let profile: ServiceProfile
    let repository: ServiceResource
    let revision: Int
    var preferredPullNumber: Int? = nil
}

private enum PullIntent {
    case create(base: String, head: String, title: String)
    case merge(GitHubPull, GitHubMergeMethod)

    var label: String {
        switch self {
        case .create: return L10n.text("创建 PR")
        case .merge: return L10n.text("合并 PR")
        }
    }

    var summary: String {
        switch self {
        case let .create(base, head, title):
            return "\(title)\n\(head) → \(base)"
        case let .merge(pull, method):
            return "#\(pull.number) \(pull.title)\n\(pull.head.label) → \(pull.base.label)\n\(method.rawValue) · \(pull.head.sha)"
        }
    }
}

struct GitHubPullSheet: View {
    @ObservedObject var services: ExternalServices
    let route: GitHubPullRoute
    @Environment(\.dismiss) private var dismiss
    @State private var generation = UUID()
    @State private var settings: GitHubPullSettings?
    @State private var branches: [String] = []
    @State private var base = ""
    @State private var head = ""
    @State private var title = ""
    @State private var pulls: [GitHubPull] = []
    @State private var number = 0
    @State private var review: GitHubPullReview?
    @State private var method = GitHubMergeMethod.merge
    @State private var reading = false
    @State private var writing = false
    @State private var error: String?
    @State private var result: String?
    @State private var resultURL: URL?
    @State private var confirmation: PullIntent?
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(route.mode == .create ? L10n.text("创建 Pull Request") : L10n.text("检查与合并 Pull Request")).font(.title2.bold())
                Spacer()
                Button { generation = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help(L10n.text("刷新仓库和 PR 状态")).disabled(reading || writing)
            }
            Text([route.profile.name, settings.map { "@" + $0.login }, route.repository.name].compactMap { $0 }.joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Divider()
            if reading {
                ProgressView(L10n.text("正在读取 GitHub…")).controlSize(.small)
            } else if let settings, result == nil {
                if route.mode == .create { createForm }
                else { mergeForm(settings) }
            }
            if let error {
                Label(L10n.message(error), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .font(.callout).textSelection(.enabled)
            }
            if let result {
                Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if let resultURL { Link(L10n.text("在 GitHub 查看 PR ↗"), destination: resultURL) }
            }
            Divider()
            HStack {
                Button(L10n.text("关闭")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(writing)
                Spacer()
                if writing { ProgressView().controlSize(.small) }
                else if result == nil {
                    Button(route.mode == .create ? L10n.text("创建 PR…") : L10n.text("合并 PR…")) {
                        if let intent { confirmation = intent; confirming = true }
                    }
                    .buttonStyle(.borderedProminent).disabled(intent == nil)
                }
            }
        }
        .padding(22).frame(width: 560)
        .interactiveDismissDisabled(writing)
        .task(id: generation) { await load() }
        .task(id: "\(generation):\(number)") { await inspect() }
        .alert(confirmation.map { L10n.text("确认") + $0.label + "？" } ?? "", isPresented: $confirming, presenting: confirmation) { intent in
            Button(L10n.text("取消"), role: .cancel) {}
            Button(L10n.text("确认") + intent.label) { submit(intent) }
        } message: { intent in
            Text("@\(settings?.login ?? "") · \(route.repository.name)\n\(intent.summary)")
        }
    }

    @ViewBuilder private var createForm: some View {
        if branches.count < 2 {
            Text(L10n.text("此仓库需要至少两个分支才能创建 PR。")).foregroundStyle(.secondary)
        } else {
            Picker(L10n.text("目标分支"), selection: $base) {
                ForEach(branches, id: \.self) { Text($0).tag($0) }
            }
            Picker(L10n.text("源分支"), selection: $head) {
                Text(L10n.text("选择分支")).tag("")
                ForEach(branches.filter { $0 != base }, id: \.self) { Text($0).tag($0) }
            }
            .onChange(of: base) { _, value in if value == head { head = "" } }
            TextField(L10n.text("PR 标题"), text: $title).textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder private func mergeForm(_ settings: GitHubPullSettings) -> some View {
        if let requested = route.preferredPullNumber, !pulls.contains(where: { $0.number == requested }) {
            Text(L10n.text("PR #\(requested) 已离开此仓库的开放列表。")).foregroundStyle(.secondary)
            if let url = route.repository.url { Link(L10n.text("在 GitHub 查看 PR ↗"), destination: url.appending(path: "pull/\(requested)")) }
        } else if pulls.isEmpty { Text(L10n.text("此仓库没有开放的 PR。")).foregroundStyle(.secondary) }
        else {
            Picker(L10n.text("开放的 PR"), selection: $number) {
                ForEach(pulls) { pull in Text("#\(pull.number)  \(pull.title)").tag(pull.number) }
            }.disabled(writing)
            if let review, review.pull.number == number {
                let pull = review.pull
                Text("\(pull.head.label) → \(pull.base.label)").font(.headline).textSelection(.enabled)
                Text("\(pull.head.sha) · " + mergeability(pull))
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                if let url = route.repository.url { Link(L10n.text("在 GitHub 查看 #\(pull.number) ↗"), destination: url.appending(path: "pull/\(pull.number)")) }
                Text(L10n.text("此提交的 CI 检查")).font(.headline)
                if review.checks.isEmpty && review.checkErrors.isEmpty { Text(L10n.text("此提交暂无检查记录。")).foregroundStyle(.secondary) }
                if !review.checks.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(review.checks) { check in
                                HStack {
                                    Text(check.name).lineLimit(1).truncationMode(.middle).help(check.name)
                                    Spacer()
                                    Text(L10n.label(GitHubWorkflowRun.presentation(for: check.state).label)).foregroundStyle(check.passed ? Color.green : Color.orange)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: min(126, CGFloat(review.checks.count) * 22))
                }
                ForEach(review.checkErrors, id: \.self) { Text(L10n.message($0)).font(.caption).foregroundStyle(.orange) }
                if settings.methods.isEmpty { Text(L10n.text("此账号没有可用的合并方式。")).foregroundStyle(.secondary) }
                else {
                    Picker(L10n.text("合并方式"), selection: $method) {
                        ForEach(settings.methods) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
            } else if error == nil { ProgressView(L10n.text("正在检查所选 PR…")).controlSize(.small) }
        }
    }

    private func mergeability(_ pull: GitHubPull) -> String {
        if pull.draft { return L10n.text("草稿") }
        switch pull.mergeable_state {
        case "clean": return L10n.text("可以合并")
        case "unstable": return L10n.text("有检查尚未通过")
        case "blocked": return L10n.text("受仓库规则限制")
        case "dirty": return L10n.text("存在合并冲突")
        case "behind": return L10n.text("源分支需要更新")
        case "has_hooks": return L10n.text("等待服务器合并钩子")
        default: return pull.mergeable_state == "unknown" ? L10n.text("GitHub 正在计算") : (pull.mergeable_state ?? L10n.text("GitHub 正在计算"))
        }
    }

    private var intent: PullIntent? {
        guard !reading, !writing, let settings,
              services.githubAccessRevision(for: route.profile.id) == route.revision else { return nil }
        if route.mode == .create {
            let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, branches.contains(head), branches.contains(base), base != head else { return nil }
            return .create(base: base, head: head, title: value)
        }
        guard let review, review.pull.number == number, review.canMerge, settings.methods.contains(method) else { return nil }
        return .merge(review.pull, method)
    }

    private func access<T>(writing: Bool = false, _ body: (GitHubPulls) async throws -> T) async throws -> T {
        try await services.withGitHubRepository(for: route.profile.id, repository: route.repository, revision: route.revision, writing: writing) { key in
            try await body(GitHubPulls(repository: route.repository, apiKey: key))
        }
    }

    private func load() async {
        reading = true
        settings = nil; review = nil; number = 0; error = nil; result = nil; resultURL = nil
        defer { if !Task.isCancelled { reading = false } }
        do {
            try await access { api in
                let current = try await api.settings()
                if route.mode == .create {
                    let options = try await api.branches()
                    try Task.checkCancellation()
                    branches = options
                    if !options.contains(base) { base = options.contains(current.defaultBranch) ? current.defaultBranch : (options.first ?? "") }
                    if !options.contains(head) || base == head { head = "" }
                } else {
                    let options = try await api.openPulls()
                    try Task.checkCancellation()
                    pulls = options
                    if let requested = route.preferredPullNumber {
                        number = options.first { $0.number == requested }?.number ?? 0
                    } else { number = options.first?.number ?? 0 }
                    method = current.methods.first ?? .merge
                }
                settings = current
            }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func inspect() async {
        let selected = number
        review = nil
        guard selected > 0 else { return }
        error = nil
        do {
            let value = try await access { try await $0.review(number: selected) }
            if !Task.isCancelled && number == selected { review = value }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func submit(_ intent: PullIntent) {
        guard !writing, let login = settings?.login else { return }
        writing = true; error = nil
        Task { @MainActor in
            defer { writing = false }
            do {
                let value: (String, Int) = try await access(writing: true) { api in
                    switch intent {
                    case let .create(base, head, title):
                        let pull = try await api.create(base: base, head: head, title: title, login: login)
                        return (L10n.text("已创建 PR #\(pull.number)"), pull.number)
                    case let .merge(pull, method):
                        let sha = try await api.merge(pull, method: method, login: login)
                        return (L10n.text("已合并 PR #\(pull.number) · \(sha.prefix(7))"), pull.number)
                    }
                }
                result = value.0; resultURL = route.repository.url?.appending(path: "pull/\(value.1)")
            } catch {
                self.error = error.localizedDescription + L10n.text(" 请刷新并核对 GitHub 上的 PR 状态。")
                if route.mode == .merge { review = nil }
            }
        }
    }
}
