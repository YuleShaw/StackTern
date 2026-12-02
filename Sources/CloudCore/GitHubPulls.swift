import Foundation

public enum GitHubMergeMethod: String, CaseIterable, Identifiable, Sendable {
    case merge, squash, rebase
    public var id: Self { self }
}

public struct GitHubPull: Decodable, Identifiable, Sendable {
    public struct Ref: Decodable, Sendable {
        public let ref, label, sha: String
        struct Owner: Decodable { let id: Int64 }
        let repo: Owner?
    }
    public let number: Int
    public let title, state: String
    public let head, base: Ref
    public let draft: Bool
    public let mergeable: Bool?
    public let mergeable_state: String?
    public var id: Int { number }
}

public struct GitHubPullCheck: Identifiable, Sendable {
    public let id, name, state: String
    public var passed: Bool { ["success", "neutral", "skipped"].contains(state) }
}

public struct GitHubPullReview: Sendable {
    public let pull: GitHubPull
    public let checks: [GitHubPullCheck]
    public let checkErrors: [String]
    public var canMerge: Bool {
        // Non-required checks can leave a mergeable PR "unstable". GitHub enforces its required checks and reviews.
        pull.state == "open" && !pull.draft && pull.mergeable == true &&
        ["clean", "unstable", "has_hooks"].contains(pull.mergeable_state ?? "")
    }
}

public struct GitHubPullSettings: Sendable {
    public let defaultBranch: String
    public let methods: [GitHubMergeMethod]
    public let login: String
}

/// A short-lived client for the repository and credential selected in the management window.
public struct GitHubPulls: Sendable {
    private let catalog: ServiceCatalog
    private let repoURL: URL
    private let repositoryID: String
    private let apiKey: String

    public init(repository: ServiceResource, apiKey: String, catalog: ServiceCatalog = ServiceCatalog()) throws {
        let path = try ServiceCatalog.githubRepositoryPath(repository.name)
        self.catalog = catalog
        self.repoURL = URL(string: "https://api.github.com/repos")!.appending(path: path)
        self.repositoryID = repository.id
        self.apiKey = apiKey
    }

    private struct Repo: Decodable {
        let id: Int64
        let default_branch: String
        let allow_merge_commit, allow_squash_merge, allow_rebase_merge: Bool?
        struct Permissions: Decodable { let push: Bool }
        let permissions: Permissions?
    }

    private func verifiedRepository() async throws -> Repo {
        let (repo, _): (Repo, _) = try await catalog.githubRequest(repoURL, apiKey: apiKey, permission: "仓库需要 Metadata 读取权限。")
        guard String(repo.id) == repositoryID else { throw CFError("仓库标识已改变，请刷新仓库列表。") }
        return repo
    }

    /// Empty PR lists contain no base repository ID, so verify the repository before treating a list as empty.
    public func pendingPullNumbers() async throws -> Set<Int> {
        let pulls = try await openPulls()
        if pulls.isEmpty { _ = try await verifiedRepository() }
        return Set(pulls.filter { !$0.draft && $0.state == "open" }.map(\.number))
    }

    public func settings() async throws -> GitHubPullSettings {
        async let user = catalog.githubAuthenticatedLogin(apiKey: apiKey)
        let repo = try await verifiedRepository()
        var methods: [GitHubMergeMethod] = []
        if repo.permissions?.push == true {
            if repo.allow_merge_commit != false { methods.append(.merge) }
            if repo.allow_squash_merge != false { methods.append(.squash) }
            if repo.allow_rebase_merge != false { methods.append(.rebase) }
        }
        return try await GitHubPullSettings(defaultBranch: repo.default_branch, methods: methods, login: user)
    }

    private func pages<Page: Decodable, Row>(_ url: URL, permission: String, rows: (Page) throws -> [Row]) async throws -> [Row] {
        var results: [Row] = []
        var page = 1
        while true {
            try Task.checkCancellation()
            let query = url.appending(queryItems: [.init(name: "per_page", value: "100"), .init(name: "page", value: String(page))])
            let (value, http): (Page, _) = try await catalog.githubRequest(query, apiKey: apiKey, permission: permission)
            results += try rows(value)
            guard let next = try ServiceCatalog.githubNextPage(http, after: page) else { return results }
            page = next
        }
    }

    public func branches() async throws -> [String] {
        struct Branch: Decodable { let name: String }
        return try await pages(repoURL.appending(component: "branches"), permission: "查看分支需要 Contents 读取权限。") {
            (page: [Branch]) in page.map(\.name)
        }
    }

    public func openPulls() async throws -> [GitHubPull] {
        let url = repoURL.appending(component: "pulls").appending(queryItems: [.init(name: "state", value: "open")])
        return try await pages(url, permission: "查看 PR 需要 Pull requests 读取权限。") { (pulls: [GitHubPull]) in
            try pulls.map(verified)
        }
    }

