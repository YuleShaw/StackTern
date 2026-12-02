import Foundation
import SwiftUI

enum DashboardSource: Hashable, Codable {
    case cloudflare(String)
    case service(String)
}

struct DashboardPin: Hashable, Codable {
    let source: DashboardSource
    /// A nil resource ID pins the account overview.
    let resourceID: String?
}

struct DashboardPage: Identifiable, Equatable, Codable {
    var id = UUID()
    var name = ""
    var pins: [DashboardPin] = []

    var sources: [DashboardSource] {
        pins.reduce(into: []) { sources, pin in
            if !sources.contains(pin.source) { sources.append(pin.source) }
        }
    }
}

@MainActor
final class DashboardStore: ObservableObject {
    @Published private(set) var pages: [DashboardPage]
    @Published private(set) var selectedPageID: UUID?
    private let defaults: UserDefaults
    private let key = "edgeDesk.dashboardPages.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pages = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([DashboardPage].self, from: $0) } ?? []
    }

    var selected: DashboardPage? { pages.first { $0.id == selectedPageID } }

    func select(_ id: UUID?) {
        selectedPageID = pages.first { $0.id == id }?.id
    }

    func save(_ draft: DashboardPage) throws {
        var page = draft
        page.name = page.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !page.name.isEmpty, page.name != "首页",
              !pages.contains(where: { $0.id != page.id && $0.name.localizedCaseInsensitiveCompare(page.name) == .orderedSame }) else {
            throw ValidationError()
        }
        var updated = pages
        if let index = updated.firstIndex(where: { $0.id == page.id }) { updated[index] = page }
        else { updated.append(page) }
        try persist(updated)
        select(page.id)
    }

    func remove(_ id: UUID) throws {
        try persist(pages.filter { $0.id != id })
        if selectedPageID == id { select(nil) }
    }

    private func persist(_ updated: [DashboardPage]) throws {
        defaults.set(try JSONEncoder().encode(updated), forKey: key)
        pages = updated
    }

    private struct ValidationError: LocalizedError {
        var errorDescription: String? { "请输入唯一的页面名称，「首页」已被使用。" }
    }
}
