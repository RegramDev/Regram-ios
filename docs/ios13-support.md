# iOS 13 / iOS 14 支持


> **门槛取 13.4 而非 13.0 的原因**：iOS 13.0–13.3 引入的增量 API（如 `FileHandle.read(upToCount:)`、`readabilityHandler` 一类）在 Telegram 13.5 的代码里被直接使用，逐个加 `#available` 回退的收益极低——13.0–13.3 的装机占比已接近零，而 13.4 覆盖了绝大多数仍在跑 iOS 13 的设备。WidgetKit 扩展仍单独要求 14.0。
2026-12-07。把 `//Telegram:Reza` 的最低系统从 **15.0 降到 13.4**，WidgetKit 扩展单独保持在 **14.0**。

## 为什么这次是移植而不是改一行

上游 `TelegramMessenger/Telegram-iOS` 一直是 `minimum_os_version = "13.0"`，直到 **2026-08-21**（`10095b48f5`，"build: refresh bazel rules and BUILD deps"）把它改成 15.0。那次提交只动了 `Telegram/BUILD` 一行，没有改代码；也就是说，13.0 时代的源码本来是能编译的，之后三个多月（到本仓库基线 `4334a025cf` / 13.5）新写的代码，以及 Reza 自己的 78 个模块，才是在「15.0 是下限」的前提下写的。

因此这里的工作分两部分：把构建配置改回去，以及把 2026-08 之后引入、以及在 Reza 里新写的 iOS 14/15 API 逐个补上 `#available` 或等价回退。

## 构建配置

| 目标 | 旧值 | 新值 | 说明 |
| --- | --- | --- | --- |
| `minimum_os_version`（app 与 6 个扩展） | 15.0 | **13.0** | `Telegram/BUILD` |
| `widget_extension_minimum_os_version`（`WidgetExtension`、`WidgetExtensionTests`） | 15.0 | **14.0** | WidgetKit 从 iOS 14 才有；嵌套 bundle 高于宿主是允许的 |
| `build-system/ci/package.py` 的 `MinimumOSVersion` 校验 | 只接受 15.0 | app／扩展 13.0、`.Widget` 14.0 | 否则打包脚本会把合法包判错 |

`WidgetExtension` 原来有一段注释说明「过去把 plist 压到 14.0，现在 app 下限已 ≥ 14 所以不压了」。这次没有恢复「压 plist」的做法，而是让二进制和 plist 同时为 14.0，避免 90208 校验错误。

## 新增：`Reza/RGSwiftUI/Sources/RGIOS13Compat.swift`

沿用工程里已有的 `xxxIfAvailable(...)` 约定，把 iOS 14/15 才有的 SwiftUI API 收口成一层可复用的回退：

- `RGProgressView()` / `RGProgressView("…")` / `RGProgressView(value:total:tint:)`：iOS 14+ 直接用 `ProgressView`，iOS 13 用 `UIActivityIndicatorView` / `UIProgressView` 桥接，tint 通过 `progressTintColor` 生效。
- `RGLabel`：`Label`（iOS 14）的图片 + 文字等价物。
- `RGNameGrid`：`LazyVGrid`（iOS 14）的固定列回退（行内 `HStack` + 占位 `Color.clear`）。
- `.rgOnChange(of:perform:)`：iOS 14+ 为 `onChange`；**iOS 13 在页面消失时执行一次**，设置页的最终值不会丢，只是不再逐次写入。
- `.rgAccessibilityLabel(_:)` / `.rgAccessibilityValue(_:)`：iOS 13 走已废弃但可用的 `accessibility(label:)`（目标为 13.0，因此不产生弃用告警）。
- `.rgTextSelection(_:)`：iOS 15 以下文本不可选。
- `.rgTint(_:)`：iOS 15 以下退回 `accentColor`。
- `RGUnsupportedSystemView(minimumSystem:)`：某个页面确实依赖更高系统时的占位页，避免「设置项点了没反应」。

`RGSettingsListSurface` 里原本硬编码的 `InsetGroupedListStyle()`（iOS 14）和 `SwitchToggleStyle(tint:)`（iOS 14）改为按系统分支，iOS 13 用 `GroupedListStyle()` 与无 tint 的 `SwitchToggleStyle()`。

## 逐项改写

**Objective-C（`UTType` 是 iOS 14）** —— 上游为升 15.0 把 `kUTType*` 换成了 `UTType`，这里换回 MobileCoreServices：

- `submodules/LegacyComponents/Sources/FLAnimatedImage.m`：`UTType` → UTI 字符串 + `kUTTypeGIF`。
- `TGFileUtils.m`：`UTTypeCreatePreferredIdentifierForTag` / `UTTypeCopyPreferredTagWithClass`。
- `TGGifConverter.m`、`TGMediaAsset.m`：`kUTTypeGIF`。
- `TGPassportAttachMenu.m`：`initForOpeningContentTypes:` → `initWithDocumentTypes:inMode:UIDocumentPickerModeImport`。
- `submodules/LegacyComponents/BUILD`：`sdk_frameworks` 补 `MobileCoreServices`。这个库开着 `-Werror`，UTI 的 C 函数需要一个明确链接的框架，靠 autolink 在这个目标上不可靠。

