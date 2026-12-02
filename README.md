# EdgeDesk

在 macOS 菜单栏切换 Cloudflare 账号，查看 Worker 构建、部署和域名。EdgeDesk 使用 Swift 和 SwiftUI 开发。

[项目官网](https://yuleshaw.github.io/EdgeDesk/) · [下载 macOS 版](https://github.com/YuleShaw/EdgeDesk/releases/latest/download/EdgeDesk-macOS-arm64.zip) · [版本记录](https://github.com/YuleShaw/EdgeDesk/releases) · [SHA-256 校验](https://github.com/YuleShaw/EdgeDesk/releases/latest/download/SHA256SUMS.txt)

## 安装与连接

支持 Apple Silicon，系统要求 macOS 14 或更高。解压后将 EdgeDesk 拖到「应用程序」。当前发行包采用本地签名，尚未通过 Apple 公证。首次启动若被系统拦截，可核对下载摘要后按 Apple 的说明操作，也可从源码构建。[Apple 安装说明](https://support.apple.com/zh-cn/102445)

打开 EdgeDesk，选择「只查看」或「管理域名」，点击「在浏览器中连接 Cloudflare」。在 Cloudflare 授权后，回到应用选择要绑定的账号。浏览器授权使用 Cloudflare 官方 API MCP 服务和 PKCE；凭据保存在本机登录钥匙串。也支持手动填写账号 ID 和个人 API Token。[Cloudflare 官方服务说明](https://github.com/cloudflare/mcp)

## 功能

- **构建与部署**　菜单栏每分钟刷新当前账号。可筛选失败或进行中的 Worker，查看最近 20 条 Workers Builds 记录、分支、提交和 PR 链接，以及当前部署的流量分配。完全由 GitHub Actions 执行的作业，其构建结果需在 GitHub 查看。
- **菜单栏快捷操作**　按 ⌘F 搜索 Worker，按 ⌘R 刷新，点击任一 Worker 打开构建详情。列表可独立滚动，切换账号和打开管理窗口的入口始终可见。
- **域名管理**　查看与新增 DNS 区域，增改 A、AAAA、CNAME、TXT、MX 记录，绑定或更换 Worker 自定义域名。保存前预览目标账号与变更，保存后重新读取核对。可在账号菜单中重新授权写权限。
- **多账号**　可从一次浏览器授权中选择多个可见账号，也可再次授权其他身份。各账号的资源列表独立，重启后恢复上次选择。

## 开发

使用支持 Swift Testing 的 Xcode 16 或更新版本，或相应的 macOS Command Line Tools。

```sh
./build.sh --test
./build.sh
open dist/EdgeDesk.app
```

通过 `./sync` 检查上游变化并同步 Cloudflare 接口映射。参考项目的修复在同步报告中列出，维护者可按需移植和验证。[上游同步说明](docs/upstream.md)

## 许可

[MIT](LICENSE)。EdgeDesk 是独立项目，与 Cloudflare 无隶属关系。
