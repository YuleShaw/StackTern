import CloudCore
import SwiftUI

enum RouterResourceSection: CaseIterable {
    case device, interface, plugin, group

    static func category(of id: String) -> Self {
        if id.hasPrefix("interface:") { return .interface }
        if id.hasPrefix("plugin:") { return .plugin }
        if id.hasPrefix("selector:") { return .group }
        return .device
    }

    var title: String {
        switch self {
        case .device: return L10n.text("设备")
        case .interface: return L10n.text("网络接口")
        case .plugin: return L10n.text("插件")
        case .group: return L10n.text("策略组")
        }
    }

    /// The tray has room for one representative per category. Prefer a group with a manual selector.
    static func overviewIDs(_ rows: [ServiceResource], router: RouterSnapshot?) -> [String] {
        [Self.device, .group, .plugin, .interface].compactMap { category in
            if category == .group, let id = router?.groups.first(where: { $0.isSelectable })?.resourceID,
               rows.contains(where: { $0.id == id }) { return id }
            return rows.first { Self.category(of: $0.id) == category }?.id
        }
    }
}

struct RouterResourceRow: View {
    @ObservedObject var services: ExternalServices
    let profile: ServiceProfile
    let row: ServiceResource
    @State private var actionError: String?

    var body: some View {
        let snapshot = services.snapshots[profile.id]
        let router = services.routerSnapshot(for: profile.id)
        let group = router?.groups.first { $0.resourceID == row.id }
        let changing = services.activeRouterGroup(for: profile.id)
        let revision = services.routerAccessRevision(for: profile.id)
        let readable = snapshot?.error == nil && (router?.controllerStatus == .online || router?.controllerStatus == .partial)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(row.name).font(.callout).lineLimit(1).truncationMode(.middle).help(row.name)
                Spacer(minLength: 2)
                if let group, group.isSelectable {
                    if changing == group.name {
                        ProgressView().controlSize(.mini)
                        Text(L10n.text("切换中…")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Menu {
                            ForEach(group.nodes, id: \.self) { node in
                                Button {
                                    actionError = nil
                                    Task {
                                        do { try await services.selectRouterNode(for: profile.id, group: group.name, node: node, revision: revision) }
                                        catch { actionError = error.localizedDescription }
                                    }
                                } label: {
                                    if node == group.selected { Label(node, systemImage: "checkmark") }
                                    else { Text(node) }
                                }
                                .disabled(node == group.selected)
                            }
                        } label: { Text(L10n.text("切换节点")) }
                        .menuStyle(.borderlessButton).fixedSize().font(.caption)
                        .accessibilityLabel(L10n.text("\(group.name) · 切换节点"))
                        .disabled(!readable || changing != nil || snapshot?.loading == true || group.nodes.isEmpty)
                    }
                }
            }
            if let group {
                let selection = group.selected.map {
                    readable ? L10n.text("当前节点：\($0)") : L10n.text("上次读取的节点：\($0)")
                } ?? L10n.text("未报告当前节点")
                let detail = group.type + " · " + selection
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(detail)
            } else if !row.detail.isEmpty {
                Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(row.detail)
            }
            if let actionError, actionError != snapshot?.error {
                Text(L10n.message(actionError)).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: snapshot?.updated) { _, _ in actionError = nil }
        .onChange(of: revision) { _, _ in actionError = nil }
    }
}
