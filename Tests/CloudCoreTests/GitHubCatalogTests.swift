import Foundation
import Testing
@testable import CloudCore

private final class GitHubFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let auth = request.value(forHTTPHeaderField: "Authorization")
        var headers: [String: String] = [:]
        var status = 200
        var json = ""
        if request.httpMethod != "GET" || url.host != "api.github.com" || url.scheme != "https" ||
            request.value(forHTTPHeaderField: "X-GitHub-Api-Version") != "2026-03-10" ||
            request.value(forHTTPHeaderField: "User-Agent") != "StackTern" ||
            request.value(forHTTPHeaderField: "Accept") != "application/vnd.github+json" {
            status = 400
        } else if url.path == "/user/repos",
                  query.contains(.init(name: "affiliation", value: "owner,collaborator,organization_member")),
                  query.contains(.init(name: "per_page", value: "100")), auth == "Bearer fixture-a" {
            if query.contains(.init(name: "page", value: "1")) {
                headers["Link"] = #"<https://api.github.com/user/repos?affiliation=owner,collaborator,organization_member&page=2>; rel="next", <https://api.github.com/user/repos?page=2>; rel="last""#
                json = #"[{"id":8324180780,"full_name":"owner/.github","default_branch":"trunk","pushed_at":"2025-06-14T10:05:20Z"}]"#
            } else if query.contains(.init(name: "page", value: "2")) {
                json = #"[{"id":8324180780,"full_name":"owner/.github","default_branch":"trunk","pushed_at":null},{"id":19,"full_name":"team/other","default_branch":"main","pushed_at":null}]"#
            } else { status = 422 }
        } else if url.path == "/user", auth == "Bearer fixture-a" {
            json = #"{"login":"fixture-user"}"#
        } else if url.path == "/repos/owner/.github/actions/runs", query == [.init(name: "per_page", value: "1")] {
            switch auth {
            case "Bearer fixture-a":
                json = #"{"workflow_runs":[{"id":9921199898,"name":"Build","display_title":"Compile","status":"in_progress","conclusion":null,"head_branch":"main","head_sha":"fc107bcf0","repository":{"id":8324180780},"updated_at":"2025-06-14T10:05:20Z"}]}"#
            case "Bearer fixture-empty": json = #"{"workflow_runs":[]}"#
            case "Bearer fixture-forbidden": status = 403
            case "Bearer fixture-limited":
                headers["X-RateLimit-Remaining"] = "0"
                status = 403
            default: status = 401
            }
        } else { status = 401 }
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct GitHubCatalogTests {
    private var catalog: ServiceCatalog {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GitHubFixture.self]
        return ServiceCatalog(session: URLSession(configuration: config))
    }

    @Test func allAffiliationsAndPagesUseStableIDsAndScopedCredential() async throws {
        let rows = try await catalog.resources(kind: .github, config: .init(), apiKey: "fixture-a")
        #expect(rows.map(\.id) == ["8324180780", "19"])
        #expect(rows.map(\.name) == ["owner/.github", "team/other"])
        #expect(rows[0].url?.absoluteString == "https://github.com/owner/.github")
        #expect(rows[0].defaultBranch == "trunk" && rows[0].pushedAt != nil)
        #expect(rows[0].detail.contains("trunk") && rows[0].detail.contains("推送"))
        #expect(rows[1].pushedAt == nil && rows[1].detail == "main")
        #expect(try await catalog.githubAuthenticatedLogin(apiKey: "fixture-a") == "fixture-user")
        await #expect(throws: CloudCore.CFError.self) {
            try await catalog.resources(kind: .github, config: .init(), apiKey: "fixture-b")
        }
    }

    @Test func latestRunKeepsStateAndRepositoryIdentity() async throws {
        let run = try #require(try await catalog.githubLatestRun(repository: "owner/.github", repositoryID: "8324180780", apiKey: "fixture-a"))
        #expect(run.name == "Build" && run.status == "in_progress" && run.conclusion == nil)
        #expect(run.branch == "main" && run.sha == "fc107bcf0")
        #expect(run.url.absoluteString == "https://github.com/owner/.github/actions/runs/9921199898")
        #expect(try await catalog.githubLatestRun(repository: "owner/.github", repositoryID: "8324180780", apiKey: "fixture-empty") == nil)
        await #expect(throws: CloudCore.CFError.self) {
            try await catalog.githubLatestRun(repository: "owner/.github", repositoryID: "moved", apiKey: "fixture-a")
        }
    }

    @Test func actionsPermissionAndRateLimitAreDistinguishableFromNoRuns() async {
        for (token, message) in [("fixture-forbidden", "Actions"), ("fixture-limited", "限流"), ("expired", "401")] {
            do {
                _ = try await catalog.githubLatestRun(repository: "owner/.github", repositoryID: "8324180780", apiKey: token)
                Issue.record("Expected a GitHub error")
            } catch {
                #expect(error.localizedDescription.contains(message))
                #expect(!error.localizedDescription.contains(token))
            }
        }
        await #expect(throws: CloudCore.CFError.self) {
            try await catalog.githubLatestRun(repository: "../owner", repositoryID: "8324180780", apiKey: "fixture-a")
        }
    }
}
