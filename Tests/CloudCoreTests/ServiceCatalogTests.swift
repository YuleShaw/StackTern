import Foundation
import Testing
@testable import CloudCore

private final class CatalogFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let auth = request.value(forHTTPHeaderField: "Authorization")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var status = 200
        var json = "[]"
        guard request.httpMethod == "GET" else { fatalError("Catalog must only issue GET requests") }
        switch (url.host, url.path, auth) {
        case ("console.neon.tech", "/api/v2/projects", "Bearer fixture-neon"):
            if query.contains(URLQueryItem(name: "org_id", value: "org-test")) {
                if query.contains(URLQueryItem(name: "cursor", value: "second")) {
                    json = #"{"projects":[{"id":"p2","name":"preview"}],"pagination":{}}"#
                } else {
                    json = #"{"projects":[{"id":"p1","name":"main","region_id":"aws-us-east-2","pg_version":17}],"pagination":{"cursor":"second"}}"#
                }
            } else {
                json = #"{"projects":[],"unavailable_project_ids":["retry"]}"#
            }
        case ("api.upstash.com", "/v2/redis/databases", "Basic " + Data("me@example.com:fixture-redis".utf8).base64EncodedString()):
            json = #"[{"database_id":"r1","database_name":"cache","state":"active","region":"global","primary_region":"us-east-1","database_type":"free","password":"do-not-display","rest_token":"do-not-display"}]"#
        case ("api.example", "/status", "Bearer fixture-custom"):
            json = #"{"services":{"items":[{"id":17,"meta":{"title":"Storefront","latency_ms":25}},{"id":42,"meta":{"title":"Storefront","latency_ms":0}}]}}"#
        case ("api.example", "/header", nil) where request.value(forHTTPHeaderField: "X-Client-ID") == "fixture-custom":
            json = #"{"name":"custom header"}"#
        case ("api.example", "/public", nil):
            json = #"{"name":"API","healthy":true}"#
        case ("api.example", "/denied", _):
            status = 403
            json = #"{"message":"server reflected fixture-custom"}"#
        default:
            status = 401
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct ServiceCatalogTests {
    private var catalog: ServiceCatalog {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogFixture.self]
        return ServiceCatalog(session: URLSession(configuration: config))
    }

    @Test func neonMaintainsOrganizationWhilePagingAndRejectsIncompleteData() async throws {
        let rows = try await catalog.resources(kind: .neon, config: .init(organizationID: "org-test"), apiKey: "fixture-neon")
        #expect(rows.map(\.id) == ["p1", "p2"])
        #expect(rows[0].detail == "Postgres 17 · aws-us-east-2")
        #expect(rows[0].url?.lastPathComponent == "p1")
        await #expect(throws: CloudCore.CFError.self) {
            try await catalog.resources(kind: .neon, config: .init(), apiKey: "fixture-neon")
        }
    }

    @Test func upstashSelectsOnlyDisplayMetadataAndUsesManagementAuth() async throws {
        let rows = try await catalog.resources(kind: .upstash, config: .init(email: "me@example.com"), apiKey: "fixture-redis")
        #expect(rows == [ServiceResource(id: "r1", name: "cache", detail: "active · us-east-1 · free",
                                         url: URL(string: "https://console.upstash.com/redis/r1"))])
        await #expect(throws: CloudCore.CFError.self) {
            try await catalog.resources(kind: .upstash, config: .init(email: "other@example.com"), apiKey: "fixture-redis")
        }
    }

    @Test func customMapsNestedListsAndSingleObjectsWithStableIdentity() async throws {
        let config = ServiceConfig(endpoint: "https://api.example/status", listPath: "services.items",
                                   namePath: "meta.title", detailPath: "meta.latency_ms")
        let rows = try await catalog.resources(kind: .custom, config: config, apiKey: "fixture-custom")
        #expect(rows == [.init(id: "17", name: "Storefront", detail: "25"), .init(id: "42", name: "Storefront", detail: "0")])
        let object = ServiceConfig(endpoint: "https://api.example/public", namePath: "name", detailPath: "healthy")
        #expect(try await catalog.resources(kind: .custom, config: object, apiKey: "") == [.init(id: "API", name: "API", detail: "true")])
        let header = ServiceConfig(endpoint: "https://api.example/header", namePath: "name", keyHeader: "X-Client-ID")
        #expect(try await catalog.resources(kind: .custom, config: header, apiKey: "fixture-custom").first?.name == "custom header")
        var malformed = config
        malformed.listPath = "absent"
        await #expect(throws: CloudCore.CFError.self) {
            try await catalog.resources(kind: .custom, config: malformed, apiKey: "fixture-custom")
        }
    }

    @Test func customCredentialsNeverGoInURLsOrReflectedErrors() async {
        for address in ["http://api.example/feed", "https://name:pass@api.example/feed", "https://api.example/feed?api_key=value"] {
            #expect(throws: CloudCore.CFError.self) { try ServiceCatalog.customURL(address) }
        }
        do {
            _ = try await catalog.resources(kind: .custom, config: .init(endpoint: "https://api.example/denied", namePath: "name"), apiKey: "fixture-custom")
            Issue.record("Expected an authorization error")
        } catch {
            #expect(error.localizedDescription.contains("403"))
            #expect(!error.localizedDescription.contains("fixture-custom"))
        }
    }
}
