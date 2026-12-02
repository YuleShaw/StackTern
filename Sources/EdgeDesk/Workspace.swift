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
                Text(desk.current?.name ?? "选择账号")
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .leading)
            } icon: {
                Image(systemName: "person.crop.circle")
            }
        }
        .help(desk.current?.name ?? "切换账号")
        .accessibilityLabel("切换账号，当前为 \(desk.current?.name ?? "未连接")")
    }
}

struct Workspace: View {
    @ObservedObject var desk: Desk

    private var selection: Binding<SectionTab?> {
        Binding(get: { desk.section }, set: { if let tab = $0 { desk.section = tab } })
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    DeskMark()
                    VStack(alignment: .leading, spacing: 1) {
                        Text("EdgeDesk").font(.headline)
                        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                            Text("版本 \(version)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                List(selection: selection) {
                    navigationItem(.home)
                    navigationItem(.services)
                    Section("Cloudflare") {
                        navigationItem(.workers)
                        navigationItem(.domains)
                        navigationItem(.accounts)
                    }
                }
                .listStyle(.sidebar)
                .accessibilityLabel("管理窗口导航")
            }
            .navigationSplitViewColumnWidth(min: 148, ideal: 172, max: 200)
        } detail: {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(desk.section == .home ? "工作台" : desk.section.rawValue).font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if desk.section == .services {
                        Button("连接 Cloudflare") { desk.section = .accounts }
                    } else if [.workers, .domains, .accounts].contains(desk.section), desk.current != nil {
                        AccountPicker(desk: desk)
                            .frame(maxWidth: 200).controlSize(.regular)
                    }
                }
                .padding(.horizontal, 20).frame(height: 56)
                .background(.bar)
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func navigationItem(_ tab: SectionTab) -> some View {
        Label(tab.rawValue, systemImage: tab.icon).tag(tab)
    }

    @ViewBuilder private var content: some View {
        switch desk.section {
        case .home:
            DashboardView(desk: desk, store: desk.dashboard, services: desk.services, compact: false,
                          manage: { desk.section = .home }, openWorkers: { desk.section = .workers },
                          openServices: { desk.section = .services }, openWorker: { account, worker in
                              desk.showWorker(worker, account: account)
                          })
        case .services:
            ServiceAccountsView(services: desk.services)
        case .accounts:
            AccountView(desk: desk)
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
                    Label("连接 Cloudflare 账号", systemImage: "person.crop.circle.badge.plus")
                } description: {
                    Text("连接后即可查看\(desk.section.rawValue)。")
                } actions: {
                    Button("连接账号") { desk.section = .accounts }.buttonStyle(.borderedProminent)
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
