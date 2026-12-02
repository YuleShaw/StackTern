import Foundation

enum DashboardRefresh: String {
    case pending = "待读取"
    case loading = "刷新中"
    case first = "首次读取"
    case changed = "有更新"
    case unchanged = "无变化"
    case partial = "部分可读"
    case failed = "刷新失败"

    init(sameAsPrevious: Bool?) {
        if let sameAsPrevious {
            self = sameAsPrevious ? .unchanged : .changed
        } else {
            self = .first
        }
    }

    func displayed(loading: Bool, error: String?) -> Self {
        if loading { return .loading }
        return error == nil ? self : .failed
    }
}

/// A service may return the same resources in a different order.
func sameResources<Row: Identifiable & Equatable>(_ previous: [Row], _ next: [Row]) -> Bool where Row.ID: Comparable {
    guard previous.count == next.count else { return false }
    return previous == next || previous.sorted { $0.id < $1.id } == next.sorted { $0.id < $1.id }
}
