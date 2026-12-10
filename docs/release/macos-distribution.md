# macOS 社区预览、签名与分发

macOS 发行包为 DMG。用户打开 DMG 后把 ShenView.app 拖入 Applications 安装。
支持 macOS 15.0 及以上、Apple 芯片（arm64）；不构建 Intel 或通用二进制，
也不启用 App Sandbox。应用需要直接访问用户选择的本地图片、压缩包和 Finder 排序。

默认打包产出 **community-preview**：免费、ad-hoc 签名，首次打开可能需要在系统设置中
按应用允许一次。配置 Developer ID 后产出 **signed**：可进一步公证；公证后正常下载
不出现 Gatekeeper 拦截，也是 Homebrew Cask 的前提。两条路径共用同一应用和许可检查。

## 渠道

| 渠道 | 签名 | 首次打开 | 用途 |
| --- | --- | --- | --- |
| community-preview | ad-hoc | 可能被 Gatekeeper 拦截，需手动允许一次 | 免费社区预览、开发和 CI |
| signed | Developer ID，可公证 | 公证后正常下载可直接打开 | 无摩擦分发和 Homebrew Cask |

社区预览不是“完全没有签名”。Apple 芯片要求代码至少有 ad-hoc 签名才能运行；
它保证应用内容完整，但没有 Apple 的开发者信任链和公证票据，所以系统仍可能拦截。

## 构建

