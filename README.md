# EdgeDesk

从 macOS 菜单栏查看 Cloudflare Workers、Neon 项目、Upstash Redis 和自定义 API。按项目建立标签页，把不同服务和账号的资源放在一起。

[项目官网](https://yuleshaw.github.io/EdgeDesk/) · [下载 macOS 版](https://github.com/YuleShaw/EdgeDesk/releases/latest/download/EdgeDesk-macOS-arm64.zip) · [版本记录](https://github.com/YuleShaw/EdgeDesk/releases) · [SHA-256 校验](https://github.com/YuleShaw/EdgeDesk/releases/latest/download/SHA256SUMS.txt)

## 安装与连接

支持 Apple Silicon，系统要求 macOS 14 或更高。解压后将 EdgeDesk 拖到「应用程序」。当前发行包采用本地签名，尚未通过 Apple 公证。首次启动若被系统拦截，可核对下载摘要后按 Apple 的说明操作，也可从源码构建。[Apple 安装说明](https://support.apple.com/zh-cn/102445)

在管理窗口打开「服务连接」，选择服务并验证账号。凭据保存在本机登录钥匙串。

| 服务 | 连接方式 | 可查看的内容 |
| --- | --- | --- |
| Cloudflare | 浏览器授权或个人 API Token。授权时选择「只查看」或「管理域名」。 | Worker 构建、部署、DNS 和自定义域名。 |
| Neon | Neon API Key。个人密钥访问组织项目时填写组织 ID。 | 项目名称、Postgres 版本、区域和控制台入口。 |
| Upstash Redis | 账号邮箱和 Developer API Key，可使用只读密钥。 | 数据库名称、状态、区域和控制台入口。 |
| 自定义 API | HTTPS JSON 接口，支持公开访问或 API Key。 | 用字段路径选取要显示的名称和摘要。 |

例如，添加一个公开的自定义 API，地址填 `https://api.github.com/repos/YuleShaw/EdgeDesk/releases`，列表路径留空，名称字段填 `tag_name`，摘要字段填 `published_at`，即可在首页查看 EdgeDesk 的版本记录。

## 功能

- **首页与分类**　首页显示各服务当前账号的概览。在管理窗口点「首页 → 新建页面」，可以把某个账号的概览、指定 Worker、Neon 项目或 Redis 数据库加入同一标签页。类别和资源关联保存在本机。
- **构建与部署**　菜单栏每分钟刷新当前账号。可筛选失败或进行中的 Worker，查看最近 20 条 Workers Builds 记录、分支、提交和 PR 链接，以及当前部署的流量分配。完全由 GitHub Actions 执行的作业，其构建结果需在 GitHub 查看。
- **菜单栏快捷操作**　在菜单栏打开「Workers」，按 ⌘F 搜索 Worker，按 ⌘R 刷新，点击任一 Worker 打开构建详情。列表可独立滚动，切换账号和打开管理窗口的入口始终可见。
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
