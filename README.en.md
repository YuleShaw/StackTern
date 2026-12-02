<img src="site/public/icon.png" width="64" height="64" alt="StackTern">

# StackTern

[简体中文](README.md) · [Website](https://yuleshaw.github.io/StackTern/en/) · [Download for macOS](https://github.com/YuleShaw/StackTern/releases/latest/download/StackTern-macOS-arm64.zip)

StackTern is a native macOS menu bar app. Group repositories, builds, domains and databases from multiple accounts in a tab for each project.

| Service | Sign-in and features |
| --- | --- |
| Cloudflare | Browser sign-in or API token. Track Workers builds, branches and deployments, browse R2 buckets, and manage DNS records and Worker custom domains. |
| GitHub | GitHub CLI browser sign-in or a personal access token. View repositories and Actions runs, create pull requests, and review CI before merging. |
| Neon | Browser sign-in or API key. Discover organizations and browse Postgres projects, versions and regions. |
| Upstash Redis | Browser sign-in or an email address and Developer API key. View database status and regions. |
| Custom API | Connect to a public or authenticated HTTPS JSON endpoint and choose the fields to display. |

Choose resources across accounts for Home or a project tab. Enable build and pull request alerts in Notifications, then click an alert to see its activity. The app supports English and Simplified Chinese, with light and dark appearances.

**Install** on an Apple Silicon Mac running macOS 14 or later. Unzip the download and drag StackTern into Applications. Releases use an ad hoc signature. [Installation guide](https://yuleshaw.github.io/StackTern/en/#install)

**Build from source** with Xcode 16 or later, or the corresponding Command Line Tools.

```sh
./build.sh --test
./build.sh
open dist/StackTern.app
```

[Upstream sync notes (Chinese)](docs/upstream.md) · [MIT license](LICENSE)
