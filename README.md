<img src="site/public/icon.png" width="64" height="64" alt="StackTern 云燕图标">

# StackTern 云燕

从 macOS 菜单栏追踪云资源。自定义首页，按项目把不同账号的 Worker、R2 存储桶、域名、Neon 项目、Upstash Redis 和 GitHub 仓库放进同一标签页。

[项目官网](https://yuleshaw.github.io/EdgeDesk/) · [下载 macOS 版](https://github.com/YuleShaw/EdgeDesk/releases/latest/download/StackTern-macOS-arm64.zip) · [版本记录](https://github.com/YuleShaw/EdgeDesk/releases) · [SHA-256 校验](https://github.com/YuleShaw/EdgeDesk/releases/latest/download/SHA256SUMS.txt)

## 安装与连接

支持 Apple Silicon，系统要求 macOS 14 或更高。解压后将 StackTern 拖到「应用程序」。当前发行包采用本地签名，尚未通过 Apple 公证。首次启动若被系统拦截，可核对下载摘要后按 Apple 的说明操作，也可从源码构建。[Apple 安装说明](https://support.apple.com/zh-cn/102445)

在管理窗口打开「服务连接」，从对应服务一行添加账号。已经连接的服务可以继续添加其他账号。通过账号菜单更新凭据或重新授权。手动填写的令牌和云服务授权保存在本机登录钥匙串。通过 GitHub CLI 连接时，StackTern 记录选定的登录名，令牌由 CLI 管理。

| 服务 | 连接方式 | 可查看的内容 |
| --- | --- | --- |
| Cloudflare | 浏览器授权或个人 API Token。授权时选择「只查看」或「管理域名」。 | Worker 构建与部署、R2 存储桶、域名区域、DNS 和 Worker 自定义域名。 |
| Neon | 浏览器只读授权或 Neon API Key。读取已授权组织，单个组织自动关联，多个组织按名称选择。 | 项目名称、Postgres 版本、区域和控制台入口。 |
| Upstash Redis | 浏览器授权时选择个人或团队账号和只读权限，也支持账号邮箱和 Developer API Key。 | 数据库名称、状态、区域和控制台入口。 |
| GitHub | GitHub CLI 网页登录或 fine-grained Personal Access Token。 | 仓库、默认分支、最新 Actions 运行，以及创建与合并 PR。 |
| 自定义 API | HTTPS JSON 接口，支持公开访问或 API Key。 | 用字段路径选取要显示的名称和摘要。 |

GitHub Token 可限定到需要的仓库。读取仓库列表需要 **Metadata · Read**，查看工作流另需 **Actions · Read**。浏览器登录使用官方 GitHub CLI，适合本机已在使用 `gh` 的用户。[GitHub CLI 登录说明](https://cli.github.com/manual/gh_auth_login)

例如，添加一个公开的自定义 API，地址填 `https://api.github.com/repos/YuleShaw/EdgeDesk/releases`，列表路径留空，名称字段填 `tag_name`，摘要字段填 `published_at`，即可在首页查看 StackTern 的版本记录。

## 功能

- **外观与卡片**　管理窗口侧栏底部可选「跟随系统」「浅色」「深色」。在菜单栏或管理窗口点击卡片左侧的箭头即可收起资源列表。刷新状态显示最近一次读取与上次相比是否有变化。
- **GitHub 快捷操作**　在仓库行打开「PR」选择创建或合并。提交前核对账号、仓库和源/目标分支。查看分支需要 Contents 读权限，创建 PR 需要 Pull requests 写权限，合并需要 Contents 写权限。读取 CI 摘要使用 Checks 和 Commit statuses 读权限。仓库的分支保护和审批规则仍由 GitHub 执行。

- **首页与分类**　「编辑首页」可指定要展示的资源。「新建页面」可在首页后添加命名标签，例如「生产环境」。选择账号和资源类型，勾选多个条目即可跨服务组合。关联随账号保存。
- **R2 与域名**　支持默认和指定管辖区的存储桶、DNS 区域及 Worker 自定义域名。升级前已绑定的 Cloudflare 浏览器账号如缺少 R2 权限，可在「服务连接」中重新授权。
- **构建与部署**　菜单栏每分钟刷新当前账号。可筛选失败或进行中的 Worker，查看最近 20 条 Workers Builds 记录、分支、提交和 PR 链接，以及当前部署的流量分配。通过 GitHub Actions 构建的项目，可在已连接的 GitHub 仓库中查看最近运行。
- **菜单栏快捷操作**　在菜单栏打开「Workers」，按 ⌘F 搜索 Worker，按 ⌘R 刷新，点击任一 Worker 打开构建详情。列表可独立滚动，切换账号和打开管理窗口的入口始终可见。
- **域名管理**　查看与新增 DNS 区域，增改 A、AAAA、CNAME、TXT、MX 记录，绑定或更换 Worker 自定义域名。保存前预览目标账号与变更，保存后重新读取核对。可在账号菜单中重新授权写权限。
- **多账号**　可从一次浏览器授权中选择多个可见账号，也可再次授权其他身份。各账号的资源列表独立，重启后恢复上次选择。

## 从 EdgeDesk 升级

退出旧版后打开 StackTern。此前的本地账号、登录钥匙串与分类会继续使用。首次读取原凭据时，macOS 可能要求确认访问。

## 开发

使用支持 Swift Testing 的 Xcode 16 或更新版本，或相应的 macOS Command Line Tools。

```sh
./build.sh --test
./build.sh
open dist/StackTern.app
```

通过 `./sync` 检查上游变化并同步 Cloudflare 接口映射。参考项目的修复在同步报告中列出，维护者可按需移植和验证。[上游同步说明](docs/upstream.md)

## 许可

[MIT](LICENSE)。StackTern 是独立项目，与 Cloudflare 无隶属关系。
