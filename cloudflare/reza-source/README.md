# Reza Cloudflare Source (`https://reza.vki.im`)

开源的 Cloudflare Worker，为 Reza 提供两项只读分发能力：

1. **AltStore / SideStore 软件源**（`GET /source.json`、`GET /altstore.json`）
   - 遵循 [AltStore Source 规范](https://developer.altstore.io/)，自动同步 [RegramDev/Regram-ios Releases](https://github.com/RegramDev/Regram-ios/releases) 的正式版本、`buildVersion`、文件大小、SHA-256 与应用权限清单。
   - 首页（`/`）提供一键添加 AltStore / SideStore 链接与最新版下载入口。
2. **应用内自动更新限流兜底**（`GET /update/latest.json` 与 `GET /download/:tag/:filename`）
   - 通过 KV 快照 + `If-None-Match`（ETag）+ 定时任务（每 15 分钟）缓存 GitHub Release 元数据；当 GitHub API 触发限流时自动回退至 GitHub 非 API 跳转与 `.sha256` 校验文件。
   - `/download/:tag/:filename` 仅允许匹配官方 `Reza-*.ipa` / `Regram-*.ipa` 标签与文件名的请求，流式转发 GitHub Release 文件并支持 `HEAD` 与 `Range`，不在 Worker 内存缓冲包体。
   - 客户端在端侧仍独立校验版本、包体大小、SHA-256 及主应用与扩展身份。

## 端点一览

| 路径 | 用途 |
| --- | --- |
| `GET /` | 软件源介绍页与 AltStore / SideStore 一键添加入口 |
| `GET /source.json` | AltStore / SideStore 源清单 JSON（别名 `/altstore.json`） |
| `GET /update/latest.json` | Reza 应用内更新限流兜底元数据 |
| `GET /download/:tag/:filename` | 流式下载指定正式版 IPA（支持 `HEAD` / `Range`） |
| `GET /download/latest` | 302 跳转至最新正式版 IPA |
| `GET /assets/icon.png` | 缓存的 Reza 应用图标 |
| `GET /health` | 同步状态检查 |

## 绑定与配置

- **KV 命名空间**：`REZA_SOURCE_KV`（缓存发布快照与 ETag）
- **定时任务**：`*/15 * * * *`（每 15 分钟刷新一次发布元数据）
- **可选 Secret**：`GITHUB_TOKEN`（只读 `public_repo` 权限，可选；未配置时自动使用 ETag 与非 API 兜底）

## 离线测试

```sh
node --test cloudflare/reza-source/worker.test.mjs
```
