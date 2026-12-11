# 分支、检查与版本发布

main 保存已交付基线，release/<major.minor.patch> 承接一个 Milestone 的开发。
当前版本使用 release/0.2.0，不另设 develop。main 与 release/* 都要求通过 PR 合并。

## 日常开发

1. 从目标 release 分支创建 feat/、fix/、build/、ci/ 等工作分支。
2. PR 指向该 release 分支，标题使用 Conventional Commits；普通提交也遵循现有格式。
3. PR checks 通过、讨论解决后通常 squash merge，合并标题使用 PR 标题。
   版本已合入 main、但尚未公开时，后续工作分支先合并 main；该工作 PR 使用 merge commit 保留同步历史，避免下一次发布 PR 落后于 main。
4. 版本验收完成后，从 release 分支向 main 创建发布 PR，使用 merge commit 合并。
5. 发布完成后，从最新 main 创建下一版本分支，在工作分支中修改 pubspec.yaml，再通过 PR 合入。

紧急修复从 main 创建 release/补丁版本，再创建 fix 工作分支；经 PR 修复和发布后，
通过另一个 PR 将修复移入正在开发的版本。可 cherry-pick 修复提交，但不得直接推送受保护分支。
修改版本文件属于 PR 内容，不在发布工作流中提交版本号。未发布版本的剩余任务继续留在其 Milestone。

## 合并门禁

GitHub ruleset 对 main 与 release/* 强制 PR、PR checks 与 PR policy 成功、目标分支最新、讨论已解决，
禁止强推和删除；没有日常 bypass。个人维护暂不要求其他人批准，不等于允许跳过 CI。
可使用更新分支按钮同步 base；不要依赖本地 hook 替代服务端规则。
受保护分支规则模板位于 .github/rulesets/protected-branches.json；需由有权限的维护者应用到仓库，
提交 JSON 本身不会自动启用规则。必需检查名必须与实际 Actions job 的 PR checks、PR policy 一致。

规则启用前先运行首个 PR，确认检查名称和 runner 可用；将 GitHub Actions 设为该检查的预期提供方。
不要求线性历史，因为版本 PR 使用 merge commit。版本分支不自动删除，工作分支合并后可手动清理。

## PR 检查与构建产物

Pull request checks 对 main、release/* 的 PR 始终启动，在内部按整个 PR 的差异选择任务。
README.md、docs/ 下普通 Markdown 说明不运行平台构建；macOS、Windows 专属工程和明确列出的
平台脚本只运行对应平台。共享 Dart、原生代码、依赖、CI 配置、空差异和未识别路径执行完整检查。
混合改动合并所需任务，删除与重命名检查旧、新路径，避免源文件移入 docs 后漏检。

- PR policy 检查标题、目标版本和 Windows 可表示的版本范围。main 只接受同仓库的匹配版本分支。
- PR policy 独立执行，修改标题或正文只重跑规则检查，不取消或重跑 Windows 构建。
- Ubuntu 的 Plan checks 验证提交检查工具、Git hook 和 PR 新增的普通提交。
  校验脚本、hook、换行规则或工作流变化时，在已有 Windows/macOS 任务追加兼容回归，
  不为普通业务 PR 单独启动三个提交格式任务。
- Windows 构建先下载 LFS 样本，使用锁定 Flutter，生成本地化与许可排除表并检查漂移。
- 检查本 PR 修改的 Dart 文件格式；custom_lint、analyze、Flutter 测试仍覆盖整个工程。
- Quick checks 在 Ubuntu 执行格式、生成文件、custom_lint 和 analyze。
  Common tests 在另一台 Ubuntu runner 执行公共单元和 Widget 测试，不构建桌面应用；两者并行。
  两类检查和 Windows、macOS 有各自独立的计划开关；纯平台原生修改不占用公共检查任务。
  计划需要 Quick 时，平台验收等其成功后启动；不需要时允许 Quick 按计划跳过。
  平台验收不等待 Common tests，PR checks 最终要求两者及所需平台全部通过。
  平台验收用 `!cancelled()` 处理可选依赖跳过，推送新提交时允许取消旧作业；
  作业级 `always()` 仅保留在汇总检查，避免旧验收阻塞新的并发运行。
  Windows/macOS 各保留一个平台验收 job，PR 只运行与改动文件直接关联的测试。
  Dart 源码按 import 选择直接覆盖它的平台测试，测试样本按引用选择测试，集成测试只跑改动文件。
  原生、构建、打包和 CI 改动只执行对应组件检查；发布工作流不传选择性参数，仍运行完整检查。
- 测试以库级 `@Tags` 分组：无标签为公共测试，`platform` 为路径、文件锁、进程、目录监听等
  平台行为，`native` 为依赖真实解码器的测试。混合文件保守放在平台组，保留其中的公共断言。
  `windows` 标记当前仅 Windows 随包提供的 HDR video worker 测试；macOS 的 Dolby Vision
  CLI 解码和包内 Vulkan 初始化仍由原有解码与实机用例验证。
  `tool/check/flutter_tests.py` 从标签选择实际测试文件，公共组与平台组互斥并覆盖当前主机的全集。
  PR 使用 `tool/check/affected_ci.py` 选择直接受影响的平台测试和组件检查，
  完整平台组同时选 `platform` 和 `native`。公共组不允许跳过；
  完整平台验收使用 `--require-native`，真实解码用例缺组件而跳过会失败。
  macOS 安装 sevenzip 以实际运行固实包编码样本，避免整组因缺编码器而跳过。
  每次测试保留 JSONL 和通过/失败/跳过摘要，普通平台专属跳过仍逐项记录。
- 需要候选 SDK 时，HDR 依赖和 FFmpeg 在两个独立 Windows job 构建，均成功后才启动应用构建与验包。
  普通 PR 复用已发布 SDK，下载后的 SDK、编译后的 helpers、FFmpeg 运行组件和链接输入均有缓存。
  同一运行的原生产物通过 artifact 传递，接收端核对当前源码、工具链、文件哈希和必要许可；
  不匹配直接失败，不以接收端临时重编掩盖传递错误。PR 与发布构建使用相同流程。
- 构建 Release 与随包解码器，明确指定测试用 ImageMagick，避免关键用例因缺依赖跳过。
- 完整测试前单独解码 Dolby Vision 样本；原生失败日志保留 Vulkan 与解码阶段错误。
- 执行原生队列测试，生成 unsigned Windows x64 portable ZIP，解压后检查版本、哈希、
  许可、便携标记和空用户目录，并在仅系统 PATH 下运行随包解码样本。
- macOS 使用 macos-15（arm64）、Flutter 3.47.9 和 Xcode 构建 arm64 Release。Homebrew 提供构建依赖，
  FFmpeg/FFprobe 从锁定源码编译；构建记录保存 Xcode、CMake 和 Homebrew 包版本。
  使用包内 FFmpeg、FFprobe、ImageMagick、resvg 执行平台/真实解码测试和照片媒体、查看器实机集成测试。
- macOS PR 检查运行测试，不生成 DMG；测试所需的 Release 应用和原生组件仍会构建。
  Release 草稿调用同一工作流并设置 `package-dmg=true`，
  生成 community-preview DMG，挂载复核签名、最低系统版本、arm64 架构、组件清单、许可和
  FIRST-OPEN.txt；DMG、FIRST-OPEN.txt 和校验记录随 Release 草稿上传，完整回执保留在
  CI artifact。
- PR checks 始终汇总 Quick、Common tests、Windows 和 macOS，所需任务失败、取消或意外跳过
  均不能合并；仅允许计划明确不需要的任务跳过。
  缺少计划输出也会失败，hook 兼容回归必须同时覆盖 Windows 和 macOS。
- Windows 构建各阶段耗时写入 Actions 摘要和 artifacts/ci/windows-timings.jsonl。

Windows runner 使用 windows-2025；Flutter 和 Actions 固定版本/提交，第三方构建输入按锁文件校验。
MSYS2 安装前更新软件包数据库与基础工具；GCC、Mesa 和托管 runner 工具随供应方更新，
实际包版本记录在诊断 artifact 的 msys-packages.txt；目前不承诺字节级可重复构建。
云端通过 MSYS2 Mesa Lavapipe 执行 Vulkan 解码测试，设置 SHENVIEW_ALLOW_SOFTWARE_VULKAN=1
显式允许软件设备；FFmpeg 对照测试也使用同一设备。Mesa 仅为 CI 依赖，不随便携包分发。
管理员进程会忽略 Vulkan 的驱动环境变量，因此 CI 在临时 runner 的注册表登记软件驱动，
构建前检查实例创建和设备枚举，结束后移除登记；不修改开发者本机注册表。
这覆盖解码计算与取消/重建逻辑，真实显卡性能、HDR 显示及驱动兼容仍需实机验收。
含非 ASCII 文本的 PowerShell 脚本使用 UTF-8 BOM，CI 另用 Windows PowerShell 5.1 解析检查。
下载缓存之外，复用 HDR/RAW/AVIF helper 及 FFmpeg 运行组件、链接输入和 SDK。缓存键包括对应源码、
依赖锁、补丁、构建脚本、编译器、CMake/SDK 和 runner 镜像版本；每次使用前校验文件清单、
SHA256 与必要许可证，缺失或损坏则重建。不跨 runner 复制 Flutter、CMake 和 FFmpeg 的整个构建树。
runner 镜像版本用于隔离 Actions 缓存；跨 job 的产物身份由实际源码、配置及工具链决定。
同一次运行可能分配不同镜像版本，不能仅因镜像编号不同拒绝工具链一致的产物。
构建及完整性校验成功后即保存原生和下载缓存，后续测试失败仍会拦截合并，但不会丢弃已验证的构建缓存。
FFmpeg 下载设单次 90 秒超时、最多三次尝试；临时文件通过 SHA256 校验后才移入下载缓存。
Windows 的 AVIF 与 HDR helper 统一使用 build/hdr-codecs，构建、测试和打包不再分别编译 AVIF。
本地 HDR 依赖和工具链一致、现有输出校验通过时保留 CMake 构建树；只改 helper 源码走增量构建。
依赖、编译配置或工具链变化，以及输出损坏、构建状态缺失时仍清理重建；不上传整个 CMake 构建树。
并行与增量构建的测量方法见 [原生构建耗时对照](native-build-performance.md)。
FFmpeg helper 源码变化仅重编 helper，底层库复用已校验的 SDK；依赖或工具链变化完整重建。
macOS 按组件缓存 HDR helpers、归档 helper 和 FFmpeg 安装产物，恢复后校验输入身份、
完整文件清单、SHA256、符号链接与许可，再由正常构建入口决定是否跳过编译。
身份包括工作目录、arm64/macOS 目标、Xcode、SDK、Clang、CMake、Homebrew 包版本、源码和构建脚本；
工作目录参与身份是因为安装产物可能包含绝对库路径。输出不完整或输入变化时重新构建。
macOS 另用 ccache 缓存 C/C++ 编译中间结果，按工具链隔离并保留跨提交复用；CMake launcher
和 FFmpeg 共用此缓存。编译缓存可在后续构建或测试失败时保存，但不能代替产物与真实解码验证。
PR 缓存受 GitHub 分支作用域限制，不作为其他 PR 的公共依赖来源。损坏的远端缓存应在
Actions 中删除；本次运行仍从源码重建。缓存不是源码或发布渠道。
PR 代码在无发布密钥、contents: read 的托管 runner 执行，不使用 pull_request_target 构建 PR。
fork 首次工作流可能需要 GitHub 的运行批准。

每个 PR 的 Windows 便携包和 macOS 应用 ZIP artifact 名含 PR 编号和 run ID，保留 14 天。
它们是测试包，不代表发布通过。诊断 artifact 另含日志、源码 SHA、工具链版本，
便于复现云端原生错误。

本地入口：

~~~powershell
powershell -ExecutionPolicy Bypass -File tool/ci/windows.ps1
powershell -ExecutionPolicy Bypass -File tool/release/package_windows_portable.ps1
~~~

Release 草稿会自动执行 macOS 打包；本地复验从仓库根目录运行 `bash tool/ci/package_macos.sh`，
产物位于 `artifacts/releases/<版本.构建号>/macos-arm64/community-preview/`，包含 DMG、
`FIRST-OPEN.txt` 和校验记录；本地完整入口为 `bash tool/release/package_macos.sh`，
签名与公证条件见 [macOS 分发](../release/macos-distribution.md)。

独立便携入口复用完整打包脚本的载荷准备逻辑，但不生成 Inno、MSIX 或渠道清单，
不需要安装器编译器、MSIX 工具或证书。首次执行仍需要开发入门列出的构建工具。
输出位于 artifacts/releases/<Windows四段版本>/windows-x64/portable-ci/。
支持 -PayloadDirectory 复用已验证的干净载荷；此时不能声称重新构建了应用。

windows.ps1 默认执行完整流程，也可用 -Phase Prepare/Build/Test/Package 分段复验。
Test 默认包含完整静态测试、原生检查和烟测；-StaticChecked 仅用于已有独立静态检查门禁的
PR 工作流，-AffectedPlan 按改动关联的测试和组件执行验证。

## Release 草稿

release 分支的发布 PR 合入 main 后，Draft Windows and macOS release 对 merge_commit_sha
重新执行同一套检查和打包。它不复用 PR artifact，也不因关闭未合并的 PR 而发包。
创建草稿的 job 才有 contents: write，检查构建 job 保持只读权限。

草稿固定目标 SHA，同时附 Windows 便携 ZIP 和 macOS community preview DMG。Windows 侧包括
SHA256SUMS.txt、release.json、许可快照、SOURCES.json 和索引校验文件；macOS 侧包括
FIRST-OPEN.txt、带平台前缀的 SHA256SUMS/release.json、签名与 DMG 校验记录。
Windows 包标记为 unsigned preview，macOS 包标记为 ad-hoc 社区预览。
ShenView 源码链接准确提交，SDK 与第三方源码复用本仓库已公开的固定源码 Release。
发布流程下载并核对远程源码哈希、归档及版本对应关系，上传前再核对源码提交和远程附件摘要，不重复上传大源码包。
不自动公开、不自动将构建号提交回仓库，不借助工作流创建的 tag 触发第二个工作流。
同一 SHA 的草稿可重跑更新；未打 Tag 的草稿可推进到当前 main 的后续合并提交，必须由 GitHub 比较确认祖先关系。
已有公开 Release、冲突 Tag、无关提交或非当前 main 的候选均拒绝覆盖。更新后清理旧方案的生成附件，保留维护者额外附件和说明。
若发布失败，重跑原始工作流；更改已合并代码仍必须通过新的版本 PR。

公开前需人工完成发布说明、最终便携包/干净环境及第三方许可与对应源码链接核对；HDR 实屏依照当前验收范围保持待验并披露实验状态。
GitHub 自动源码 ZIP 和便携 ZIP 均不能替代完整第三方源码交付；独立 sources job 仅在发布构建后
收集并验证固定源码归档，不加入每次 PR 的下载。缺失、损坏、失效链接或不匹配包哈希的索引会阻止创建草稿。
下载和未签名发布说明见[源码与下载](../release/source-delivery.md)。
验收未完成时保留草稿；Windows 签名安装器/MSIX 和 macOS 签名公证发行版不在自动草稿范围，
macOS community preview 随草稿上传。
首次将流水线合入版本分支不会创建 Release，只有其后向 main 合并发布 PR 才触发。

## 版本

唯一版本来源为 apps/viewer/pubspec.yaml 的 major.minor.patch+build；各字段为 0–65535，
Git tag 使用 vmajor.minor.patch，Windows 文件版本使用 major.minor.patch.build。
当前脚本不接受 rc 等预发布后缀；预览属性通过 Release prerelease 标记表达。

| 变更 | 处理 |
| --- | --- |
| 新功能/下一阶段交付 | 通常提升 minor，如 0.1.0 → 0.2.0 |
| 已发布版本 bugfix | 提升 patch，如 0.1.0 → 0.1.1 |
| 依赖、构建、打包修复，需要重新发给用户 | 提升 patch，不能覆盖原版本附件 |
| 仅 CI/文档维护、不重新发包 | 不强制提升产品版本 |
| 同一尚未发布目标的候选包 | 可提升 build，记录 SHA，artifact 名区分每轮构建 |

build 不参与 SemVer 优先级，不能只增加它来表达已发布版本的用户修复。
提交类型不直接决定版本提升；在 PR 中明确是否发包和影响范围。每个公开版本和 tag 只使用一次。

依据：[GitHub rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)、
[合并事件](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows)、
[SemVer](https://semver.org/)。
