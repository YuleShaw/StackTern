<img src="site/public/icon.png" width="64" height="64" alt="StackTern">

# StackTern 云燕

[English](README.en.md) · [官网](https://yuleshaw.github.io/StackTern/) · [下载 macOS 版](https://github.com/YuleShaw/StackTern/releases/latest/download/StackTern-macOS-arm64.zip) · [演进路线](docs/roadmap.md)

**轻驻菜单栏，按项目俯瞰云端全栈。**

StackTern 是一款纯原生 Swift 编写的 macOS 菜单栏与云资源工作台，跨账号把同一项目的代码仓库、Workers 构建、R2 存储桶、域名和数据库收进一个项目标签页。无后端中转、无第三方依赖，所有凭据仅存于本机钥匙串。

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/public/workspace-dark.png">
    <img src="site/public/workspace.png" alt="StackTern 项目标签页，集中展示 GitHub 仓库与 Actions、Cloudflare Workers、R2 存储桶、Neon、Upstash Redis 与 Worker 自定义域名" width="840">
  </picture>
</p>

## 核心特性

- **按项目跨账号聚合**：自定义「首页」或新建项目专属标签页，跨云厂商、跨账号勾选关联资源；切换当前账号后，已绑定的项目视图仍持续追踪原账号。
- **不止只读，直达高频操作**：查看 GitHub Actions 最近运行，在桌面端直接创建 PR、核对全部 CI Checks 并防竞态合并（Merge / Squash / Rebase）；Cloudflare DNS 记录、域名区域与 Worker 自定义域名均提供「预览变更 → 确认写入 → 自动回读验证」。
- **菜单栏常驻与进度提醒**：菜单栏图标实时指示构建进行中、失败计数与读取异常，弹窗支持 `⌘F` 检索与筛选；开启「通知」后对新构建与新开放 PR 发送带声音的系统提醒，点击直达进度。
- **零后端、纯原生、最小权限**：复用 Cloudflare、Neon、Upstash 官方托管 Remote MCP 的浏览器 OAuth（本机回环回调 + PKCE + 自动续期），GitHub 支持本机 `gh` CLI 网页授权或细粒度 PAT；无中转服务器、无遥测，凭据仅存本机 macOS 钥匙串（不同步 iCloud）。界面支持简体中文、英文与浅/深色外观。

## 支持的服务

| 服务 | 连接方式 | 功能范围 |
| --- | --- | --- |
| **Cloudflare** | 浏览器授权（只查看 / 管理域名）或 API Token | 读写：追踪 Workers 批量构建与部署流量占比，浏览 5 个管辖区 R2 存储桶，新增域名区域，管理 DNS 记录与 Worker 自定义域名。 |
| **GitHub** | `gh` CLI 网页登录或细粒度个人访问令牌 | 读写：查看仓库推送与最近 Actions 运行，创建 PR，核对 Checks / Commit Statuses 后执行合并。 |
| **Neon** | 浏览器授权或 API Key | 只读：自动发现个人与组织账号，查看 Postgres 项目、版本和区域并直达控制台。 |
| **Upstash Redis** | 浏览器授权或邮箱 + Developer API Key | 只读：查看 Redis 数据库状态与区域（仅解码展示元数据，不读取连接密码）。 |
| **ImmortalWrt / OpenWrt** | 路由器账号和密码，可另配 Clash / Mihomo 控制器及密钥 | 查看设备、网络接口与插件运行状态；在项目标签页切换手动策略组的节点。 |
| **自定义 API** | 公开访问或自定义认证请求头（HTTPS） | 只读：连接任意 HTTPS JSON 接口，按点路径映射列表、资源名称与摘要字段。 |

在「服务连接」添加路由器时，填写实际的管理地址；Clash 控制器地址与路由器管理地址分开填写。暂时不在路由器所在网络时可先保存连接，在页面编辑器勾选该路由器的概览。网关可达后刷新，即可选择具体接口、插件和策略组。插件状态取决于固件通过 ubus 提供的信息。需要经过代理时，填写能从本机访问且能到达网关的现有 HTTP(S) CONNECT 或 SOCKS5 入口。

## 安装

支持 **Apple Silicon**、**macOS 14 或更高版本**。发行包从公开源码构建，附带 `SHA256SUMS.txt` 校验文件：

1. 从 [Releases](https://github.com/YuleShaw/StackTern/releases/latest) 下载 `StackTern-macOS-arm64.zip` 与 `SHA256SUMS.txt`，执行 `shasum -a 256 -c SHA256SUMS.txt` 校验。
2. 解压并将 `StackTern.app` 拖入「应用程序」。当前发行包采用本地签名（未经过 Apple 公证），首次打开步骤见[安装指南](https://yuleshaw.github.io/StackTern/#install)。

## 从源码构建

零外部依赖，仅需 **Xcode 16 或更高版本**（或对应的 Command Line Tools）：

```sh
./build.sh --test
./build.sh
open dist/StackTern.app
```

---

[演进路线](docs/roadmap.md) · [上游同步](docs/upstream.md) · [MIT 许可证](LICENSE)
