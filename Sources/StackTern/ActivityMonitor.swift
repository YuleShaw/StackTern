import CloudCore
import Combine
import Foundation
import UserNotifications

struct ActivityDelivery {
    var status: () async -> UNAuthorizationStatus
    var authorize: () async throws -> Bool
    var send: (ActivityEvent) async throws -> Void

    static let system = ActivityDelivery(
        status: { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus },
        authorize: { try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) },
        send: { event in try await UNUserNotificationCenter.current().add(request(for: event)) }
    )

    static func request(for event: ActivityEvent) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = event.kind == .pull ? L10n.text("有新的待处理 PR") : L10n.text("Cloudflare 构建成功")
        content.body = L10n.text("打开 StackTern 查看进度。")
        content.sound = .default
        content.userInfo = ["stackternEventID": event.id]
        return UNNotificationRequest(identifier: event.id, content: content, trigger: nil)
    }
}

enum ActivityReadIssue {
    case inventory(String, String), missingRepository(String, String), request(String, String, String, String)

    func isRelevant(to watched: [String: Set<String>]) -> Bool {
        switch self {
        case let .inventory(account, _): return watched[account] != nil
        case let .missingRepository(account, id), let .request(account, id, _, _):
            return watched[account]?.contains(id) == true
        }
    }

    var description: String {
        switch self {
        case let .inventory(_, name): return L10n.text("无法读取仓库清单 · \(name)")
        case .missingRepository: return L10n.text("已关联的 GitHub 仓库不可见。")
        case let .request(_, _, name, message): return name + " · " + L10n.message(message)
        }
    }
}

