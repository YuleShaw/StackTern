<img src="site/public/icon.png" width="64" height="64" alt="StackTern">

# StackTern

[简体中文](README.md) · [Website](https://yuleshaw.github.io/StackTern/en/) · [Download for macOS](https://github.com/YuleShaw/StackTern/releases/latest/download/StackTern-macOS-arm64.zip) · [Roadmap (Chinese)](docs/roadmap.md)

**Light in your menu bar. Full view of every stack.**

StackTern is a native Swift macOS menu bar app and cloud workbench. Group a project's repositories, Workers builds, R2 buckets, domains, and databases across multiple accounts in a single tab—with no relay backend, zero third-party Swift dependencies, and credentials kept strictly in your local Keychain.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/public/en/workspace-dark.png">
    <img src="site/public/en/workspace.png" alt="StackTern project tab showing a GitHub repository and Actions run alongside Cloudflare Workers, R2, Neon, Upstash Redis, and Worker custom domains" width="840">
  </picture>
</p>

## Highlights

- **Project-first across accounts**: Customize Home or create named project tabs by pinning resources from any connected account. Switching your active account never breaks a project tab's original bindings.
- **Beyond read-only**: Inspect GitHub Actions runs, open pull requests, verify CI checks, and safely merge (merge, squash, or rebase) with head SHA and identity checks. Create Cloudflare zones, edit DNS records, and bind Worker custom domains with a preview → confirm → read-back workflow.
- **Menu bar status & quiet alerts**: The menu bar icon surfaces active builds, failure counts, and read issues at a glance, with `⌘F` search and status filters in the popover. Opt into native macOS alerts for new builds and open pull requests, and click a notification to jump straight to it.
- **Native, direct, least-privilege**: Uses official hosted Remote MCP OAuth (loopback callback, PKCE, and rotating refresh tokens) for Cloudflare, Neon, and Upstash, plus GitHub CLI web sign-in or fine-grained PATs. No intermediary server, no telemetry, and local-only macOS Keychain storage (not synced to iCloud). Supports English, Simplified Chinese, and light/dark appearances.

## Supported services

| Service | Sign-in | Capabilities |
| --- | --- | --- |
| **Cloudflare** | Browser sign-in (Read-only / Manage domains) or API token | Read & write: batch Workers build tracking and active deployment splits, R2 buckets across 5 jurisdictions, DNS zones/records, and Worker custom domains. |
| **GitHub** | `gh` CLI web sign-in or fine-grained personal access token | Read & write: repositories and latest Actions runs, create pull requests, review CI checks & mergeability, and merge. |
| **Neon** | Browser sign-in or API key | Read-only: automatic personal/organization discovery, Postgres projects, versions, regions, and console links. |
| **Upstash Redis** | Browser sign-in or email + Developer API key | Read-only: Redis database status and regions (only display metadata is decoded; database credentials are ignored). |
| **ImmortalWrt / OpenWrt** | Router username and password, with an optional Clash / Mihomo controller and secret | Pin device, network interface and service status to a project tab. Switch the active node of a manual selector group. |
| **Custom API** | Public or custom auth header (HTTPS) | Read-only: connect any HTTPS JSON endpoint and map list, name, and detail fields via dot paths. |

Add the router’s management address in Connections. Enter its Clash controller address separately. You can save the connection offline and pin its overview to a tab. Refresh when the gateway is reachable to pick individual interfaces, services and selector groups. Plugin status depends on what the firmware exposes through ubus. To connect through a proxy, enter an existing HTTP(S) CONNECT or SOCKS5 endpoint that your Mac can reach and that can reach the gateway.

## Install

Requires **Apple Silicon** and **macOS 14 or later**. Releases are built from the public source and include `SHA256SUMS.txt`:

1. Download `StackTern-macOS-arm64.zip` and `SHA256SUMS.txt` from [Releases](https://github.com/YuleShaw/StackTern/releases/latest), then verify with `shasum -a 256 -c SHA256SUMS.txt`.
2. Unzip and drag `StackTern.app` into **Applications**. Releases use an ad hoc signature (not notarized by Apple); see the [Installation guide](https://yuleshaw.github.io/StackTern/en/#install) for first-launch steps.

## Build from source

Zero external packages—requires **Xcode 16 or later** (or the matching Command Line Tools):

```sh
./build.sh --test
./build.sh
open dist/StackTern.app
```

---

[Roadmap (Chinese)](docs/roadmap.md) · [Upstream sync notes (Chinese)](docs/upstream.md) · [MIT license](LICENSE)
