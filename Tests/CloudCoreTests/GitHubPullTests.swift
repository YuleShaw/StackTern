import Foundation
import Testing
@testable import CloudCore

private final class PullFixture: URLProtocol {
    static let sha = String(repeating: "a", count: 40)
    static let nextSHA = String(repeating: "b", count: 40)
    static let lock = NSLock()
    static var writes: [String: [[String:String]]] = [:]
    static func bodies(_ key: String) -> [[String:String]] {
        lock.withLock { writes[key] ?? [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func body() -> [String:String] {
        var bytes = Data()
        if let direct = request.httpBody { bytes = direct }
        else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = stream.read(&buf, maxLength: buf.count)
                if count <= 0 { break }
                bytes.append(buf, count: count)
            }
        }
        return (try? JSONSerialization.jsonObject(with: bytes)) as? [String:String] ?? [:]
    }

    static func pull(_ key: String, detail: Bool = true) -> [String:Any] {
        let changed = detail && key == "moved"
        let sha = changed ? nextSHA : sha
        return ["number":8,"title":"Feature","state":"open","draft":key == "draft","mergeable":key != "conflict",
                "mergeable_state":key == "protected" ? "blocked" : key == "unstable" ? "unstable" : "clean",
                "head":["ref":"dev","label":"fixture:dev","sha":sha,"repo":["id":9]],
                "base":["ref":detail && key == "new-base" ? "release" : "main","label":"fixture:main","sha":nextSHA,
                        "repo":["id":key == "other-pr" ? 11 : 9]]] as [String:Any]
    }

    override func startLoading() {
        let url = request.url!
        let key = String((request.value(forHTTPHeaderField:"Authorization") ?? "").dropFirst(7))
        var status = 200
        var json: Any = [:]
        var headers: [String:String] = [:]
        guard url.host == "api.github.com" else { client?.urlProtocol(self,didFailWithError:URLError(.badURL)); return }
        switch (request.httpMethod, url.path) {
        case ("GET", "/user"): json = ["login":"octo"]
        case ("GET", "/repos/team/app"):
            json = ["id":key == "other-repo" ? 12 : 9,"default_branch":"main","allow_merge_commit":true,
                    "allow_rebase_merge":false,"allow_squash_merge":true,"permissions":["push":true]] as [String:Any]
        case ("GET", "/repos/team/app/branches"):
            if url.query?.contains("page=2") == true { json = [["name":"dev"]] }
            else { json = [["name":"main"]]; headers["Link"] = #"<https://api.github.com/repos/team/app/branches?page=2>; rel="next""# }
        case ("GET", "/repos/team/app/pulls"): json = [Self.pull(key, detail:false)]
        case ("GET", "/repos/team/app/pulls/8"): json = Self.pull(key)
        case ("GET", _) where url.path.hasSuffix("/check-runs"):
            json = ["check_runs":[["id":3,"name":"unit","status":"completed",
                                   "conclusion":key == "unstable" ? "failure" : "success",
                                   "head_sha": key == "moved" ? Self.nextSHA : Self.sha] as [String:Any]]]
        case ("GET", _) where url.path.hasSuffix("/status"):
            if key == "no-status" { status = 403 }
            else { json = ["sha":key == "moved" ? Self.nextSHA : Self.sha,"statuses":[]] as [String:Any] }
        case ("POST", "/repos/team/app/pulls"), ("PUT", "/repos/team/app/pulls/8/merge"):
            let params = body()
            Self.lock.withLock { Self.writes[key,default:[]].append(params) }
            switch key {
            case "api-409": status = 409
            case "api-405": status = 405
            case "api-403": status = 403
            case "api-422": status = 422
            default:
                if request.httpMethod == "POST" { status = 201; json = Self.pull(key) }
                else { json = ["merged":key != "not-merged","sha":Self.nextSHA] as [String:Any] }
            }
        default: status = 404
        }
        let http = HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:headers)!
        client?.urlProtocol(self,didReceive:http,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:json))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct GitHubPullTests {
    private func api(_ key: String) throws -> GitHubPulls {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PullFixture.self]
        return try GitHubPulls(repository:.init(id:"9",name:"team/app",detail:""),apiKey:key,
                               catalog:ServiceCatalog(session:URLSession(configuration:config)))
    }

    @Test func createChecksBranchAccountRepositoryAndWritesOnce() async throws {
        let live = try api("create")
        #expect(try await live.branches() == ["main","dev"])
        let pull = try await live.create(base:"main",head:"dev",title:"  Feature  ",login:"Octo")
        #expect(pull.number == 8)
        #expect(PullFixture.bodies("create") == [["base":"main","head":"dev","title":"Feature"]])
        for key in ["other-repo", "wrong-login", "missing-branch", "same-branch"] {
            let scoped = try api(key)
            await #expect(throws: CloudCore.CFError.self) {
                try await scoped.create(base:"main",head:key == "missing-branch" ? "removed" : key == "same-branch" ? "main" : "dev",
                                        title:"Feature",login:key == "wrong-login" ? "other" : "octo")
            }
            #expect(PullFixture.bodies(key).isEmpty)
        }
    }

    @Test func mergeSendsExpectedSHAAndDoesNotElevateOrBypassGitHubRules() async throws {
        let client = try api("merge")
        let pull = try #require(try await client.openPulls().first)
        #expect(try await client.settings().methods == [.merge,.squash])
        let review = try await client.review(number:8)
        #expect(review.canMerge && review.checks.map(\.name) == ["unit"])
        #expect(try await client.merge(pull,method:.squash,login:"octo") == PullFixture.nextSHA)
        #expect(PullFixture.bodies("merge") == [["sha":PullFixture.sha,"merge_method":"squash"]])
        for key in ["protected","conflict","draft","moved","new-base","disabled-method","other-pr"] {
            let scoped = try api(key)
            await #expect(throws: CloudCore.CFError.self) {
                try await scoped.merge(pull,method:key == "disabled-method" ? .rebase : .merge,login:"octo")
            }
            #expect(PullFixture.bodies(key).isEmpty)
        }
    }

    @Test func optionalChecksAndProviderDenialsRemainVisible() async throws {
        let denied = try await api("no-status").review(number:8)
        #expect(denied.canMerge && denied.checkErrors.count == 1 && denied.checks.count == 1)
        let unstable = try await api("unstable").review(number:8)
        #expect(unstable.canMerge && unstable.checks.first?.state == "failure")
        for status in [403,405,409,422] {
            let key = "api-\(status)"
            let client = try api(key)
            let selected = try #require(try await client.openPulls().first)
            do {
                _ = try await client.merge(selected,method:.merge,login:"octo")
                Issue.record("Provider denial was accepted")
            } catch { #expect(error.localizedDescription.contains(String(status))) }
            #expect(PullFixture.bodies(key).count == 1)
        }
        let client = try api("not-merged")
        let selected = try #require(try await client.openPulls().first)
        await #expect(throws: CloudCore.CFError.self) { try await client.merge(selected,method:.merge,login:"octo") }
    }
}
