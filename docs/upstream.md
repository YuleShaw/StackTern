# 上游同步

从仓库根目录运行 `./sync`（Python 3、Git 及可访问 GitHub 的网络）。它比较五个公开仓库的默认分支和[已锁定的提交](upstream-lock.json)，打印每项变动的 GitHub 比较链接，更新锁文件并重新生成 [CloudMCPRoutes.swift](../Sources/CloudCore/CloudMCPRoutes.swift)。同一组提交重复运行没有文件差异。`./sync --check` 按已锁定的提交重新核对生成结果。

| 上游 | StackTern 如何使用 |
| --- | --- |
| [Cloudflare MCP](https://github.com/cloudflare/mcp) | 按 HTTP 方法与路径读取 Forge 生成的单操作工具名称。浏览器登录后的账号发现、Workers、部署、构建历史与域名通道实际使用这些名称。 |
| [WorkerWidget](https://github.com/lloydhumphreys/cf-worker-widget) | 查看菜单栏、构建状态和刷新相关修复。 |
| [FlareOps](https://github.com/waltzaround/flareops) | 查看多账号、Workers 和 DNS 管理相关修复。 |
| [Homepage](https://github.com/gethomepage/homepage) | 参考服务分组、标签页和自定义 API 字段映射。 |
| [Neon for Herdr](https://github.com/neon-solutions/neon-herdr) | 参考按项目展示 Neon 区域、Postgres 版本和控制台入口。 |

## 审查变更

1. 查看 `./sync` 打印的提交范围。除 Cloudflare MCP 外，表中项目用于跟踪相关功能设计和修复。需要某个修复时，在对应的 StackTern 功能上复现问题，移植适用部分，添加回归测试，并在 PR 记录原提交。锁文件中的 SHA 表示检查范围的终点。
2. Cloudflare 工具改名会自动反映到 Swift 路由。上游删除操作、工具匹配不唯一或 Forge 格式不兼容会阻止生成。REST 操作、展开的请求/响应模型、权限或生成的工具定义变化会报告受影响的路径。描述或格式变化也可能需要复核。批量最新构建使用固定的只读 Code Mode 请求，该操作同样受锁文件检查。
3. 对照上游比较链接审查契约，并按需适配应用与测试。确认后运行错误消息给出的 `./sync --accept-contract <完整 MCP SHA>`。运行 `python3 scripts/test_sync.py`、`./sync --check` 和 `./build.sh --test`。

[Sync upstream](../.github/workflows/upstream-sync.yml) 支持手动触发，每周一 UTC 04:21 检查。发现更新后，它验证锁文件、运行应用测试并推送独立审查分支。仓库允许时会打开 PR，否则运行摘要会给出创建 PR 的链接。维护者审查后决定是否合并。源码仓库与线上 MCP 服务的发布时间可能不同，OAuth 真实账号上的结果需要单独验证。

Cloudflare 生成元数据源自 `cloudflare/mcp/src/generated/forge-mcp` 与 `src/generated/spec/spec.json.txt`，遵循 [Apache License 2.0](licenses/cloudflare-mcp-Apache-2.0.txt)。移植参考项目代码时，按其对应版本的许可证保留版权声明。
