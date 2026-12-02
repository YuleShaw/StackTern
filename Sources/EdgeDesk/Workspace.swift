import CloudCore
import SwiftUI

struct DeskMark: View {
    var body: some View {
        Image(systemName: "cloud.fill")
            .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(LinearGradient(colors: [Color(red: 0.08, green: 0.48, blue: 0.58),
                                                 Color(red: 0.06, green: 0.26, blue: 0.39)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

private struct AccountPicker: View {
    @ObservedObject var desk: Desk
    var body: some View {
        Menu {
            ForEach(desk.profiles) { account in
                Button {
                    if account != desk.current { desk.select(account) }
                } label: {
                    if account.id == desk.current?.id { Label(account.name, systemImage: "checkmark") }
                    else { Text(account.name) }
                }
            }
        } label: {
            Label(desk.current?.name ?? "选择账号", systemImage: "person.crop.circle")
                .lineLimit(1)
        }.accessibilityLabel("切换账号，当前为 \(desk.current?.name ?? "未连接")")
    }
}

struct Workspace: View {
    @ObservedObject var desk: Desk

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) { DeskMark(); Text("EdgeDesk").font(.title3.bold()) }
                    .padding(.bottom, 22)
                ForEach(SectionTab.allCases, id: \.self) { tab in
                    Button {
                        desk.section = tab
                    } label: {
                        Label(tab.rawValue, systemImage: tab.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .background(desk.section == tab ? Color.accentColor.opacity(0.15) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityAddTraits(desk.section == tab ? [.isSelected] : [])
                }
                Spacer()
                if desk.current != nil {
                    Divider().padding(.vertical, 6)
                    AccountPicker(desk: desk).menuStyle(.borderlessButton)
                }
            }.padding(16).frame(width: 176).frame(maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
            Divider()
            Group {
                if desk.section == .accounts {
                    AccountView(desk: desk)
                } else if let client = desk.client {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(desk.section.rawValue).font(.title.weight(.semibold))
                            Spacer()
                            Text(desk.current?.name ?? "").foregroundStyle(.secondary)
                        }.padding(.horizontal, 18).padding(.vertical, 14)
                        Divider()
                        if desk.section == .workers {
                            WorkersView(model: desk.workers, client: client)
                        } else {
                            DomainWorkspace(model: desk.workers, client: client)
                        }
                    }.id(ObjectIdentifier(desk.workers))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                        Text("连接账号后即可查看\(desk.section.rawValue)").font(.headline)
                        Button("连接 Cloudflare 账号") { desk.section = .accounts }.buttonStyle(.borderedProminent)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.tint(.accentColor).frame(minWidth: 760, minHeight: 510)
    }
}

private struct DomainWorkspace: View {
    @ObservedObject var model: WorkersModel
    let client: CFClient
    var body: some View { DomainsView(client: client, workerNames: model.workers.map(\.name)) }
}

struct TrayView: View {
    @ObservedObject var desk: Desk
    let open: (SectionTab) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                DeskMark()
                Text("EdgeDesk").font(.title3.bold())
                Spacer()
                if desk.current != nil {
                    AccountPicker(desk: desk).fixedSize()
                }
            }
            Divider()
            if let client = desk.client {
                TrayWorkers(model: desk.workers, client: client) { worker in
                    desk.workers.selectedWorkerID = worker.id
                    open(.workers)
                }
            } else {
                Text(desk.credentialProblem ?? "连接 Cloudflare 账号，即可在这里查看 Worker 构建。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("连接账号") { open(.accounts) }.buttonStyle(.borderedProminent)
            }
            Divider()
            HStack {
                Button("管理窗口") { open(.workers) }
                Button("域名") { open(.domains) }.disabled(desk.client == nil)
                Spacer()
                Button { open(.accounts) } label: { Image(systemName: "person.2") }
                    .help("账号管理").accessibilityLabel("账号管理")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help("退出 EdgeDesk").accessibilityLabel("退出 EdgeDesk")
            }.buttonStyle(.borderless)
        }.padding(16).frame(width: 380)
    }
}

private struct TrayWorkers: View {
    @ObservedObject var model: WorkersModel
    let client: CFClient
    let show: (WorkerScript) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近构建").font(.headline)
                Spacer()
                if model.loading { ProgressView().controlSize(.mini) }
                Button {
                    Task { await model.reload(client: client) }
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(model.loading)
                    .accessibilityLabel("刷新")
            }
            if let error = model.error {
                Text("刷新失败 · \(error)").font(.caption).foregroundStyle(.red)
            }
            if let date = model.lastUpdated {
                Text("\(model.workers.count) 个 Worker　·　\(model.failureCount) 失败　·　\(model.activeCount) 进行中")
                    .font(.subheadline.weight(.medium)).monospacedDigit()
                if !model.workers.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.workers) { worker in
                                Button {
                                    show(worker)
                                } label: {
                                    HStack {
                                        Text(worker.name).lineLimit(1)
                                        Spacer()
                                        BuildBadge(build: model.build(for: worker), issue: model.buildIssue(for: worker))
                                            .font(.caption)
                                    }.padding(.vertical, 6).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(height: min(CGFloat(model.workers.count) * 29, 250))
                }
                Text("上次更新 \(date.formatted(date: .omitted, time: .standard)) · 每分钟刷新")
                    .font(.caption).foregroundStyle(.secondary)
            } else if model.error == nil {
                Text("正在读取 Workers…").foregroundStyle(.secondary)
            }
        }
    }
}
