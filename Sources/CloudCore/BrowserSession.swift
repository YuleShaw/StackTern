import Foundation

// A login can grant access to several accounts. They share one rotating refresh token.
public actor BrowserSession {
    private var grant: CloudGrant
    private var unsaved = false
    private var refreshing: Task<String, Error>?
    private let login: CloudLogin
    private let save: @Sendable (CloudGrant) throws -> Void

    public init(grant: CloudGrant, login: CloudLogin = CloudLogin(), save: @escaping @Sendable (CloudGrant) throws -> Void) {
        self.grant = grant
        self.login = login
        self.save = save
    }

    public func token() async throws -> String {
        if let refreshing { return try await refreshing.value }
        if unsaved {
            try save(grant)
            unsaved = false
        }
        if grant.expiresAt.timeIntervalSinceNow > 60 { return grant.accessToken }
        let task = Task {
            defer { refreshing = nil }
            grant = try await login.refresh(grant)
            unsaved = true
            try save(grant)
            unsaved = false
            return grant.accessToken
        }
        refreshing = task
        return try await task.value
    }
}
