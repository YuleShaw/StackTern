import Foundation
import Testing
@testable import CloudCore

private final class DomainFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let path = url.path.replacingOccurrences(of: "/client/v4/", with: "")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems ?? []
        let record: [String: Any] = ["id":"rec", "type":"TXT", "name":"auth.example.net", "content":"  abc  ", "ttl":300]
        let zone: [String: Any] = ["id":"zone", "name":"example.net", "status":"active", "account":["id":"one"]]
        let binding: [String: Any] = ["id":"bound", "zone_id":"zone", "service":"worker", "hostname":"app.example.net", "enabled":true, "previews_enabled":true]
        var payload: Any?
        var pages = 1
        switch (request.httpMethod, path) {
        case ("GET", "zones") where query.contains(.init(name: "account.id", value: "one")):
            pages = 2
            payload = query.contains(.init(name: "page", value: "1")) ?
                [["id":"foreign", "name":"hidden.test", "status":"active", "account":["id":"two"]]] : [zone]
        case ("POST", "zones"):
            let expected: [String: Any] = ["account":["id":"one"], "name":"new.example", "type":"full"]
            if let body = requestBody(), NSDictionary(dictionary: body).isEqual(to: expected) {
                payload = ["id":"newzone", "name":"new.example", "type":"full", "status":"pending", "account":["id":"one"]]
            }
        case ("GET", "zones/newzone"):
            payload = ["id":"newzone", "name":"new.example", "type":"full", "status":"pending",
                       "name_servers":["one.ns.cloudflare.com","two.ns.cloudflare.com"], "account":["id":"one"]]
        case ("GET", "zones/zone/dns_records"):
            payload = [record]
        case ("GET", "accounts/one/workers/domains"):
            payload = [binding]
        case ("POST", "zones/zone/dns_records"), ("PATCH", "zones/zone/dns_records/rec"):
            if let body = requestBody(), NSDictionary(dictionary: body).isEqual(to: record.filter { $0.key != "id" }) {
                payload = record
            }
        case ("PUT", "accounts/one/workers/domains"):
            if let body = requestBody(), NSDictionary(dictionary: body).isEqual(to: binding.filter { $0.key != "id" }) {
                payload = binding
            }
        default: break
        }
        let response = HTTPURLResponse(url: url, statusCode: payload == nil ? 422 : 200, httpVersion: nil, headerFields: nil)!
        let envelope: [String: Any] = ["success": payload != nil, "result": payload ?? NSNull(), "result_info": ["total_pages": pages]]
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: envelope))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func requestBody() -> [String: Any]? {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    override func stopLoading() {}
}

struct DomainTests {
    @Test func testScopedZonesAndDNSWrites() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DomainFixture.self]
        let client = CFClient(accountID: "one", token: "fixture", session: .init(configuration: config))
        let zones = try await client.dnsZones()
        #expect(zones.map(\.id) == ["zone"])
        let zone = try #require(zones.first)
        let records = try await client.dnsRecords(in: zone)
        let record = try #require(records.first)
        let change = try DNSRecordChange(kind: .txt, name: "auth.example.net.", zoneName: zone.name,
                                         content: "  abc  ", ttl: 300, proxied: true, priority: 10)
        let created = try await client.saveDNS(change, in: zone, recordID: nil)
        let updated = try await client.saveDNS(change, in: zone, recordID: record.id)
        #expect([created.content, updated.content] == ["  abc  ", "  abc  "])
        let bindings = try await client.workerDomains()
        let existing = try #require(bindings.first)
        let target = try WorkerDomainChange(hostname: existing.hostname, service: existing.service, zone: zone, existing: existing)
        let saved = try await client.saveWorkerDomain(target)
        #expect(saved.previews_enabled == true)
    }

    @Test func testCreateZoneAndReadAssignedNameServers() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DomainFixture.self]
        let client = CFClient(accountID: "one", token: "fixture", session: .init(configuration: config))
        let created = try await client.createDNSZone(name: "new.example")
        let verified = try await client.readDNSZone(created)
        #expect(verified.status == "pending")
        #expect(verified.name_servers == ["one.ns.cloudflare.com", "two.ns.cloudflare.com"])
    }

    @Test func testInvalidZoneAndRecordParameters() throws {
        func change(_ name: String, kind: EditableDNSKind = .a, ttl: Int = 300, proxied: Bool = false) throws -> DNSRecordChange {
            try DNSRecordChange(kind: kind, name: name, zoneName: "example.net", content: "value",
                                ttl: ttl, proxied: proxied, priority: nil)
        }
        #expect(throws: DomainInputError.self) { try change("otherexample.net") }
        #expect(throws: DomainInputError.self) { try change("https://a.example.net") }
        #expect(throws: DomainInputError.self) { try change("@", kind: .mx) }
        #expect(throws: DomainInputError.self) { try change("@", ttl: 0) }
        #expect(try change("@", proxied: true).name == "example.net")
        #expect(try change("@", proxied: true).ttl == 1)
    }
}
