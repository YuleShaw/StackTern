import AppKit
import CloudCore
import Foundation
import Network

private struct BrowserLoginError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class BrowserBinding {
    private var active: UUID?
    private var operation: Task<CloudGrant, Error>?
    private var callback: LoopbackCallback?

    func login(management: Bool, provider: LoginProvider = .cloudflare) async throws -> CloudGrant {
        guard active == nil else { throw BrowserLoginError("已有一次浏览器授权正在进行。") }
        try Task.checkCancellation()
        let id = UUID()
        let receiver = try LoopbackCallback()
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        let task = Task {
            let redirect = try await receiver.start()
            let auth = CloudLogin(provider: provider)
            let pending = try await auth.begin(redirect: redirect, management: management)
            try Task.checkCancellation()
            guard let state = URLComponents(url: pending.url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "state" })?.value, !state.isEmpty else {
                throw BrowserLoginError("授权地址缺少登录状态。")
            }
            guard NSWorkspace.shared.open(pending.url) else {
                throw BrowserLoginError("无法打开系统默认浏览器。")
            }
            let response = try await receiver.wait(state: state)
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            return try await auth.finish(pending, callback: response)
        }
        active = id
        callback = receiver
        operation = task
        var timedOut = false
        let deadline = Task {
            try await Task.sleep(for: .seconds(300))
            timedOut = true
            cancel()
        }
        defer {
            deadline.cancel()
            receiver.close()
            active = nil
            operation = nil
            callback = nil
        }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { @MainActor in if self.active == id { self.cancel() } }
            }
        } catch {
            if timedOut { throw BrowserLoginError("浏览器授权已超时，请重新连接。") }
            if task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    func cancel() {
        operation?.cancel()
        callback?.close()
    }
}

// The authorization server accepts HTTP only on loopback. Binding the listener before
// registration lets the OS choose an unused port and keeps this flow off all LAN interfaces.
@MainActor
final class LoopbackCallback {
    private let listener: NWListener
    private var incoming: [ObjectIdentifier: NWConnection] = [:]
    private var ready: CheckedContinuation<URL, Error>?
    private var result: CheckedContinuation<URL, Error>?
    private var redirect: URL?
    private var state: String?
    private var failure: Error?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        try Task.checkCancellation()
        if let failure { throw failure }
        return try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            listener.stateUpdateHandler = { [weak self] update in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch update {
                    case .ready:
                        guard let port = self.listener.port,
                              let url = URL(string: "http://127.0.0.1:\(port.rawValue)/callback") else {
                            self.close(BrowserLoginError("无法建立本机授权回调地址。"))
                            return
                        }
                        self.redirect = url
                        self.ready?.resume(returning: url)
                        self.ready = nil
                    case .failed(let error): self.close(error)
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated {
                    guard let self, self.failure == nil else { connection.cancel(); return }
                    self.incoming[ObjectIdentifier(connection)] = connection
                    connection.start(queue: .main)
                    self.read(connection, head: Data())
                }
            }
            listener.start(queue: .main)
        }
    }

    func wait(state: String) async throws -> URL {
        try Task.checkCancellation()
        if let failure { throw failure }
        self.state = state
        return try await withCheckedThrowingContinuation { result = $0 }
    }

    func close(_ error: Error = CancellationError()) {
        guard failure == nil else { return }
        failure = error
        listener.cancel()
        for connection in incoming.values { connection.cancel() }
        incoming.removeAll()
        ready?.resume(throwing: error)
        result?.resume(throwing: error)
        ready = nil
        result = nil
    }

    private func read(_ connection: NWConnection, head: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, ended, error in
            MainActor.assumeIsolated {
                guard let self else { connection.cancel(); return }
                var buffer = head
                if let data { buffer.append(data) }
                guard error == nil, buffer.count <= 16384 else { self.drop(connection); return }
                if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    self.reply(connection, headers: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
                } else if ended {
                    self.drop(connection)
                } else {
                    self.read(connection, head: buffer)
                }
            }
        }
    }

    private func reply(_ connection: NWConnection, headers: String) {
        let request = headers.components(separatedBy: "\r\n")
        let method = request.first?.split(separator: " ") ?? []
        let target = method.count == 3 && method[0] == "GET" ? String(method[1]) : ""
        let host = request.dropFirst().first { $0.lowercased().hasPrefix("host:") }?
            .dropFirst(5).trimmingCharacters(in: .whitespaces)
        var accepted: URL?
        if let state, let redirect, let port = redirect.port, host == "127.0.0.1:\(port)",
           target.hasPrefix("/callback?"), let parts = URLComponents(string: target), parts.path == "/callback",
           parts.fragment == nil, let query = parts.queryItems,
           query.filter({ $0.name == "state" }).map(\.value) == [state],
           query.contains(where: { ($0.name == "code" || $0.name == "error") && $0.value?.isEmpty == false }),
           let url = URL(string: target, relativeTo: redirect)?.absoluteURL {
            accepted = url
            self.state = nil
        }
        let status = accepted == nil ? "400 Bad Request" : "200 OK"
        let body = accepted == nil ? L10n.text("此地址未匹配正在进行的授权。") : L10n.text("授权结果已送达。请返回 StackTern 查看连接状态，可关闭此页面。")
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { connection.cancel(); return }
                self.drop(connection)
                if let accepted {
                    self.result?.resume(returning: accepted)
                    self.result = nil
                }
            }
        })
    }

    private func drop(_ connection: NWConnection) {
        incoming.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
    }
}
