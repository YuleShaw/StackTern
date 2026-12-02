import Foundation

public struct GitHubWorkflowRun: Equatable, Sendable {
    public let name: String
    public let status: String
    public let conclusion: String?
    public let branch: String?
    public let sha: String
    public let updatedAt: Date
    public let url: URL

    public init(name: String, status: String, conclusion: String?, branch: String?, sha: String,
                updatedAt: Date, url: URL) {
        self.name = name
        self.status = status
        self.conclusion = conclusion
        self.branch = branch
        self.sha = sha
        self.updatedAt = updatedAt
        self.url = url
    }
}

extension ServiceCatalog {
    public func githubAuthenticatedLogin(apiKey: String) async throws -> String {
        struct User: Decodable { let login: String }
        let (user, _): (User, _) = try await githubGet(URL(string: "https://api.github.com/user")!, apiKey: apiKey)
        return user.login
    }

    func githubRepositories(apiKey: String) async throws -> [ServiceResource] {
        struct Repository: Decodable {
            let id: Int64
            let full_name, default_branch: String
            let pushed_at: Date?
        }
        var resources: [ServiceResource] = []
        var ids = Set<Int64>()
        var page = 1
        while true {
            var url = URLComponents(string: "https://api.github.com/user/repos")!
            url.queryItems = [.init(name: "affiliation", value: "owner,collaborator,organization_member"),
                              .init(name: "per_page", value: "100"), .init(name: "page", value: String(page))]
            let (repos, http): ([Repository], _) = try await githubGet(url.url!, apiKey: apiKey)
            for repo in repos where ids.insert(repo.id).inserted {
                let location = try Self.githubRepositoryPath(repo.full_name)
                let detail = [repo.default_branch, repo.pushed_at.map { "推送 " + $0.formatted(date: .abbreviated, time: .shortened) }]
                    .compactMap { $0 }.joined(separator: " · ")
                resources.append(ServiceResource(id: String(repo.id), name: repo.full_name, detail: detail,
                    url: URL(string: "https://github.com")!.appending(path: location),
                    defaultBranch: repo.default_branch, pushedAt: repo.pushed_at))
            }
            guard let number = try Self.githubNextPage(http, after: page) else { return resources }
            page = number
        }
    }

    static func githubNextPage(_ http: HTTPURLResponse, after page: Int) throws -> Int? {
        guard let link = http.value(forHTTPHeaderField: "Link"),
              let match = link.firstMatch(of: #/<([^>]+)>;\s*rel="next"/#) else { return nil }
        // Only take the next page number. All authenticated URLs are built on our fixed GitHub endpoint.
        guard let next = URLComponents(string: String(match.output.1))?.queryItems?.first(where: { $0.name == "page" })?.value,
              let number = Int(next), number > page else { throw CFError("GitHub 返回了无效的仓库分页链接。") }
        return number
    }

    public func githubLatestRun(repository: String, repositoryID: String, apiKey: String) async throws -> GitHubWorkflowRun? {
        struct Runs: Decodable {
            struct Run: Decodable {
                struct Repository: Decodable { let id: Int64 }
                let id: Int64
                let name, conclusion, head_branch: String?
                let status, head_sha, display_title: String
                let updated_at: Date
                let repository: Repository
            }
            let workflow_runs: [Run]
        }
        let path = try Self.githubRepositoryPath(repository)
        let url = URL(string: "https://api.github.com/repos")!.appending(path: path).appending(path: "actions/runs")
            .appending(queryItems: [.init(name: "per_page", value: "1")])
        let (runs, _): (Runs, _) = try await githubGet(url, apiKey: apiKey)
        guard let run = runs.workflow_runs.first else { return nil }
        guard String(run.repository.id) == repositoryID else {
            throw CFError("仓库标识已经变更，请刷新 GitHub 仓库列表。")
        }
        return GitHubWorkflowRun(name: run.name ?? run.display_title, status: run.status, conclusion: run.conclusion,
            branch: run.head_branch, sha: run.head_sha, updatedAt: run.updated_at,
            url: URL(string: "https://github.com")!.appending(path: path).appending(path: "actions/runs/\(run.id)"))
    }

    static func githubRepositoryPath(_ fullName: String) throws -> String {
        let parts = fullName.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._")
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." &&
            $0.unicodeScalars.allSatisfy(allowed.contains) }) else { throw CFError("GitHub 仓库名称无效。") }
        return fullName
    }

    func githubGet<T: Decodable>(_ url: URL, apiKey: String) async throws -> (T, HTTPURLResponse) {
        try await githubRequest(url, apiKey: apiKey, permission: "查看工作流需要 Actions 只读权限。")
    }

    func githubRequest<T: Decodable>(_ url: URL, apiKey: String, method: String = "GET", body: Data? = nil,
                                     permission: String) async throws -> (T, HTTPURLResponse) {
        guard !apiKey.isEmpty, !apiKey.contains(where: \.isWhitespace) else { throw CFError("请输入有效的 GitHub 访问令牌。") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("StackTern", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw CFError("未收到 GitHub 的 HTTP 响应。") }
        guard (200..<300).contains(http.statusCode) else {
            let message: String
            switch http.statusCode {
            case 429,
                 403 where http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" ||
                    http.value(forHTTPHeaderField: "Retry-After") != nil:
                message = "GitHub 请求已限流，请稍后刷新。"
            case 401: message = "GitHub 凭据已失效，请重新连接。"
            case 403, 404: message = "请检查 GitHub 账号、仓库访问权限和仓库规则。" + permission
            case 405: message = "GitHub 当前不允许合并，请检查分支保护、必需审核、检查和合并队列。"
            case 409: message = "PR 或分支已更新，请刷新并重新确认。"
            case 422: message = "GitHub 拒绝了请求，请检查分支、现有 PR 或仓库允许的合并方式。"
            case 301, 302, 307, 308: message = "资源地址已变更，请刷新 GitHub 仓库列表。"
            default: message = "GitHub 请求失败，请稍后刷新。"
            }
            let explanation = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            let detail = method == "GET" ? nil : explanation?.replacingOccurrences(of: apiKey, with: "•••")
            throw CFError("HTTP \(http.statusCode) · " + message + (detail.map { " " + $0.prefix(300) } ?? ""))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try decoder.decode(T.self, from: data), http)
    }
}
