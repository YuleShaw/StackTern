import Foundation

enum ActivityKind: String, Codable { case pull, build }

struct ActivityEvent: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    let kind: ActivityKind
    let accountID: String
    let resourceID: String
    let resourceName: String
    let reference: String
    var observed: Date
    var pending: Bool = false
}

struct ActivityBuildSample {
    let resourceID, name: String
    let buildID: String?
    let created: Date?
    let succeeded: Bool
}

struct ActivityLedger: Codable {
    private struct Build: Codable {
        var id: String?
        var date: Date?
        var succeeded: Bool
    }
    private var builds: [String: [String: Build]] = [:]
    private struct Repository: Codable {
        let name: String
        let numbers: Set<Int>
        let observed: Date
    }
    private var pulls: [String: [String: Repository]] = [:]
    private(set) var events: [ActivityEvent] = []

    var loadedRepoCount: Int { pulls.values.reduce(0) { $0 + $1.count } }

    var currentPulls: [ActivityEvent] {
        var result: [ActivityEvent] = []
        for (account, repos) in pulls {
            for (repoID, repo) in repos {
                for number in repo.numbers {
                    let reference = String(number)
                    let existing = events.first { $0.kind == .pull && $0.accountID == account && $0.resourceID == repoID && $0.reference == reference }
                    result.append(existing ?? ActivityEvent(id: "pending:\(account):\(repoID):\(number)", kind: .pull,
                        accountID: account, resourceID: repoID, resourceName: repo.name, reference: reference,
                        observed: repo.observed, pending: true))
                }
            }
        }
        return result.sorted { ($0.resourceName, $0.accountID, Int($0.reference) ?? 0) < ($1.resourceName, $1.accountID, Int($1.reference) ?? 0) }
    }

    mutating func resetBaselines() {
        builds.removeAll()
        pulls.removeAll()
    }

    mutating func observeBuilds(_ rows: [ActivityBuildSample], account: String, now: Date = Date()) -> [ActivityEvent] {
        var created: [ActivityEvent] = []
        for row in rows {
            let old = builds[account]?[row.resourceID]
            if let prior = old?.date, let date = row.created, date < prior { continue }
            // A temporarily empty "latest" response must not erase a known build.
            if row.buildID == nil && old?.id != nil { continue }
            let becameSuccessful = row.succeeded && (old?.id != row.buildID || old?.succeeded == false)
            if old != nil, let buildID = row.buildID, becameSuccessful,
               !events.contains(where: { $0.kind == .build && $0.accountID == account && $0.resourceID == row.resourceID && $0.reference == buildID }) {
                created.append(ActivityEvent(kind: .build, accountID: account, resourceID: row.resourceID,
                    resourceName: row.name, reference: buildID, observed: now))
            }
            let previouslySucceeded = old?.id == row.buildID && old?.succeeded == true
            builds[account, default: [:]][row.resourceID] = Build(id: row.buildID, date: row.created,
                                                                   succeeded: row.succeeded || previouslySucceeded)
        }
        append(created)
        return created
    }

    mutating func observePulls(_ open: Set<Int>, account: String, repoID: String, name: String, now: Date = Date()) -> [ActivityEvent] {
        let previous = pulls[account]?[repoID]?.numbers
        pulls[account, default: [:]][repoID] = Repository(name: name, numbers: open, observed: now)
        for i in events.indices where events[i].kind == .pull && events[i].accountID == account && events[i].resourceID == repoID {
            events[i].pending = Int(events[i].reference).map(open.contains) ?? false
        }
        guard let previous else { return [] }
        var created: [ActivityEvent] = []
        for number in open.subtracting(previous).sorted(by: >) {
            let ref = String(number)
            if let index = events.firstIndex(where: { $0.kind == .pull && $0.accountID == account && $0.resourceID == repoID && $0.reference == ref }) {
                var reopened = events.remove(at: index)
                reopened.observed = now
                created.append(reopened)
            } else {
                created.append(ActivityEvent(kind: .pull, accountID: account, resourceID: repoID, resourceName: name,
                                             reference: ref, observed: now, pending: true))
            }
        }
        append(created)
        return created
    }

    mutating func reconcile(cloudAccounts: Set<String>, serviceIDs: Set<String>, watchedRepos: [String: Set<String>]) {
        builds = builds.filter { cloudAccounts.contains($0.key) }
        pulls = pulls.filter { watchedRepos[$0.key] != nil }
        for key in Array(pulls.keys) { pulls[key] = pulls[key]?.filter { watchedRepos[key]?.contains($0.key) == true } }
        events.removeAll { $0.kind == .build ? !cloudAccounts.contains($0.accountID) : !serviceIDs.contains($0.accountID) }
    }

    private mutating func append(_ new: [ActivityEvent]) {
        guard !new.isEmpty else { return }
        events.insert(contentsOf: new, at: 0)
        events = Array(events.prefix(200))
    }
}
