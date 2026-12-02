import AppKit
import CloudCore
import SwiftUI

struct ConnectAccount: View {
    @ObservedObject var desk: Desk
    var existing: Account? = nil
    var inSheet = false
    var finish: () -> Void
    @State private var manual = false
    @State private var management = false
    @State private var browser: BrowserBinding?
    @State private var job: Task<Void, Never>?
    @State private var progress = ""
    @State private var problem: String?
    @State private var grant: CloudGrant?
    @State private var accounts: [CloudAccount] = []
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if manual {
                Button(L10n.text("‹ 返回浏览器授权")) { manual = false }.buttonStyle(.link)
                AccountForm(desk: desk, account: nil, sheet: inSheet, finish: finish)
            } else if let grant {
                Text(L10n.text("选择要绑定的账号")).font(.title3.bold())
                Text(L10n.text("列表来自这次 Cloudflare 授权。")).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(accounts) { account in
                            Toggle(isOn: Binding(get: { selected.contains(account.id) }, set: { on in
                                if on { selected.insert(account.id) } else { selected.remove(account.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(account.name).font(.headline)
                                    Text(account.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    if desk.profiles.contains(where: { $0.id == account.id }) {
                                        Text(L10n.text("已连接，选中后更新授权")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.toggleStyle(.checkbox)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(CGFloat(accounts.count) * 70, 245))
                if let problem { errorText(L10n.message(problem)) }
                HStack {
                    Button(L10n.text("返回")) { reset() }
                    Spacer()
                    Button(L10n.text("绑定所选账号（\(selected.count)）")) {
                        do {
                            try desk.bind(accounts.filter { selected.contains($0.id) }, grant: grant, management: management)
                            finish()
                        } catch { problem = error.localizedDescription }
                    }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
                }
            } else {
                if let existing { Text(L10n.text("更新 \(existing.name) 的授权")).font(.title3.bold()) }
                else if inSheet { Text(L10n.text("连接 Cloudflare 账号")).font(.title3.bold()) }
                Text(L10n.text("在浏览器登录并选择授权范围。完成后回到这里，选择要在菜单栏显示的账号。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker(L10n.text("权限"), selection: $management) {
                    Text(L10n.text("只查看")).tag(false)
                    Text(L10n.text("管理域名")).tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 320).disabled(job != nil)
                Text(management ? L10n.text("查看资源，并可编辑 DNS、创建区域或更换 Worker 自定义域名。") : L10n.text("查看 Worker 构建、部署、R2 存储桶、DNS 记录和自定义域名。"))
                    .font(.callout).foregroundStyle(.secondary)
                if job == nil {
                    Button(action: connect) {
                        Label(L10n.text("在浏览器中连接 Cloudflare"), systemImage: "arrow.up.forward.app")
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L10n.message(progress)).font(.callout)
                        Button(L10n.text("取消")) { cancel() }
                    }
                }
                if let problem { errorText(L10n.message(problem)) }
                if existing == nil && job == nil {
                    Divider()
                    Button(L10n.text("使用个人 API Token 手动连接")) { manual = true; problem = nil }.buttonStyle(.link)
                }
                if inSheet && job == nil {
                    HStack { Spacer(); Button(L10n.text("关闭"), action: finish).keyboardShortcut(.cancelAction) }
                }
            }
        }
        .onAppear { management = existing?.management ?? false }
        .onDisappear { cancel() }
        .interactiveDismissDisabled(job != nil)
    }

    private func errorText(_ text: String) -> some View {
        Text(L10n.message(text)).font(.callout).foregroundStyle(.red).textSelection(.enabled)
    }

    private func connect() {
        let flow = BrowserBinding()
        browser = flow
        problem = nil
        progress = L10n.text("正在打开 Cloudflare，等待浏览器授权…")
        job = Task { @MainActor in
            defer { if browser === flow { job = nil; browser = nil } }
            do {
                let result = try await flow.login(management: management)
                try Task.checkCancellation()
                progress = L10n.text("正在读取已授权的账号…")
                let visible = try await CloudMCP().accounts(token: result.accessToken)
                try Task.checkCancellation()
                let choices = visible.filter { existing == nil || $0.id == existing?.id }
                guard !choices.isEmpty else {
                    problem = existing == nil ? L10n.text("本次授权没有可见账号。请检查浏览器登录身份和账号读取权限。") : L10n.text("本次授权没有包含要更新的账号。请在浏览器中选择原账号。")
                    return
                }
                accounts = choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                selected = choices.count == 1 ? [choices[0].id] : []
                grant = result
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private func cancel() {
        job?.cancel()
        browser?.cancel()
        browser = nil
        job = nil
    }

    private func reset() {
        grant = nil
        accounts = []
        selected = []
        problem = nil
    }
}
