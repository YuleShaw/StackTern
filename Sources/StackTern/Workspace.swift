import CloudCore
import SwiftUI

struct DeskMark: View {
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable().interpolation(.high).scaledToFit()
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
    }
}

struct AccountPicker: View {
    @ObservedObject var desk: Desk
    var body: some View {
        Menu {
            ForEach(desk.profiles) { account in
                Button {
                    if account.id != desk.current?.id { desk.select(account) }
                } label: {
                    if account.id == desk.current?.id {
                        Label(account.name, systemImage: "checkmark")
                    } else {
                        Text(account.name)
                    }
                }
            }
        } label: {
            Label {
                Text(desk.current?.name ?? L10n.text("选择账号"))
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .leading)
            } icon: {
                Image(systemName: "person.crop.circle")
            }
        }
        .help(desk.current?.name ?? L10n.text("切换账号"))
        .accessibilityLabel(L10n.text("切换账号，当前为 \(desk.current?.name ?? L10n.text("未连接"))"))
    }
}

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    static let preferenceKey = "stacktern.appearance"

    var title: String {
        switch self {
        case .system: return L10n.text("跟随系统")
        case .light: return L10n.text("浅色")
        case .dark: return L10n.text("深色")
        }
    }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

struct Workspace: View {
    @ObservedObject var desk: Desk
    @State private var sidebarVisible = true
    @AppStorage(AppAppearance.preferenceKey) private var appearance = AppAppearance.system

    private var selection: Binding<SectionTab?> {
        Binding(get: { desk.section }, set: { if let tab = $0 { desk.section = tab } })
    }

    var body: some View {
        HSplitView {
            if sidebarVisible {
                sidebar.frame(minWidth: 180, idealWidth: 180, maxWidth: 200)
                    .ignoresSafeArea(.container, edges: .top)
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    if !sidebarVisible { sidebarButton }
                    Text(desk.section == .home ? L10n.text("工作台") : L10n.label(desk.section.rawValue)).font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if [.workers, .domains].contains(desk.section), desk.current != nil {
                        AccountPicker(desk: desk)
                            .frame(maxWidth: 200).controlSize(.regular)
                    }
                }
                .padding(.leading, sidebarVisible ? 20 : 86).padding(.trailing, 20).frame(height: 52)
                .background(.bar)
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $desk.pullRoute) { route in GitHubPullSheet(services: desk.services, route: route) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                DeskMark()
                VStack(alignment: .leading, spacing: 1) {
                    Text("StackTern").font(.headline)
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text(L10n.text("版本 \(version)")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 2)
                sidebarButton
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            List(selection: selection) {
                navigationItem(.home)
                navigationItem(.services)
                navigationItem(.activity)
                Section("Cloudflare") {
                    navigationItem(.workers)
                    navigationItem(.domains)
                }
            }
            .listStyle(.sidebar)
            .accessibilityLabel(L10n.text("管理窗口导航"))
            Divider()
            AppLanguagePicker().padding(.horizontal, 12).padding(.top, 5)
            HStack(spacing: 5) {
                Image(systemName: "circle.lefthalf.filled").accessibilityHidden(true)
                Picker(L10n.text("外观"), selection: $appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden().pickerStyle(.menu).controlSize(.small)
                .accessibilityLabel(L10n.text("外观")).help(L10n.text("外观"))
                .onChange(of: appearance) { _, mode in mode.apply() }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .padding(.top, 26)
        .background(.bar)
    }

    private var sidebarButton: some View {
        let label = sidebarVisible ? L10n.text("收起侧栏") : L10n.text("展开侧栏")
        return Button {
            sidebarVisible.toggle()
        } label: {
            Image(systemName: "sidebar.leading").frame(width: 26, height: 26)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .help(label)
    }

    private func navigationItem(_ tab: SectionTab) -> some View {
        Label(L10n.label(tab.rawValue), systemImage: tab.icon).tag(tab)
    }

    @ViewBuilder private var content: some View {
        switch desk.section {
        case .home:
            DashboardView(desk: desk, store: desk.dashboard, services: desk.services, compact: false,
                          manage: { desk.section = .home }, openWorkers: { desk.section = .workers },
                          openServices: { desk.section = .services }, openWorker: { account, worker in
                              desk.showWorker(worker, account: account)
                          })
        case .activity:
            ActivityView(desk: desk, monitor: desk.activity)
        case .services:
            ServiceAccountsView(desk: desk, services: desk.services)
        case .workers, .domains:
            if let client = desk.client {
                Group {
                    if desk.section == .workers {
                        WorkersView(model: desk.workers, client: client)
                    } else {
                        DomainWorkspace(model: desk.workers, client: client)
                    }
                }
                .id(ObjectIdentifier(desk.workers))
            } else {
                ContentUnavailableView {
                    Label(L10n.text("连接 Cloudflare 账号"), systemImage: "person.crop.circle.badge.plus")
                } description: {
                    Text(L10n.text("连接后即可查看\(L10n.label(desk.section.rawValue))。"))
                } actions: {
                    Button(L10n.text("连接账号")) { desk.section = .services }.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

private struct DomainWorkspace: View {
    @ObservedObject var model: WorkersModel
    let client: CFClient
    var body: some View { DomainsView(client: client, workerNames: model.workers.map(\.name)) }
}
