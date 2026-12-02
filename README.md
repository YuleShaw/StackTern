<img src="site/public/icon.png" width="64" height="64" alt="StackTern">

# StackTern 云燕

[English](README.en.md) · [官网](https://yuleshaw.github.io/StackTern/) · [下载 macOS 版](https://github.com/YuleShaw/StackTern/releases/latest/download/StackTern-macOS-arm64.zip)

StackTern 是一款原生 macOS 菜单栏工具。用一个项目标签页同时查看多个账号的代码仓库、构建、域名和数据库。

| 服务 | 连接与功能 |
| --- | --- |
| Cloudflare | 浏览器授权或 API Token。查看 Workers 构建、分支与部署，浏览 R2，管理 DNS 记录和 Worker 自定义域名。 |
| GitHub | GitHub CLI 网页登录或个人访问令牌。查看仓库和 Actions，创建 PR，核对 CI 后合并。 |
| Neon | 浏览器授权或 API Key。自动发现组织，查看 Postgres 项目、版本和区域。 |
| Upstash Redis | 浏览器授权或邮箱与 Developer API Key。查看数据库状态及区域。 |
| 自定义 API | 连接公开或需要密钥的 HTTPS JSON 接口，选择资源名称与摘要字段。 |

首页和项目标签支持跨账号勾选资源。可在「通知」中开启带声音的构建和 PR 提醒，点击后查看进度。界面支持简体中文、英文以及浅色和深色外观。

**安装**　支持 Apple Silicon、macOS 14 或更高版本。解压下载包，将 StackTern 拖入「应用程序」。当前发行包采用本地签名，详情见[安装指南](https://yuleshaw.github.io/StackTern/#install)。

**从源码运行**　使用 Xcode 16 或更高版本，或相应的 Command Line Tools。

```sh
./build.sh --test
./build.sh
open dist/StackTern.app
```

[上游同步](docs/upstream.md) · [MIT 许可证](LICENSE)
