<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Reza/RGBranding/AppIcons.xcassets/RGCatFluffyMint.appiconset/RGCatFluffyMint-dark.png" />
    <img src="Reza/RGBranding/AppIcons.xcassets/RGCatFluffyMint.appiconset/RGCatFluffyMint-light.png" alt="Reza" width="112" />
  </picture>

  <h1>Reza</h1>

  <p>
    <strong>An open-source unofficial Telegram client maintained on top of Telegram iOS 13.5</strong><br />
    On-Device Ad Filtering · Privacy &amp; Anti-Revoke · AI Translation &amp; Speech · Custom UI · In-App Updates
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
    <a href="README.md">简体中文</a> ·
    <strong>English</strong> ·
    <a href="https://github.com/RegramDev/Regram-ios/releases/latest">Download Latest IPA</a> ·
    <a href="docs/features.md">Feature Catalog</a> ·
    <a href="docs/changelog.md">Changelog</a> ·
    <a href="https://linux.do/">LINUX DO Community</a>
  </p>
</div>

---

## Highlights

| Area | What Reza Adds |
| --- | --- |
| **ReSieve 1.6.0 On-Device Filtering** | On-device semantic ad classifier plus keyword/regex rules across channels, groups, pinned posts, ChatList v2, and feeds. Messages stay on your device, with per-chat review and correction. |
| **Privacy & Anti-Revoke** | Global and per-chat anti-revoke (with optional bot exclusion), local revoked archive and customizable markers, local edit history, ghost controls, per-group member hiding, and member alerts. |
| **AI Translation, Summary & STT** | Telegram, Apple, Google, Yandex, TranSmart, and custom LLM (OpenAI / Anthropic) translation; dedicated message summarization; 13.5 `tinyasr`, Apple, and OpenAI-compatible speech transcription. |
| **Telegram 13.5 Native UI & Customization** | Full parity with ChatList v2, Profile v2, and Settings v2; 28 light/dark app icons (including 17 cat icons, Fluffy Mint Cat by default), streamlined tab-bar controls, separate Latin/CJK fonts, and rich-text editing. |
| **Network Policy & Diagnostics** | Built-in HTTPS DNS, System DNS, or custom DoH plus five IPv4/IPv6 modes, DC1–DC5 latency testing, and standalone A/AAAA DNS diagnostics. |
| **In-App Updates & Backups** | Direct GitHub Releases updater with version, size, and SHA-256 verification; background downloads, Live Activity progress, local certificate signing (LCSign) or TrollStore handoff, and categorized JSON backups. |

---

## Download & Install

