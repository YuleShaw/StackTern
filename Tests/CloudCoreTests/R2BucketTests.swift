@testable import CloudCore
import Foundation
import Testing

private final class R2Fixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "api.cloudflare.com", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "cf-r2-jurisdiction") == "fedramp-high",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer sample",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              query.contains(URLQueryItem(name: "per_page", value: "100")) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let next = "page +/="
        let cursor = query.first { $0.name == "cursor" }?.value
        let result: String
        switch (url.path, cursor) {
        case ("/client/v4/accounts/alpha/r2/buckets", nil):
            result = #"{"success":true,"result":{"buckets":[{"name":"first","location":"enam","storage_class":"Standard"}]},"result_info":{"cursor":"page +/=","total_count":2}}"#
        case ("/client/v4/accounts/alpha/r2/buckets", next):
            #expect(!url.absoluteString.contains("+"))
            result = #"{"success":true,"result":{"buckets":[{"name":"second"}]},"result_info":{"total_count":2}}"#
        case ("/client/v4/accounts/repeated/r2/buckets", _):
            result = #"{"success":true,"result":{"buckets":[]},"result_info":{"cursor":"repeated","total_count":2}}"#
        case ("/client/v4/accounts/incomplete/r2/buckets", nil):
            result = #"{"success":true,"result":{"buckets":[]}}"#
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct R2BucketTests {
    @Test func restPaginationPreservesAccountAndJurisdictionAndRejectsPartialLists() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [R2Fixture.self]
        let session = URLSession(configuration: configuration)
        let client = CFClient(accountID: "alpha", token: "sample", session: session)
        let buckets = try await client.r2Buckets(in: .fedrampHigh)
        #expect(buckets.map(\.name) == ["first", "second"])
        #expect(buckets.first?.location == "enam")
        #expect(buckets.first?.storage_class == "Standard")
        for account in ["repeated", "incomplete"] {
            let partial = CFClient(accountID: account, token: "sample", session: session)
            await #expect(throws: CloudCore.CFError.self) { try await partial.r2Buckets(in: .fedrampHigh) }
        }
    }
}