构建机需要 macOS 15 及以上、Apple 芯片、Xcode 命令行工具、Flutter 3.47.9 或兼容版本，
以及[开发入门](../development/getting-started.md#macos)列出的 Homebrew 原生依赖。
首次构建会编译并缓存 FFmpeg、RAW/HDR、AVIF、归档和 SVG 组件。

从仓库根目录运行完整打包：

~~~sh
bash tool/release/package_macos.sh
~~~

已有对应版本 Release 应用时可跳过构建：

~~~sh
bash tool/release/package_macos.sh --skip-build
~~~

`--skip-build` 只核对应用版本和内容，不证明应用由当前提交构建；正式发布应从源码完整构建。
Flutter 不在 PATH 时设置 `FLUTTER_ROOT` 指向 SDK 根目录。脚本会检查应用版本、
最低系统版本、arm64 架构、内置解码器哈希、签名、许可、首次打开说明和 DMG 内容；
任一检查失败都会返回非零退出码。

| 参数 | 用途 |
| --- | --- |
| `--skip-build` | 复用 apps/viewer/build/macos/Build/Products/Release/ShenView.app |
| `--app <路径>` | 打包指定的应用副本，并隐含 `--skip-build` |
| `--sign-identity <身份>` | 使用 Developer ID Application 身份；默认 ad-hoc |
| `--notarize` | 提交 Apple 公证并装订票据；需同时提供身份和 profile |
| `--notary-profile <名称>` | notarytool 保存的钥匙串 profile |
| `--require-clean` | 工作区有未提交改动时拒绝打包 |
| `--output <目录>` | 覆盖默认产物目录 |

版本统一读取 apps/viewer/pubspec.yaml 的 `major.minor.patch+build`。产物目录和文件名
使用四段版本，应用内版本仍为 `major.minor.patch`：

~~~text
artifacts/releases/<版本.构建号>/macos-arm64/community-preview/
artifacts/releases/<版本.构建号>/macos-arm64/signed/
~~~

| 输出 | 用途 |
| --- | --- |
| `ShenView-<四段版本>-macos-arm64.dmg` | 应用、Applications 链接和许可 |
| `FIRST-OPEN.txt` | community-preview 的首次打开、SHA256 和源码构建说明；signed 不生成 |
| `SHA256SUMS.txt` | DMG 最终 SHA256 |
| `release.json` | 渠道、版本、架构、最低系统、提交、签名、公证和校验信息 |
| `signing.txt`、`entitlements.plist` | 应用签名和实际权限记录 |
| `dmg-verify.txt`、`bundle-compare.json` | DMG 校验及挂载前后应用一致性 |
| `channel-templates/homebrew/` | Homebrew Cask 模板；公证通过时另有填好的 `shenview.rb` |

ad-hoc 产物写入 `community-preview/`，Developer ID 产物写入 `signed/`。Release CI 生成
community-preview DMG，并把 `FIRST-OPEN.txt`、校验记录和回执保留在 Actions artifact；
Release 草稿再上传 DMG、`FIRST-OPEN.txt` 和平台校验记录。它不是公证发行版。

## 首次打开（社区预览）

从浏览器下载的 community-preview DMG 带有下载隔离标记。首次打开通常会被 Gatekeeper
拦截，这是预期行为，不代表文件损坏。

1. 用发布页的 `ShenView-<四段版本>-macos-arm64-SHA256SUMS.txt` 核对 DMG 的 SHA256。
2. 打开 DMG，把 ShenView.app 拖入 Applications，然后尝试启动。
3. 如果被拦截，打开“系统设置 → 隐私与安全性”，在“安全性”区域点“仍要打开”，
   完成系统认证后再次启动。英文系统为 System Settings > Privacy & Security >
   Open Anyway。
4. 仅在信任下载来源和文件内容时允许运行。

DMG 根目录和 Release CI 产物目录都包含 `FIRST-OPEN.txt`，内容与上述步骤一致。不同 macOS
版本的按钮位置和文字可能略有差异，以系统设置中的实际提示为准。
Windows 的校验文件仍为 `SHA256SUMS.txt`；macOS 的校验文件带平台后缀，避免双平台
Release 中重名。

不要全局关闭 Gatekeeper、降低系统安全设置、安装未知根证书，或把删除 quarantine
属性当作官方安装步骤。用户如果不想手动允许，可以从源码构建，或等待签名并公证的版本。

`release.json` 对 community-preview 记录 `distributionChannel: "community-preview"`、
`firstOpen: "FIRST-OPEN.txt"` 和 `gatekeeper: "manual-approval"`；signed 渠道记录
`firstOpen: null`，并使用 `spctl` 的实际结果。

## DMG 内容

DMG 根目录包含：

- `ShenView.app`：Release 应用，内置解码器、项目 LICENSE 和
  `Contents/Resources/codecs/licenses`。
- `Applications`：指向 /Applications 的符号链接。
- `FIRST-OPEN.txt`：仅 community-preview，包含中英文首次打开、校验和源码构建说明。
- `Licenses/LICENSE`：项目 Apache-2.0 许可。
- `Licenses/NOTICES`：从应用解压的 Flutter、Dart 包和引擎原始许可文本；
  应用内许可页会排除仅开发依赖。
- `Licenses/codecs/`：随包原生组件的原始许可目录。
- `Licenses/README.txt`：版本、源码提交和许可位置说明。

应用内许可页仍读取应用自身的许可目录；DMG 根目录的 `Licenses/` 让用户在安装前就能
查看和保存完整文本。

## 验证

打包脚本会挂载最终 DMG，重新检查应用签名、版本、架构和解码器，并逐文件比较暂存应用
与 DMG 内应用的内容、权限和符号链接。测试覆盖当前随包的 101 个解码器和动态库的 SHA256、
arm64 架构及最低 macOS 版本。应用不得带 App Sandbox 或 `get-task-allow` 权限。
community-preview 还会检查 `FIRST-OPEN.txt` 存在，并包含中英文的首次打开步骤。

对已有 DMG 做独立的安装生命周期检查：

~~~sh
bash tool/check/macos_dmg_smoke.sh
bash tool/check/macos_dmg_smoke.sh --dmg artifacts/releases/<版本>/macos-arm64/community-preview/ShenView-<版本>-macos-arm64.dmg
bash tool/check/macos_dmg_smoke.sh --launch
~~~

脚本校验 DMG、发布清单、首次打开说明和许可，复制到隔离目录后比较内容，再删除副本。
`--launch` 会从安装副本启动应用并确认进程保持 8 秒；需要已登录的桌面会话，Release CI 使用
不带 `--launch` 的检查。回执写入 `artifacts/check/macos-dmg-smoke/receipt.json`，
记录 `distributionChannel`、`firstOpenGuide` 和 `cleanDevice: false`。

## 签名与公证

community-preview 是受支持的免费渠道，但每次首次安装都可能需要用户手动允许。
要让普通用户下载后直接打开，并为 Homebrew Cask 做好准备，需要使用 Developer ID
签名并完成公证。两条路径共用同一打包入口，Developer ID 分支保留在脚本中。

### Developer ID

准备工作：

- 加入 Apple Developer Program，并创建 Developer ID Application 证书。
- 把证书和私钥放入登录钥匙串，确保 `security find-identity -v -p codesigning` 能找到。
- 记录 Team ID 和证书完整身份字符串。

~~~sh
bash tool/release/package_macos.sh \
  --sign-identity "Developer ID Application: Example (TEAMID)"
~~~

脚本先由内到外重签所有嵌套 Mach-O、framework、嵌套应用和 helper，再签应用本身。
Developer ID 分支启用 hardened runtime 和安全时间戳，主应用使用
apps/viewer/macos/Runner/Release.entitlements。签名后再次确认没有
`get-task-allow` 和 App Sandbox。完成后还会签 DMG，并记录 `spctl` 结果。
安全时间戳需要联网；公证还需要 Apple 服务可用。

签名身份不写入仓库。证书、私钥、密码和 App Store Connect 凭据都不得提交。

### 公证

先在本机保存 notarytool 凭据。下面的命令只在钥匙串中保存 profile，不把密码传入构建脚本：

~~~sh
xcrun notarytool store-credentials "shenview-notary" \
  --apple-id "<Apple ID>" \
  --team-id "<TEAMID>" \
  --password "<App 专用密码>"
~~~

然后执行签名和公证：

~~~sh
bash tool/release/package_macos.sh \
  --sign-identity "Developer ID Application: Example (TEAMID)" \
  --notarize \
  --notary-profile shenview-notary
~~~

公证会拒绝有未提交改动的工作区，确保应用、源码提交和最终 DMG 对应同一版本。
脚本提交 DMG 并等待结果。Accepted 后装订票据、运行 `stapler validate` 和
`spctl --assess`；原始结果保存为 `notarization.json`、`gatekeeper.txt`。失败时保留
notarytool 日志并以非零退出码结束，不会生成可发布的 `shenview.rb`。

公证通过只证明 Apple 接受了构建；安装、启动、文件授权和卸载仍须在干净设备验收。

## Homebrew Cask

Cask 模板位于 packaging/channels/homebrew/shenview.rb.in。只有同时满足以下条件才接入：

- DMG 已用 Developer ID 签名并通过公证，`stapler validate` 成功。
- 发布 tag 固定为 `v<major.minor.patch>`，DMG 使用该 tag 下的稳定下载地址。
- Bundle ID 保持 app.shenview.desktop，最低系统为 macOS 15，架构为 arm64。
- `release.json` 和 SHA256SUMS.txt 中的最终 DMG 哈希一致。

公证构建会在产物目录生成 `channel-templates/homebrew/shenview.rb`，其中版本、URL 和
SHA256 已填好。提交前在产物目录本地检查：

~~~sh
brew audit --cask ./channel-templates/homebrew/shenview.rb
brew install --cask ./channel-templates/homebrew/shenview.rb
brew uninstall --cask shenview
brew uninstall --cask --zap shenview
~~~

DMG 需先上传到固定 tag 的可访问 Release，再运行 `brew audit` 核对下载地址和哈希。
community-preview 不进入 Homebrew Cask；它的首次打开需要用户按应用允许一次，不能把
Cask 当作绕过 Gatekeeper 的渠道。Cask 的
`zap` 会删除 `~/Library/Application Support/ShenView`、`~/Library/Caches/ShenView`
和对应的偏好设置；普通卸载默认保留这些用户数据。

## 干净设备验收

以下清单是全新设备的完整流程。2026-12-10 维护者已接受
[本机干净应用状态验收](../development/macos-clean-install-acceptance-20261210.md) 作为 #7
当前版本的通过范围：旧应用和用户数据移出活动位置，DMG 安装、启动、卸载和干净重装均通过。
该结论不是全新设备验收；Gatekeeper 首次打开、TCC/LaunchServices 清零和签名公证仍未实测。

在全新的 macOS 15 及以上 Apple 芯片 Mac 或全新用户上执行，并按渠道记录首次打开行为：

1. 核对 DMG 的 SHA256 与发布清单一致。
2. 打开 DMG，把 ShenView.app 拖入 Applications。
3. community-preview：从浏览器下载后首次启动通常应被拦截，按 `FIRST-OPEN.txt` 在系统
   设置中允许一次，再次启动应成功；signed 公证版应直接启动，不出现 Gatekeeper 拦截。
4. 打开 JPEG、PNG、HEIC、相机 RAW 和 CBZ，检查文件关联候选、Finder 排序、窗口恢复和退出。
5. 退出应用，把 Applications 中的 ShenView.app 移到废纸篓。
6. 如需完全卸载，删除 `~/Library/Application Support/ShenView`、
   `~/Library/Caches/ShenView`、`~/Library/Preferences/app.shenview.desktop.plist`、
   `~/Library/Saved Application State/app.shenview.desktop.savedState`，以及 WKWebView 的
   `~/Library/HTTPStorages/app.shenview.desktop*` 和 `~/Library/WebKit/app.shenview.desktop`。
   旧沙盒构建留下的 `~/Library/Application Scripts/app.shenview.desktop` 和
   `~/Library/Containers/app.shenview.desktop` 也应清理。
7. 记录 macOS 版本、硬件、DMG SHA256、渠道、测试文件和结果。

## 维护

DMG 不提交到 Git，发布时作为 GitHub Release 附件上传。发布前确认 `release.json`
的 `sourceDirty` 为 false，渠道和签名信息与附件一致，许可快照与最终 DMG 一致。
构建机时间戳和文件系统元数据会让 DMG 字节不可完全复现；以源码提交、应用逐文件比较和
最终 SHA256 作为交付依据。

在双平台 Release 中，macOS 附件使用 `ShenView-<四段版本>-macos-arm64-` 前缀，DMG 保留原名；
至少附上 DMG、`FIRST-OPEN.txt`、平台 `SHA256SUMS` 和平台 `release.json`。
signed 公证版另附 `channel-templates/homebrew/shenview.rb`。

community-preview 是正式的免费分发渠道，但发布说明必须明确 ad-hoc 签名、未公证、
首次打开需要手动允许，以及源码构建替代方案。Release 草稿同时调用 Windows 和 macOS
构建并上传 community preview DMG；macOS 正式签名/公证包仍需 Developer ID，在干净的
Apple 芯片 Mac 上执行本文入口并手动上传。PR 检查不执行 DMG 打包；测试所需的 Release
应用和原生组件仍会构建。

首次打开文案模板位于 `packaging/macos/community-preview/FIRST-OPEN.txt`；修改后重新打包，
脚本会把渲染结果同时放入 DMG 和产物目录。
