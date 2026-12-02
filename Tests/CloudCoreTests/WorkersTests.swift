import CloudCore
import Foundation
import Testing

private final class WorkersFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let tags = query.first { $0.name == "external_script_ids" }?.value
        let firstBatch = (0..<20).map { "tag-\($0)" }.joined(separator: ",")
        let count = query.first { $0.name == "per_page" }?.value
        let base = "/client/v4/accounts/workers-test/"
        let failedPR: [String: Any] = [
            "status": "stopped", "build_outcome": "fail",
            "build_trigger_metadata": ["branch": "preview", "commit_hash": "ea7654321", "build_trigger_source": "pull_request"],
            "pull_request": ["pull_request_url": "https://github.com/example/project/pull/3"]
        ]
        let status: Int
        let result: Any
        switch (path, tags) {
        case (base + "workers/scripts", nil):
            var scripts = (0...20).map { ["id": "worker-\($0)", "tag": "tag-\($0)"] }
            scripts.append(["id": "untagged"])
            result = scripts
            status = 200
        case (base + "builds/builds/latest", firstBatch):
            result = ["builds": [
                "tag-0": failedPR,
                "tag-1": ["status": "running"],
                "tag-2": NSNull()
            ] as [String: Any]]
            status = 200
        case (base + "builds/builds/latest", "tag-20"):
            result = NSNull()
            status = 403
        case (base + "builds/workers/tag-0/builds", nil) where count == "20":
            result = [failedPR]
            status = 200
        case (base + "workers/scripts/worker-0/deployments", nil) where count == "1":
            result = ["deployments": [
                ["id": "prior-deploy", "created_on": "2026-12-01T10:00:00Z",
                 "source": "wrangler", "versions": [["version_id": "prior-version", "percentage": 100]]]
            ]]
            status = 200
        default:
            result = NSNull()
            status = 404
        }

        let data = try! JSONSerialization.data(withJSONObject: [
            "success": status == 200, "result": result,
            "errors": status == 200 ? [] : [["code": 10000, "message": "Permission denied"]]
        ] as [String: Any])
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct WorkersTests {
    private func client() -> CFClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WorkersFixture.self]
        return CFClient(accountID: "workers-test", token: "fixture-token", session: URLSession(configuration: config))
    }

    @Test func distinguishesMissingBuildFromFailedQueryAcrossBatchBoundary() async throws {
        let overview = try await client().workerOverview()
        #expect(overview.scripts.count == 22)
        #expect(overview.buildsByTag["tag-0"]?.state == .failed)
        #expect(overview.buildsByTag["tag-1"]?.state == .running)
        #expect(overview.buildsByTag["tag-2"] == nil)
        #expect(overview.issuesByName["worker-2"] == nil)
        #expect(overview.issuesByName["worker-20"]?.contains("403") == true)
        #expect(overview.issuesByName["untagged"] != nil)
        #expect(overview.issuesByName.count == 2)
    }

    @Test func loadsPreviewHistoryByTagAndServingDeploymentByName() async throws {
        let api = client()
        let history = try await api.recentBuilds(tag: "tag-0")
        let record = try #require(history.first)
        #expect(record.state == .failed)
        #expect(record.git?.branch == "preview")
        #expect(record.git?.commit == "ea7654321")
        #expect(record.git?.trigger == "pull_request")
        #expect(record.pullRequest?.url == "https://github.com/example/project/pull/3")
        let current = try await api.activeDeployment(scriptName: "worker-0")
        #expect(current?.id == "prior-deploy")
        #expect(current?.versions.first?.percentage == 100)
    }

    @Test func onlyConfirmedSuccessIsGreen() throws {
        func state(_ fields: [String: String]) throws -> WorkerBuildState {
            let data = try JSONEncoder().encode(fields)
            return try JSONDecoder().decode(WorkerBuild.self, from: data).state
        }
        #expect(try state(["status": "stopped"]) == .unknown(nil))
        #expect(try state(["status": "stopped", "build_outcome": "success"]) == .succeeded)
        #expect(try state(["status": "stopped", "build_outcome": "cancelled"]) == .cancelled)
        #expect(try state(["build_outcome": "skipped"]) == .skipped)
        #expect(try state(["build_outcome": "terminated"]).isFailure)
        #expect(try state(["status": "queued"]).isActive)
        #expect(try state(["status": "initializing"]).isActive)
        #expect(try state(["status": "new-status"]) == .unknown("new-status"))
    }
}