@MainActor
final class ActivityMonitor: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published private(set) var ledger: ActivityLedger
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @Published private(set) var lastPoll: Date?
    @Published private(set) var errors: [ActivityReadIssue] = []
    @Published private(set) var deliveryFailed = false
    @Published var selectedID: String?
    @Published private(set) var checking = false
    @Published private(set) var watchedCount = 0
    private let loadPending: (ServiceResource, String) async throws -> Set<Int>
    private let defaults: UserDefaults
    private let delivery: ActivityDelivery
    private let archiveKey = "stacktern.progress.ledger.v1"
    private let enabledKey = "stacktern.progress.enabled"
    private weak var desk: Desk?
    private var observer: AnyCancellable?
    private var workerObserver: AnyCancellable?
    private var profilesObserver: AnyCancellable?
    private var pagesObserver: AnyCancellable?
    private var loop: Task<Void, Never>?
    private var generation = UUID()
    private var refreshAccounts = Set<String>()

    init(defaults: UserDefaults = .standard, delivery: ActivityDelivery = .system,
         loadPending: @escaping (ServiceResource, String) async throws -> Set<Int> = { repo, key in
             try await GitHubPulls(repository: repo, apiKey: key).pendingPullNumbers()
         }) {
        self.loadPending = loadPending
        self.defaults = defaults
        self.delivery = delivery
        enabled = defaults.bool(forKey: enabledKey)
        ledger = defaults.data(forKey: archiveKey).flatMap { try? JSONDecoder().decode(ActivityLedger.self, from: $0) } ?? ActivityLedger()
    }

    func start(desk: Desk) {
        self.desk = desk
        profilesObserver = desk.$profiles.combineLatest(desk.services.$profiles).sink { [weak self] _, _ in
            Task { @MainActor in self?.reconcile() }
        }
        pagesObserver = desk.dashboard.$pages.combineLatest(desk.dashboard.$homePins).sink { [weak self] _, _ in
            Task { @MainActor in self?.reconcile() }
        }
        if enabled { watch() }
    }

    func selectNotification(_ id: String) {
        selectedID = ledger.events.first { $0.id == id }?.id
    }

    func setEnabled(_ value: Bool) async {
        guard enabled != value else { return }
        generation = UUID()
        enabled = value
        defaults.set(value, forKey: enabledKey)
        observer = nil
        workerObserver = nil
        loop?.cancel()
        checking = false
        errors = []
        deliveryFailed = false
        ledger.resetBaselines()
        persist()
        guard value else { return }
        watch()
        do { _ = try await delivery.authorize() } catch { deliveryFailed = true }
        await updateAuthorization()
    }

    func updateAuthorization() async {
        guard enabled else { return }
        authorization = await delivery.status()
    }

    static func watchedRepos(pages: DashboardStore, services: ExternalServices) -> [String: Set<String>] {
        let accounts = Set(services.profiles.filter { $0.kind == .github }.map(\.id))
        var result: [String: Set<String>] = [:]
        for pin in (pages.homePins ?? []) + pages.pages.flatMap(\.pins) {
            if case let .service(account) = pin.source, accounts.contains(account), let id = pin.resourceID {
                result[account, default: []].insert(id)
            }
        }
        return result
    }

    private func reconcile() {
        guard let desk else { return }
        let watched = Self.watchedRepos(pages: desk.dashboard, services: desk.services)
        watchedCount = watched.values.reduce(0) { $0 + $1.count }
        errors.removeAll { !$0.isRelevant(to: watched) }
        ledger.reconcile(cloudAccounts: Set(desk.profiles.map(\.id)), serviceIDs: Set(desk.services.profiles.map(\.id)), watchedRepos: watched)
        if let id = selectedID, !ledger.events.contains(where: { $0.id == id }) && !ledger.currentPulls.contains(where: { $0.id == id }) {
            selectedID = nil
        }
        persist()
    }

    private func watch() {
        guard let desk else { return }
        observer = desk.$current.sink { [weak self, weak desk] account in
            guard let self, let desk else { return }
            workerObserver = nil
            guard let account else { return }
            let model = desk.workerModel(for: account.id)
            // Wait for a successful post-subscription refresh. A cached picker snapshot may be stale.
            workerObserver = model.$lastUpdated.dropFirst().sink { [weak self, weak model, weak desk] date in
                guard let self, let model, let date, enabled, desk?.current?.id == account.id, model.error == nil else { return }
                let samples = model.workers.compactMap { worker -> ActivityBuildSample? in
                    guard let tag = worker.tag, model.buildIssue(for: worker) == nil else { return nil }
                    let build = model.build(for: worker)
                    if build != nil && build?.id == nil { return nil }
                    return ActivityBuildSample(resourceID: tag, name: worker.name, buildID: build?.id,
                        created: build?.createdOn.flatMap(Self.buildDate), succeeded: build?.state == .succeeded)
                }
                recordBuilds(samples, account: account.id, date: date)
            }
        }
        loop = Task { [weak self] in
            await self?.updateAuthorization()
            while !Task.isCancelled {
                await self?.poll()
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
            }
        }
    }

    private static func buildDate(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value)) ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    func poll() async {
        guard let desk else { return }
        reconcile()
        await pollGitHub(pages: desk.dashboard, services: desk.services)
    }

    func pollGitHub(pages: DashboardStore, services: ExternalServices) async {
        guard enabled, !checking else { return }
        let run = generation
        checking = true
        defer { if run == generation { checking = false } }
        var issues: [ActivityReadIssue] = []
        let repos = Self.watchedRepos(pages: pages, services: services)
        for (account, ids) in repos {
            guard enabled, run == generation, !Task.isCancelled else { return }
            if services.snapshots[account]?.updated == nil || services.snapshots[account]?.error != nil || refreshAccounts.remove(account) != nil {
                await services.refresh(account)
            }
            guard let snapshot = services.snapshots[account], snapshot.updated != nil, snapshot.error == nil else {
                let name = services.profiles.first { $0.id == account }?.name ?? "GitHub"
                issues.append(.inventory(account, name))
                continue
            }
            let revision = services.githubAccessRevision(for: account)
            for id in ids {
                guard enabled, run == generation, !Task.isCancelled else { return }
                guard let repo = snapshot.resources.first(where: { $0.id == id }) else {
                    refreshAccounts.insert(account)
                    issues.append(.missingRepository(account, id))
                    continue
                }
                do {
                    let open = try await services.withGitHubRepository(for: account, repository: repo, revision: revision) { key in
                        try await loadPending(repo, key)
                    }
                    guard enabled, run == generation, !Task.isCancelled else { return }
                    guard Self.watchedRepos(pages: pages, services: services)[account]?.contains(id) == true else { continue }
                    recordPulls(open, account: account, repository: repo)
                } catch {
                    refreshAccounts.insert(account)
                    issues.append(.request(account, id, repo.name, error.localizedDescription))
                }
            }
        }
        if run == generation {
            let watched = Self.watchedRepos(pages: pages, services: services)
            errors = issues.filter { $0.isRelevant(to: watched) }
            lastPoll = Date()
        }
    }

    @discardableResult
    func recordBuilds(_ samples: [ActivityBuildSample], account: String, date: Date) -> Task<Void, Never>? {
        guard enabled else { return nil }
        let events = ledger.observeBuilds(samples, account: account, now: date)
        persist()
        return deliver(events)
    }

    @discardableResult
    func recordPulls(_ open: Set<Int>, account: String, repository: ServiceResource) -> Task<Void, Never>? {
        guard enabled else { return nil }
        let events = ledger.observePulls(open, account: account, repoID: repository.id, name: repository.name)
        persist()
        return deliver(events)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(ledger) { defaults.set(data, forKey: archiveKey) }
    }

    private func deliver(_ events: [ActivityEvent]) -> Task<Void, Never>? {
        guard enabled, !events.isEmpty else { return nil }
        let run = generation
        return Task {
            await updateAuthorization()
            guard authorization == .authorized || authorization == .provisional else { return }
            for event in events {
                guard enabled, run == generation else { return }
                guard ledger.events.contains(where: { $0.id == event.id }) else { continue }
                if let desk {
                    if event.kind == .build, !desk.profiles.contains(where: { $0.id == event.accountID }) { continue }
                    if event.kind == .pull, Self.watchedRepos(pages: desk.dashboard, services: desk.services)[event.accountID]?.contains(event.resourceID) != true { continue }
                }
                do { try await delivery.send(event) } catch { deliveryFailed = true }
            }
        }
    }
}