    private func verified(_ pull: GitHubPull) throws -> GitHubPull {
        guard pull.base.repo.map({ String($0.id) }) == repositoryID, pull.number > 0,
              [40, 64].contains(pull.head.sha.utf8.count), pull.head.sha.utf8.allSatisfy({
                  (48...57).contains($0) || (97...102).contains($0)
              }) else { throw CFError("GitHub 返回的 PR 与所选仓库不符。") }
        return pull
    }

    public func review(number: Int) async throws -> GitHubPullReview {
        guard number > 0 else { throw CFError("PR 编号无效。") }
        let (value, _): (GitHubPull, _) = try await catalog.githubRequest(repoURL.appending(path: "pulls/\(number)"), apiKey: apiKey,
                                                                         permission: "查看 PR 需要 Pull requests 读取权限。")
        let pull = try verified(value)
        guard pull.number == number else { throw CFError("GitHub 返回的 PR 编号不符。") }
        let sha = pull.head.sha
        var checks: [GitHubPullCheck] = [], errors: [String] = []
        struct CheckRuns: Decodable {
            struct Run: Decodable { let id: Int64; let name, head_sha, status: String; let conclusion: String? }
            let check_runs: [Run]
        }
        struct Statuses: Decodable {
            struct Status: Decodable { let id: Int64; let context, state: String }
            let sha: String
            let statuses: [Status]
        }
        let commit = repoURL.appending(path: "commits/\(sha)")
        do {
            checks += try await pages(commit.appending(component: "check-runs"), permission: "查看检查需要 Checks 读取权限。") {
                (page: CheckRuns) in try page.check_runs.map { run in
                    guard run.head_sha == sha else { throw CFError("GitHub 检查返回了其他提交的状态。") }
                    return GitHubPullCheck(id: "check-\(run.id)", name: run.name, state: run.conclusion ?? run.status)
                }
            }
        } catch { errors.append("Checks · " + error.localizedDescription) }
        do {
            checks += try await pages(commit.appending(component: "status"), permission: "查看提交状态需要 Commit statuses 读取权限。") {
                (page: Statuses) in
                guard page.sha == sha else { throw CFError("GitHub 返回了其他提交的状态。") }
                return page.statuses.map { GitHubPullCheck(id: "status-\($0.id)", name: $0.context, state: $0.state) }
            }
        } catch { errors.append("Commit statuses · " + error.localizedDescription) }
        return GitHubPullReview(pull: pull, checks: checks, checkErrors: errors)
    }

    public func create(base: String, head: String, title: String, login: String) async throws -> GitHubPull {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !base.isEmpty, !head.isEmpty, base != head else { throw CFError("请填写标题并选择不同的源分支和目标分支。") }
        let account = try await settings()
        guard !login.isEmpty, account.login.caseInsensitiveCompare(login) == .orderedSame else { throw CFError("GitHub 登录账号已改变，请重新确认。") }
        let available = try await branches()
        guard available.contains(base), available.contains(head) else { throw CFError("所选分支已改变，请刷新后重新选择。") }
        let body = try JSONEncoder().encode(["base": base, "head": head, "title": cleanTitle])
        try Task.checkCancellation()
        let (pull, _): (GitHubPull, _) = try await catalog.githubRequest(repoURL.appending(component: "pulls"), apiKey: apiKey,
            method: "POST", body: body, permission: "创建 PR 需要 Pull requests 写入权限。")
        return try verified(pull)
    }

    public func merge(_ selected: GitHubPull, method: GitHubMergeMethod, login: String) async throws -> String {
        _ = try verified(selected)
        let current = try await settings()
        guard !login.isEmpty, current.login.caseInsensitiveCompare(login) == .orderedSame else { throw CFError("GitHub 登录账号已改变，请重新确认。") }
        guard current.methods.contains(method) else { throw CFError("仓库未允许此合并方式，或此账号没有写入权限。") }
        let fresh = try await review(number: selected.number)
        guard fresh.pull.head.sha == selected.head.sha, fresh.pull.head.label == selected.head.label,
              fresh.pull.base.ref == selected.base.ref else {
            throw CFError("PR 的提交或目标分支已改变，请刷新后重新确认。")
        }
        guard fresh.canMerge else { throw CFError("此 PR 的检查、审核或合并状态尚未就绪，请刷新查看。") }
        let body = try JSONEncoder().encode(["sha": selected.head.sha, "merge_method": method.rawValue])
        struct Merge: Decodable { let merged: Bool; let sha: String? }
        try Task.checkCancellation()
        let (result, _): (Merge, _) = try await catalog.githubRequest(repoURL.appending(path: "pulls/\(selected.number)/merge"),
            apiKey: apiKey, method: "PUT", body: body, permission: "合并 PR 需要 Contents 写入权限和仓库合并权限。")
        guard result.merged, let sha = result.sha, !sha.isEmpty else { throw CFError("GitHub 尚未确认合并，请刷新 PR 状态。") }
        return sha
    }
}