**Swift**

| 位置 | 旧 | 新 |
| --- | --- | --- |
| `NotificationService.swift` | `UTType.heic.identifier` | `"public.heic"`（通知扩展保持 13.0） |
| `RGMediaMetadata` | `UTType(mimeType:)`、`UTType(identifier:)` | MobileCoreServices 两次查表 |
| `RGStickerSave` | `UTType.gif/.png` | `com.compuserve.gif` / `public.png` |
| `RGFontDocumentPickerController` | `[UTType]` + `forOpeningContentTypes:` | UTI 字符串 + 14.0 分支内构造 `UTType` |
| `RGMessageFilterKeywordSelectionController` | `sheetPresentationController?.detents`、`UIButton.Configuration` | 15.0 分支保留气泡；13/14 用 page sheet 与普通 `UIButton` + `addTarget` |
| `AppBadgeSelectorController` | `LazyVGrid` | `RGNameGrid` |
| `RGCopyButton` | `Label` | `RGLabel` |
| 20 处 `ProgressView`、29 处 `.onChange`、13 处 `.accessibilityLabel/Value`、4 处 `.textSelection`、3 处 `.tint`、1 处 `.imageScale` | 直接调用 | 兼容层或直接去掉纯装饰参数 |
| `RGBookmarksController`、`RGLinkPreviewSettingsController` | `UIMenu(children:)` | 包在 `guard #available(iOS 14.0, *)` 里，iOS 13 上该行没有长按菜单（其余交互不变） |

**保持 iOS 14+ 的页面**：`@StateObject` / `@FocusState` 属于「没有等价物」的一类，与其伪造观察语义，不如让页面自报门槛。这几个页面在宿主闭包里用 `if #available` 分支，低版本显示 `RGUnsupportedSystemView`，入口签名不变：

| 页面 | 门槛 | 低版本表现 |
| --- | --- | --- |
| 数据中心诊断 `RGDatacenterDiagnostics` | 13 | 模型由宿主注入，改为 `@ObservedObject`，功能保留 |
| DNS 诊断 `rgDNSDiagnosticsController` | 14 | 占位页 |
| 应用内更新 `rgAppUpdateController` | 14 | 占位页 |
| 编辑历史里的图片单元 | 15 | 显示「图片不可用」，文字版本仍完整 |
| 本地礼物 `rgLocalGiftsController` | 15 | 占位页 |

也就是说：**iOS 13 上聊天、会话列表、设置主界面、字体、翻译、过滤、备份等全部可用；上表四页降级。**

## 审计脚本

`build-system/check-ios13-compat.py` 用一份 iOS 14/15/16 新增 API 清单扫描 `Telegram/` 与 `Reza/`（跳过 `submodules`、`third-party`、watch app 快照与测试夹具），并把命中位置落在 `#available` / `@available(iOS …)` 作用域内的行排除。

```sh
build-system/check-ios13-compat.py                       # 汇总 + 剩余命中
build-system/check-ios13-compat.py --min 15.0            # 只看 iOS 15 及以上
build-system/check-ios13-compat.py --json build-input/ios13-audit.json
build-system/check-ios13-compat.py --fail                # 接进 CI 时用
```

静态扫描是近似值：命中是「候选」，落在注释、`Tests/`、`RG*Tools/`、11.0 才有的 `CNContactStore.authorizationStatus`、`.secondary` 颜色上的都是误报，需要人工判读。

## 本地验证（需要 macOS）

Linux 上无法编译 iOS，以下是必须在本机执行的步骤，本文档不声称已经通过：

```sh
# 1. 全量构建（先去掉 -warnings-as-errors 之外的干扰，编译错误就是可用性缺口）
python3 build-system/Make/Make.py --configuration=debug_arm64 --bazel-args="--define=buildNumber=1"

# 2. 失败点按 "is only available in iOS 14.0 or newer" 逐条补 #available 或兼容层
# 3. 检查产物
/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' <Reza.app>/Info.plist   # 13.0
/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' <Reza.app>/PlugIns/Widget.appex/Info.plist  # 14.0
vtool -show-build <Reza.app>/Reza | grep minos                               # minos 13.0

# 4. 真机：iOS 13/14 各一台（或 13/14 模拟器），走一遍登录、聊天、设置、字体、翻译、过滤
```

## 已知边界

- **Xcode 27.1 对低版本 target 会告警**：SDK 支持的部署目标区间是 15.0–27.x，设为 13.0/14.0 会打印 "range of supported deployment target versions" 警告；这不阻止构建，但需要在 CI 里确认没有把警告当错误。
- **`catalyst-build/` 仍按 `arm64-apple-ios15.0-macabi` 编译第三方库**：Mac Catalyst 与 iOS 设备是两条构建路径，这次没有动 Catalyst；如果之后要用 Catalyst 出包，需要同步下调。
- **watch app 是 xcodebuild 独立构建**（`Telegram/WatchApp` 是快照，自带 watchOS 部署目标与 `NavigationStack`），不受本次 iOS 下限影响。
- **未编译验证**：本次改动的语法、类型、可用性判断都没经过 `swiftc`，必须按上面的步骤在本机跑一次全量构建。
