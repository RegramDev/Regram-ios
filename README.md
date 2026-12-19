<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Reza/RGBranding/AppIcons.xcassets/RGCatFluffyMint.appiconset/RGCatFluffyMint-dark.png" />
    <img src="Reza/RGBranding/AppIcons.xcassets/RGCatFluffyMint.appiconset/RGCatFluffyMint-light.png" alt="Reza" width="112" />
  </picture>

  <h1>Reza</h1>

  <p>
    <strong>基于 Telegram iOS 13.5 源码维护的开源第三方客户端</strong><br />
    端侧广告过滤 · 隐私防撤回 · 多引擎 AI 翻译与语音识别 · 深度外观定制 · 应用内无缝更新
  </p>

  <p>
    <a href="https://github.com/RegramDev/Regram-ios/releases/latest">
      <img src="https://img.shields.io/github/v/release/RegramDev/Regram-ios?label=Release&color=f59e0b" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/Telegram-13.5-26A5E4?logo=telegram&logoColor=white" alt="Telegram 13.5" />
    <img src="https://img.shields.io/badge/iOS-15.0%2B-000000?logo=apple&logoColor=white" alt="iOS 15.0+" />
    <a href="https://github.com/RegramDev/ReSieve">
      <img src="https://img.shields.io/badge/ReSieve-1.6.0-10b981" alt="ReSieve 1.6.0" />
    </a>
  </p>

  <p>
    <strong>简体中文</strong> ·
    <a href="README.en.md">English</a> ·
    <a href="https://github.com/RegramDev/Regram-ios/releases/latest">下载最新 IPA</a> ·
    <a href="docs/features.md">完整功能清单</a> ·
    <a href="docs/changelog.md">更新记录</a> ·
    <a href="https://linux.do/">LINUX DO 社区</a>
  </p>
</div>

---

## 核心亮点

| 能力 | 特性概览 |
| --- | --- |
| **ReSieve 1.6.0 端侧过滤** | 本机语义模型 + 关键词/正则规则，覆盖频道、群聊、置顶、ChatList v2 与动态流；消息不离设备，支持按会话查看与纠错。 |
| **隐私控制与防撤回** | 全局／单会话防撤回（可选排除机器人）、本地撤回记录与自定义标记、编辑历史、幽灵模式、群成员定向屏蔽与特别提醒。 |
| **AI 翻译、总结与语音转文字** | 支持 Telegram / Apple / Google / Yandex / 腾讯 TranSmart 及 OpenAI / Anthropic LLM；独立消息总结接口；支持 13.5 `tinyasr`、Apple 与 OpenAI 兼容 STT。 |
| **13.5 原生体验与深度外观** | 完整适配新版 ChatList v2、Profile v2 与 Settings v2；提供 28 套明暗双版桌面图标（含 17 款猫咪系列，默认大围脖橘白·浅绿）、底栏精简定制、拉丁/CJK 分离字体与富文本编辑。 |
| **可控网络与诊断** | 内置 HTTPS DNS / 系统 DNS / 自定义 DoH 与五档 IPv4/IPv6 策略；自带 DC1–DC5 时延测速与独立 A/AAAA DNS 诊断页。 |
| **应用内更新与备份** | 直连 GitHub Releases，校验版本、大小与 SHA-256；支持后台下载、灵动岛进度、本地证书重签（LCSign）与 TrollStore 安装，支持分类 JSON 备份。 |

---

## 下载与安装