Latest public release: **[Reza 13.5 (b34673)](https://github.com/RegramDev/Regram-ios/releases/latest)** (`master` builds sideload reference IPAs; TestFlight runs from `regram-beta` — see the [CI guide](build-system/ci/README.md)).

- **In-App Updater (Recommended for `b34666+`)**: Open **Settings → Reza Pro → Management & Tools → Reza Updates**. Automatically falls back to the Cloudflare mirror (`https://reza.vki.im/update/latest.json`) with full SHA-256 verification when GitHub API is rate-limited or unreachable. Supports local re-signing with your own P12/PFX certificate and provisioning profile, or direct installation via TrollStore.
- **AltStore / SideStore Source**: Add `https://reza.vki.im/source.json` (or open [https://reza.vki.im](https://reza.vki.im)) to track releases in AltStore, SideStore, Feather, or LiveContainer.
- **TrollStore**: Download the latest `Reza-*.ipa` from [Releases](https://github.com/RegramDev/Regram-ios/releases/latest) and install over your existing copy.
- **Sideloading / Re-signing Tools** (LCSign, AltStore, SideStore, LiveContainer, etc.): Download the latest reference IPA and install with the same Bundle ID and App Group to preserve local data.

> [!TIP]
> When upgrading from `b34665` or earlier for the first time, manually download the latest IPA and install it over your existing copy using the same installation identity. Subsequent updates work directly in-app.

---

## Feature Overview

### Messages & Chats
- **Unlimited Local Pins & Recent Chats**: Pin and reorder chats beyond Telegram limits in both the main list and archive; keep the 50 most recently opened chats per account.
- **Remarks & Bookmarks**: Assign per-account local display remarks to groups and channels; bookmark messages from the context menu and filter by tags under Saved Messages.
- **Double-Tap & Context Menu Control**: Customize double-tap actions (react, reply, repeat, no-quote repeat, translate, edit, or off) and enable, hide, or reorder message context-menu actions.
- **Sender History & Edit History**: Browse a user's messages in the current chat/topic or across all common groups; keep locally observed text, caption, rich-text, and photo edit history.
- **Folders & Daily Tasks**: Pick folders right after joining, remember last folder, customize folder icons/tabs, and schedule local per-account "Daily First Launch" tasks alongside native Premium schedules.
- **Message Utilities**: Optional auto-reveal spoilers, message IDs, timestamp seconds, original forward timestamps, bulk invite revocation, and quick search links.

### Filtering & Privacy
- **Keyword/Regex + ReSieve Ad Filtering**: Hide/allow rules with live testing and import/export; inspect and correct per-chat ReSieve records directly from any group or channel profile (see [model notes](docs/ad-semantic-model.md) and the [ReSieve repo](https://github.com/RegramDev/ReSieve)).
- **Per-Group Controls**: Hide specific members in selected groups, exempt chats from filters, temporarily reveal hidden content, and receive member-specific alerts.
- **Anti-Revoke**: Global or per-chat retention with optional exclusion for newly revoked bot messages, local revoked archive, and customizable icon/text/color/translucent revoked markers.
- **Ghost & Profile Privacy**: Control story view, online presence, and typing reporting; hide phone numbers in Settings; show profile IDs, DC regions, and estimated registration dates.
- **Notifications**: Notification content filtering, pin/mention/reply policies, permission diagnostics, and experimental notification recovery.

### Translation, Summarization & Speech
- **Multi-Engine Translation**: Telegram, Apple, Google, Yandex, TranSmart, and custom OpenAI/Anthropic LLMs for messages, chats, outgoing compose text, and in-app web pages while preserving links, code, and formatting.
- **AI Message Summarization**: Off by default with a separate endpoint, model, prompt, and API key; supports time ranges (up to 5,000 messages / 64,000 bytes) and single/multi-selection (up to 100 messages) with explicit pre-upload confirmation.
- **Speech-to-Text**: Choose Telegram (including 13.5 on-device `tinyasr`), Apple Speech, or custom OpenAI-compatible Transcriptions API for voice notes and round videos, rendered inline with copy, translate, and retry controls.

### Media, Appearance & Network
- **Media Tools**: Send local audio files (MP3/M4A/OGG/Opus, up to 60 minutes) as voice messages with native preview; fix link previews for X/Twitter, Instagram, TikTok, Reddit, Bluesky, and Pixiv; save static/animated stickers as PNG/GIF or back up sticker packs as ZIP; single-message screenshots, media metadata, HD/large photo controls, per-video album duration badges, and refined video controls.
- **Appearance & Input**: 28 light/dark app icons; streamlined tab bar with Contacts/Calls toggles, hidden-tab-bar Settings/account-switcher access, and automatic or 50%–100% width; independent Latin and CJK font selection with TTF/OTF/TTC import; three-way Pangu spacing, Return-to-Send, full rich-text composer/renderer, and local "Show Off" appearance/gifts preview.
- **Network & Diagnostics**: Built-in HTTPS DNS, System DNS, or custom DoH plus five IPv4/IPv6 policies (automatically falling back to `MtProtoKit` when custom policies are active), DC1–DC5 latency testing, and standalone A/AAAA DNS diagnostics.
- **Accounts & Backups**: Color QR login, unlimited local accounts, 5-second auto-lock, categorized JSON settings backup/restore, and full local data reset.

> [!NOTE]
> **Boundaries & Privacy**
> - Anti-revoke and edit history only preserve content observed on this device; client-side options cannot grant server-enforced Telegram or iOS capabilities.
> - Custom AI summarization and transcription are strictly user-initiated and exclude secret chats, view-once, and copy-protected media. API keys stay in the local Keychain and are never exported in backups.
> - Custom DoH and IP policies apply to native Telegram DC and SOCKS5/MTProto proxy connections and fail closed rather than silently downgrading to system DNS.

---

## Settings Map (Reza Pro)

All settings live in **Settings → Reza Pro**, with global search on the Pro home page (shared with native Settings search) and long-press deep links (exporting only page/control identifiers, never stored values). Bookmarks sit directly under Saved Messages on the main Settings screen.

| Section | Contents |
| --- | --- |
| **Chats & Messages** | Summarization API, message actions & double-tap, chat list layout, folders |
| **Input & Sending** | Input toolbar, default formatting, Pangu spacing, Return-to-Send, per-chat input |
| **Translation & Speech** | Translation providers, custom LLM, web translation, STT providers |
| **Privacy & Filters** | Keyword/regex rules, ReSieve, hidden users, anti-revoke, archive, ghost mode |
| **Media & Links** | Link preview fixes, photos, stickers, voice import, camera & playback |
| **Appearance & Interface** | Fonts, 28 app icons, tab-bar layout, screenshot markers, profile options |
| **Notifications & Alerts** | Experimental notification recovery, content filters, pin/mention/reply alerts |
| **Network & Transport** | DNS / DoH / IP policy, transport options, calls, DC1–DC5 & DNS diagnostics |
| **Show Off** | Local Premium, Stars/TON & local collectible gifts, phone display, ratings |
| **Management & Tools** | Settings backup/restore, in-app updates (Certificate / TrollStore), local wipe |

---

## Building from Source

### Requirements
- macOS with full **Xcode 27.1**, **Bazel 9.2.0**, **Python 3**, and **Git** (exact versions in [versions.json](versions.json))
- App target: `//Telegram:Reza`

### 1. Clone and apply the `rules_apple` compatibility patch

```sh
git clone --recursive https://github.com/RegramDev/Regram-ios.git Reza-ios
cd Reza-ios
git submodule update --init --recursive

# Inspect and apply the tracked rules_apple patch (see build-system/patches/README.md)
git -C build-system/bazel-rules/rules_apple apply --check ../../patches/rules_apple-local.patch
git -C build-system/bazel-rules/rules_apple apply ../../patches/rules_apple-local.patch
```

### 2. Create a local build configuration

Copy the template into Git-ignored `build-input/` and fill in your own Bundle ID, Team ID, and Telegram API credentials from [my.telegram.org](https://my.telegram.org/apps):

```sh
mkdir -p build-input
cp build-system/template_minimal_development_configuration.json build-input/reza-development.json
```

### 3. Generate a simulator project or build a device IPA

```sh
# Generate an Xcode simulator project
python3 build-system/Make/Make.py --overrideXcodeVersion \
  --cacheDir="$PWD/build-input/bazel-cache" \
  generateProject \
  --configurationPath=build-input/reza-development.json \
  --xcodeManagedCodesigning --disableProvisioningProfiles

# Build an arm64 Release IPA (requires signing assets for the main app and 6 extensions)
python3 build-system/Make/Make.py --overrideXcodeVersion \
  --cacheDir="$PWD/build-input/bazel-cache" \
  build \
  --configurationPath=build-input/reza-development.json \
  --codesigningInformationPath=build-input/codesigning \
  --buildNumber=10001 --configuration=release_arm64 \
  --target=//Telegram:Reza
```

The built package is written to `bazel-bin/Telegram/Reza.ipa`. To create a re-signable ad-hoc reference IPA for tools such as LCSign, follow [docs/lcsign-reference-packaging.md](docs/lcsign-reference-packaging.md).

> [!WARNING]
> Never commit API credentials, certificates, provisioning profiles, IPAs, or real account data under `build-input/`. `--overrideXcodeVersion` only skips the version check and does not guarantee toolchain compatibility.

---

## Documentation

| Document | Description |
| --- | --- |
| [docs/features.md](docs/features.md) | Complete feature catalog, entry points, defaults, and limits |
| [docs/changelog.md](docs/changelog.md) | Release history |
| [docs/upstream-sync/13.5.md](docs/upstream-sync/13.5.md) | Telegram 13.5 upstream sync notes |
| [docs/ad-semantic-model.md](docs/ad-semantic-model.md) | ReSieve on-device classifier architecture and boundaries |
| [docs/app-updates.md](docs/app-updates.md) | In-app updates, local signing, and TrollStore installation |
| [docs/lcsign-reference-packaging.md](docs/lcsign-reference-packaging.md) | Ad-hoc reference IPA packaging and verification |
| [docs/richtext-composer.md](docs/richtext-composer.md) | Rich-text editing and rendering design |
| [docs/ui-testing.md](docs/ui-testing.md) | XCUITest and offline regression checks |
| [build-system/ci/README.md](build-system/ci/README.md) | Branch conventions, GitHub Actions, and release flow |
| [docs/README.md](docs/README.md) | Full documentation index |
| [.github/CONTRIBUTING.md](.github/CONTRIBUTING.md) | Contributing guide |

---

## Disclaimer & Community

- Reza is an independently maintained unofficial client and is not affiliated with Telegram. Redistributions must comply with the licenses of this repository and its upstream/third-party dependencies and clearly identify the build as unofficial.
- Thanks to the [LINUX DO](https://linux.do/) community for hosting discussion and feedback around open-source projects — issues, ideas, and pull requests are always welcome.
