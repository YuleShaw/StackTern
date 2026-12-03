# StackTern 演进路线图

本文档记录 StackTern 的产品方向与演进思路。路线图以**克制、可验证、贴合现有架构**为原则，不设固定排期，按实际开发价值逐步推进。

## 核心设计原则

1. **项目优先（Project-First）**：围绕“一个项目的全栈云资源”组织视图与操作，而不是按云厂商割裂成多个后台窗口。
2. **零后端本机直连（Local-First & Zero-Relay）**：坚持纯原生 Swift、无中转服务器、无遥测；优先复用各云服务商的官方托管 Remote MCP OAuth（DCR + PKCE）实现本机最小权限连接，所有凭据仅存于 macOS 钥匙串。
3. **只做最高频的 20% 写操作**：不做大而全的 Web 控制台替代品，只覆盖日常发版与巡检最高频的动作，且所有写操作必须遵循「预览变更 → 明确确认 → 回读校验」。

---

## 当前基线（v0.6.x）

- 菜单栏弹窗 + 原生工作台窗口，支持跨账号钉选资源的「首页」与自定义命名项目标签页。
- 支持 **Cloudflare**（Workers 构建与部署、R2 存储桶、DNS 区域与记录、Worker 自定义域名）、**GitHub**（仓库、Actions 最近运行、PR 创建与 CI 核对后合并）、**Neon**（组织自动发现与 Postgres 项目）、**Upstash Redis**（只读元数据清单）与 **自定义 HTTPS JSON API**。
- 原生双语（简中 / 英文）、浅/深色外观、构建成功与新开放 PR 桌面通知，以及自动化的上游 `cloudflare/mcp` 契约同步机制（见 [上游同步](upstream.md)）。

---

## 阶段一：彻底统一“项目优先”与异常告警闭环

目标：消除早期单 Cloudflare 账号架构的遗留边界，让菜单栏和通知真正服务于“全部已关注项目”。

- **项目级菜单栏汇总**：菜单栏图标的状态提示与角标不再仅绑定当前选中的单个 Cloudflare 账号，而是聚合所有项目页中钉选资源的异常状态（Cloudflare 构建失败、GitHub Actions 失败、待处理 PR）。
- **补齐失败类桌面通知**：在现有“构建成功 / 新开放 PR”基线之上，补充 Cloudflare 构建失败与已关注仓库 GitHub Actions 失败的原生提醒，保持防刷屏基线与深链直达。
- **高频微操作补强**：
  - Workers 详情增加一键直达 Cloudflare 控制台日志页，并评估安全可控的「回滚至上一部署版本」。
  - GitHub Actions 卡片支持失败运行直达日志与快捷重新运行（Re-run）。
  - 自定义 API 增加可选的跳转链接字段（`urlPath`）与轻量状态着色规则（如 `ok`/`healthy` 与 `error`/`down`），便于接入健康检查、Uptime Kuma 或自建状态接口。

---

## 阶段二：抽象通用 Remote MCP 连接器与生态扩展

目标：将 StackTern 最具差异化的“官方 Remote MCP + OAuth 浏览器直连”能力沉淀为通用协议层。

- **标准 MCP OAuth 元数据发现**：支持按 RFC 9728（`/.well-known/oauth-protected-resource`）与 OAuth Authorization Server Metadata 动态发现授权端点，逐步减少对各云服务商端点的硬编码。
- **扩展现代云栈一等公民**：基于通用 MCP 连接器与轻量化 REST 适配，按需接入同样提供官方 Remote MCP 或简洁只读 API 的服务（如 Vercel、Supabase、Sentry、Railway、Linear 等）。
- **自定义只读 Remote MCP 接入**：将「自定义 API」的能力延伸至用户自选的只读 Remote MCP 服务，使用户能够以同样安全的浏览器授权方式扩展个人工作台。

---

## 阶段三：声明式项目配置与分发体验升级

目标：降低多设备迁移成本与首次安装摩擦。

- **声明式项目布局导入/导出**：支持将项目标签页、钉选的资源标识与自定义 API 映射导出为纯文本配置（如 `.stacktern.json`，严格不含任何密钥与令牌），方便换机恢复或在团队内共享同一套项目视图模板。
- **更顺滑的安装与升级**：
  - 提供官方 Homebrew Cask 并接入发布工作流自动更新，实现一条命令安装与升级。
  - 在工作台内增加轻量的 GitHub Releases 新版本检查提示（仅主动/静默只读检查，不后台静默覆盖）。
  - 随着用户规模增长，评估引入 Apple Developer ID 公证（Notarization），消除首次启动的 Gatekeeper 拦截。
