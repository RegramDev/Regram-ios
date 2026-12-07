#!/bin/bash
# Reza 一键打包：准备依赖 + 生成 CI 配置 + 构建 + 出 IPA。
# 只在这台机器上做"能做的事"，不代替 Xcode：需要 arm64 Mac + Xcode 27.x + 约 40GB 空闲空间。
#
#   ./build-ipa.sh            # 完整打包
#   ./build-ipa.sh --check    # 只体检环境，不构建
#
# 可选环境变量（默认值与 Telegram/Telegram-iOS/Config-Fork.xcconfig 一致）：
#   RG_BUNDLE_ID / RG_TEAM_ID / RG_API_ID / RG_API_HASH / RG_URL_SCHEME / RG_APS_ENV
set -euo pipefail
cd "$(dirname "$0")"

CHECK_ONLY=0
[[ "${1:-}" == "--check" ]] && CHECK_ONLY=1

fail() { echo "✗ $*" >&2; exit 1; }
ok() { echo "✓ $*"; }

# ---------- 1. 体检 ----------
arch="$(uname -m)"
[[ "$arch" == "arm64" ]] || fail "需要 Apple Silicon（arm64），当前是 $arch。Bazel 只提供 darwin-arm64 包，Intel Mac 无法构建。"
ok "架构 arm64"

command -v xcodebuild >/dev/null || fail "没找到 xcodebuild，先安装 Xcode。"
xcode_line="$(xcodebuild -version | head -1)"
xcode_major="$(printf '%s\n' "$xcode_line" | sed -n 's/^Xcode \([0-9]*\).*/\1/p')"
[[ "$xcode_major" == "27" ]] || fail "需要 Xcode 27.x（versions.json 与 build-system/ci/build.sh 都硬性要求），当前：$xcode_line"
ok "$xcode_line"

xcode-select -p >/dev/null || fail "xcode-select 未指向 Xcode。"
ok "DEVELOPER_DIR=$(xcode-select -p)"

free_gb="$(df -g . | awk 'NR==2 {print $4}')"
[[ "$free_gb" -ge 30 ]] || fail "磁盘可用 ${free_gb}GB，至少留 30GB（Bazel 缓存 + 产物）。"
ok "可用空间 ${free_gb}GB"

if [[ "$CHECK_ONLY" == "1" ]]; then
    echo
    echo "环境满足构建要求。去掉 --check 即可开始打包（首次约 1–2 小时，含拉子模块与 Bazel 依赖）。"
    exit 0
fi

# ---------- 2. 子模块（webrtc / tgcalls / rules_apple 等，几个 GB） ----------
if [[ -z "$(ls -A build-system/bazel-rules/rules_apple 2>/dev/null)" ]]; then
    echo "→ 初始化 git 子模块（较慢，只做一次）"
    git submodule update --init --recursive
fi
ok "子模块就绪"

# ---------- 3. 生成 build-input/ci/configuration.json ----------
# prepare.py 会用它合成"参考用"描述文件（自签证书 + 假 UDID），所以不需要 Apple 账号。
mkdir -p build-input/ci
python3 - "$PWD/build-input/ci/configuration.json" <<'PY'
import json, os, sys
bundle = os.environ.get('RG_BUNDLE_ID', 'fork.telegram.Fork')
config = {
    'rg_config': '',
    'telegram_api_hash': os.environ.get('RG_API_HASH', '7245de8e747a0d6fbe11f7cc14fcc0bb'),
    'telegram_api_id': os.environ.get('RG_API_ID', '8'),
    'telegram_app_center_id': '',
    'telegram_app_specific_url_scheme': os.environ.get('RG_URL_SCHEME', 'tgfork'),
    'telegram_appstore_id': '0',
    'telegram_aps_environment': os.environ.get('RG_APS_ENV', 'development'),
    'telegram_bundle_id': bundle,
    'telegram_enable_icloud': False,
    'telegram_enable_siri': False,
    'telegram_enable_watch': False,
    'telegram_is_appstore_build': 'true',
    'telegram_is_internal_build': 'false',
    'telegram_premium_iap_product_id': '',
    'telegram_team_id': os.environ.get('RG_TEAM_ID', 'REGRAM0001'),
    'telegram_use_xcode_managed_codesigning': False,
}
with open(sys.argv[1], 'w') as f:
    json.dump(config, f, indent=2, ensure_ascii=False)
PY
ok "生成 build-input/ci/configuration.json（bundle=$bundle，ad-hoc 签名）"

# ---------- 4. 构建 ----------
# build.sh 负责：下载指定版本 bazel、prepare.py 生成配置、bazel build //Telegram:Reza、package.py 出包
echo "→ 开始构建（首次 1–2 小时，中途别让 Mac 睡眠）"
bash build-system/ci/build.sh

# ---------- 5. 报告 ----------
ipa="$(ls -t build/artifacts/*.ipa | head -1)"
[[ -f "$ipa" ]] || fail "构建结束但没有产物，检查上面的日志。"
echo
ok "IPA: $ipa"
echo "  最低系统版本："
/usr/libexec/PlistBuddy -c "Print :MinimumOSVersion" \
    <(/usr/bin/unzip -p "$ipa" 'Payload/*.app/Info.plist' 2>/dev/null) 2>/dev/null | sed 's/^/    app: /' || true
echo "  签名方式：ad-hoc（无 Apple 身份），装到设备前需要 Sideloadly/AltStore 重签，或使用 TrollStore。"