最新正式版：**[Reza 13.5 (b34673)](https://github.com/RegramDev/Regram-ios/releases/latest)**（`master` 分支面向侧载参考 IPA；TestFlight 使用 `regram-beta` 分支，详见 [CI 说明](build-system/ci/README.md)）。

- **应用内更新（推荐，`b34666+`）**：前往 **设置 → Reza Pro → 管理与工具 → Reza 更新**，检查并下载新版（GitHub API 限流或不可达时自动回退至 Cloudflare 备用镜像源，全程严格校验 SHA-256），支持配置个人 P12/PFX 证书与描述文件本地重签安装，或直接交给 TrollStore 安装。
- **AltStore / SideStore 软件源**：添加 `https://reza.vki.im/source.json`（或打开 [https://reza.vki.im](https://reza.vki.im) 一键导入），支持 AltStore、SideStore、Feather 与 LiveContainer 自动追踪新版。
- **TrollStore**：在 [Releases](https://github.com/RegramDev/Regram-ios/releases/latest) 下载最新 `Reza-*.ipa`，直接导入覆盖安装。
- **自签／侧载工具**（LCSign、AltStore、SideStore、LiveContainer 等）：下载最新参考 IPA，沿用原有的应用身份（Bundle ID / App Group）覆盖安装即可保留数据。

> [!TIP]
> 从 `b34665` 或更早版本首次升级到新版，请先手动下载最新 IPA 并沿用原安装身份覆盖安装，之后即可正常使用应用内更新。

---

## 功能特性

### 消息与会话管理
- **无限本机置顶 & 最近会话**：主列表与归档均支持突破账号上限的本机置顶排序；按账号记录最近打开的 50 个聊天。
- **群聊／频道备注 & 书签**：为群聊与频道设置本机备注名（列表、标题与搜索同步生效）；长按消息收藏书签并按标签筛选管理。
- **双击动作 & 消息菜单定制**：双击可自定义回应、回复、复读、无引用复读、翻译、编辑或关闭；消息长按菜单支持自由显隐与排序。
- **发言追踪与编辑历史**：支持查看某成员在当前会话／话题或所有共同群组中的全部发言；本地记录观察到的文本、说明、富文本与图片替换历史。
- **分组与定时工具**：入群后快捷选分组、记住上次分组、自定义分组图标与展示方式；支持独立本机「每日首次启动」静默发送任务（与会员服务端定时互不干扰）。
- **实用信息增强**：可选自动展开剧透、显示消息 ID / 时间秒数 / 转发原始时间、批量撤销邀请与快速搜索链接。

### 过滤与隐私
- **规则 + ReSieve 本机广告识别**：支持隐藏／保留关键词与正则规则（含测试与导入导出）；开启 ReSieve 后可在群／频道资料页打开「ReSieve 过滤记录」查看并纠正判断（详见 [模型边界](docs/ad-semantic-model.md) 与 [ReSieve 仓库](https://github.com/RegramDev/ReSieve)）。
- **定向屏蔽与特别提醒**：支持群内屏蔽指定成员、按会话豁免过滤、临时显示隐藏内容，以及指定群成员发言特别提醒。
- **防撤回与撤回标记**：全局或按会话开关防撤回（支持忽略机器人新撤回消息）、本地撤回记录归档；已撤回标记支持图标、自定义文字／颜色、隐藏或半透明正文。
- **幽灵模式与隐私信息**：细粒度控制动态浏览、在线状态与输入状态上报；支持设置页隐藏手机号、用户 ID 提及链接、资料 ID / DC 地区 / 注册日期估算。
- **通知控制**：支持通知内容过滤、置顶与提及／回复策略、权限诊断与实验性通知恢复。

### 翻译、总结与语音识别
- **多后端翻译**：内置 Telegram、Apple、Google、Yandex、腾讯 TranSmart 与自定义 LLM（OpenAI Chat Completions / Anthropic Messages），覆盖单条消息、聊天、发送前及应用内网页翻译，完整保留代码、链接与格式。
- **AI 消息总结**：默认关闭，使用独立接口、模型、提示词与密钥；支持按时间范围（最近一小时／今天／最近一天／自定义，上限 5000 条或 64,000 字节）或单条／多选消息（上限 100 条）总结，提交前显式确认内容。
- **语音与圆视频转文字**：支持 Telegram（含 13.5 本地 `tinyasr`）、Apple 语音识别及自定义 OpenAI 兼容 Transcriptions API，结果直接嵌入原消息并支持复制、继续翻译与重试。

### 媒体、外观与网络
- **媒体增强**：本地音频（MP3/M4A/OGG/Opus 等，最长 60 分钟）直接作为语音消息试听发送；主流社交平台链接预览修复（X/Twitter、Instagram、TikTok、Reddit、Bluesky、Pixiv）；贴纸保存 PNG/GIF 与贴纸包 ZIP 备份；单条消息截图、媒体编码信息查看、相册大图与画质控制、合并视频多时长角标及播放器手势优化。
- **外观与输入**：28 套明暗双版图标（含 17 款猫咪系列，默认大围脖橘白·浅绿）；底栏支持联系人／通话标签显隐、隐藏底栏后的顶部设置与长按切号入口、自动及 50%–100% 宽度调节；拉丁与中日韩字体独立选择与 TTF/OTF/TTC 导入；支持盘古之白（收／发／编辑三开关）、回车发送、完整富文本编辑渲染与「显摆一下」本地装扮体验。
- **网络与诊断**：提供内置 HTTPS DNS / 系统 DNS / 自定义 DoH 与 5 种 IPv4/IPv6 策略（启用自定义网络策略时自动回退 `MtProtoKit` 严格执行）；内置 DC1–DC5 测速页与独立 DNS A/AAAA 诊断工具。
- **账号与数据**：支持彩色二维码登录、无限本机登录账号、离开 5 秒自动锁定、分类 JSON 设置备份恢复与一键清理本地数据。

> [!NOTE]
> **使用边界与隐私说明**
> - 防撤回与编辑历史仅能保留本机实际收到或观察到的内容；客户端功能无法绕过 Telegram 服务端或 iOS 系统的权限限制。
> - 自定义 AI 总结与语音转文字均由用户主动触发，自动排除私密聊天、一次性与受保护内容；API Key 仅保存在本机钥匙串，不会进入设置备份。
> - 自定义 DoH 与 IP 策略作用于原生 Telegram DC 及 SOCKS5/MTProto 代理连接，DoH 失败时不会静默降级至系统 DNS。

---

## 设置入口（Reza Pro）

所有增强配置集中在 **设置 → Reza Pro**，首页内置全局设置搜索（与原生设置页搜索共用目录与定位），长按任意设置项可复制不含敏感值的设置深链；书签入口位于设置首页「我的收藏」下方。

| 分类 | 主要配置项 |
| --- | --- |
| **聊天与消息** | 消息总结接口、消息动作与双击、聊天列表样式、分组与标签 |
| **输入与发送** | 输入工具栏、默认文字格式、盘古之白、回车发送、会话独立设置 |
| **翻译与语音** | 翻译引擎、自定义 LLM、网页翻译、语音／圆视频转文字后端 |
| **隐私与过滤** | 规则过滤、ReSieve 广告识别、隐藏用户、防撤回、撤回记录、幽灵模式 |
| **媒体与链接** | 链接预览修复、照片画质、贴纸保存、语音导入、录制与播放 |
| **外观与界面** | 字体管理、28 套桌面图标、底栏布局、截图标记、资料页显示 |
| **通知与提醒** | 实验性通知恢复、通知内容过滤、置顶与提及／回复提醒 |
| **网络与传输** | DNS / DoH / IP 策略、传输参数、通话连接、DC1–DC5 与 DNS 诊断 |
| **显摆一下** | 本地会员、星币／TON 与本地礼物装扮、手机号显示、评级与资料卡 |
| **管理与工具** | 分类设置备份与恢复、不活跃群组与频道清理（含服务端核验）、应用内更新（证书 / TrollStore / AltStore 源）、本地数据清理 |

---

## 从源码构建

### 环境要求
- macOS + 完整版 **Xcode 27.1**、**Bazel 9.2.0**、**Python 3**、**Git**（精确版本见 [versions.json](versions.json)）
- 主应用构建目标：`//Telegram:Reza`

### 1. 获取源码并应用兼容补丁

```sh
git clone --recursive https://github.com/RegramDev/Regram-ios.git Reza-ios
cd Reza-ios
git submodule update --init --recursive

# 检查并应用 rules_apple 兼容补丁（详见 build-system/patches/README.md）
git -C build-system/bazel-rules/rules_apple apply --check ../../patches/rules_apple-local.patch
git -C build-system/bazel-rules/rules_apple apply ../../patches/rules_apple-local.patch
```

### 2. 准备本地构建配置

复制模板到已被 Git 忽略的 `build-input/`，填入你自己的 Bundle ID、Team ID 与 Telegram API 凭据（可在 [my.telegram.org](https://my.telegram.org/apps) 申请）：

```sh
mkdir -p build-input
cp build-system/template_minimal_development_configuration.json build-input/reza-development.json
```

### 3. 生成模拟器工程或构建真机 IPA

```sh
# 生成 Xcode 模拟器开发工程
python3 build-system/Make/Make.py --overrideXcodeVersion \
  --cacheDir="$PWD/build-input/bazel-cache" \
  generateProject \
  --configurationPath=build-input/reza-development.json \
  --xcodeManagedCodesigning --disableProvisioningProfiles

# 构建真机 arm64 Release IPA（需准备匹配主应用与 6 个扩展的签名材料）
python3 build-system/Make/Make.py --overrideXcodeVersion \
  --cacheDir="$PWD/build-input/bazel-cache" \
  build \
  --configurationPath=build-input/reza-development.json \
  --codesigningInformationPath=build-input/codesigning \
  --buildNumber=10001 --configuration=release_arm64 \
  --target=//Telegram:Reza
```

产物位于 `bazel-bin/Telegram/Reza.ipa`。如需制作供 LCSign 等工具重签名的 ad-hoc 参考包，请参考 [LCSign 参考包打包说明](docs/lcsign-reference-packaging.md)。

> [!WARNING]
> 切勿将 `build-input/` 下的 API 凭据、证书、描述文件、IPA 或真实账号数据提交到任何公开仓库。`--overrideXcodeVersion` 仅跳过版本校验，不保证其他 Xcode 版本的工具链兼容。

---

## 文档导航

| 文档 | 说明 |
| --- | --- |
| [docs/features.md](docs/features.md) | 完整功能清单、入口、默认值与限制边界 |
| [docs/changelog.md](docs/changelog.md) | 历次版本更新记录 |
| [docs/upstream-sync/13.5.md](docs/upstream-sync/13.5.md) | Telegram 13.5 上游同步与适配记录 |
| [docs/ad-semantic-model.md](docs/ad-semantic-model.md) | ReSieve 本机广告识别模型与使用边界 |
| [docs/app-updates.md](docs/app-updates.md) | 应用内更新机制、证书签名与 TrollStore 安装说明 |
| [docs/lcsign-reference-packaging.md](docs/lcsign-reference-packaging.md) | 可重签参考 IPA 打包与校验流程 |
| [docs/richtext-composer.md](docs/richtext-composer.md) | 富文本编辑与渲染实现说明 |
| [docs/ui-testing.md](docs/ui-testing.md) | XCUITest 与离线回归检查说明 |
| [build-system/ci/README.md](build-system/ci/README.md) | 分支约定、GitHub Actions 构建与发布流程 |
| [docs/README.md](docs/README.md) | 全站文档目录 |
| [.github/CONTRIBUTING.md](.github/CONTRIBUTING.md) | 贡献指南 |

---

## 免责声明与致谢

- Reza 为独立维护的非官方客户端，与 Telegram 官方无任何隶属关系；二次分发请遵守本仓库及上游第三方依赖的开源协议，并明确标注为非官方版本。
- 感谢 [LINUX DO](https://linux.do/) 社区为开源项目提供交流与反馈平台，欢迎分享使用体验、提交 Issue 或 PR 共同完善 Reza。
