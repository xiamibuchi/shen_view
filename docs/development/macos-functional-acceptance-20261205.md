# macOS 0.2 本机功能验收 · 2026-12-05

本记录覆盖 2026-12-05 的集成测试及截至 2026-12-08 的原生桌面补验。12 项集成测试通过，
原生验收曾发现单进程“新建窗口”可点但无效、压缩包分享显示缓存文件名两处问题；
2026-12-08 已按用户确定的规则修正并在新 Release 复验：单进程隐藏入口并禁用快捷键，
压缩包分享保留原文件名和扩展名。
外设、目录权限恢复及干净设备验收仍未闭环，
[#6](https://github.com/xiamibuchi/shen_view/issues/6)保持待验。本记录不代表 DMG 分发验收。

## 输入与环境

- 产品源码：`6aea8074c40adc542ed4aac6634820fcd9b686d9`，开始验收时工作区干净；
  本轮新增验收测试及说明，未修改产品运行时代码。
- 应用版本：`0.2.0+1`；MacBook Air、Apple M4、32 GB 内存、arm64。
- 系统：macOS 15.8.1（24H32）；Xcode 26.3（17C529）；Flutter 3.47.9 / Dart 3.13.7。
- 屏幕：内置 Color LCD，逻辑分辨率 1710 × 1112、2 倍缩放；ColorSync，
  应用报告 SDR、headroom 1.0、`edr-unavailable`。
- 使用仓库真实格式、RAW、SVG 和照片媒体样本；目录与 CBZ 导航另用测试临时生成的
  中文及空格路径，CBZ 内包含仓库 PNG/JPEG 样本。

原始证据保存在仓库内 Git 忽略目录 `artifacts/acceptance-v0.2.0-local-20261205/`。
其中 `environment.json` 记录环境，`results.json` 记录批量命令、时间及退出码，
各测试有独立日志和 JSON/PNG 证据。首次系统集成测试直接运行，结果保存在
`system-integration.json`，不在批量 `results.json` 中。

## 实际覆盖

| 项目 | 本机结果与边界 |
| --- | --- |
| 文件类型与系统菜单 | 38 种扩展名已注册为候选；集成测试原生文本菜单复制通过。桌面补验 BMP 默认应用选择性更改并恢复，通过原生图片菜单翻页、旋转与翻转；单进程隐藏“新建窗口”且快捷键无效，多进程保留并可创建窗口。 |
| 分享与 Finder 排序回退 | 可查询到 AirDrop 等 8 个分享服务；普通与 CBZ 内图片能打开系统分享面板并取消。CBZ 分享已修正为原文件名及扩展名，原始字节一致，取消后临时副本清理通过；Finder 真实排序未确认。 |
| 文件操作 | 中文、空格及引号路径可请求 Finder 定位、写入文件剪贴板、复制路径、另存副本及移入废纸篓；不存在的文件定位正确报错。原生打开与保存面板均完成实际文件操作。 |
| 普通图片与原生像素 | PNG/JPEG/BMP/TIFF 的尺寸、像素渐变和方向通过；EXIF 8 种方向通过；HEIC/HEIF 像素与系统 `sips` 结果对照通过，解码取消后的队列可恢复。 |
| 看图与阅读 | 实际应用加载、刷新、长图模式及连续滚动通过。普通目录及 CBZ 的前后翻页、主图像素替换和快捷键放大通过。 |
| 主题与窗口尺寸 | 浅色/深色 × 1264 × 800 / 600 × 460 × 普通目录/CBZ，共 8 组通过并导出截图；目视检查未见遮挡或布局异常。另实际验证全屏/无边框组合、置顶开关和最小化恢复；未验证跨显示器窗口恢复。 |
| 相机 RAW | Nikon D2H NEF、Canon 白纸 CR2 经正式显影后显示非空像素；导出解码 PNG 并目视检查。不代表全部相机、曝光或 100% 升级专项验收。 |
| 复杂 SVG | 真实 WKWebView 加载 CSS 变量、内嵌字体、foreignObject、SMIL 和 CSS 动画样本；浏览器截图非空，CSS 变量的红/蓝像素断言通过，切换文档复用会话。未量化动画帧变化或缩放清晰度。 |
| 照片媒体播放 | 10 种动态照片/HEIF 时序样本的步进、首尾跳转、播放、音轨、静音、音频采样输出、暂停恢复及清理通过；静态 JPEG 与单帧 HEIF 不出现播放控件。音频断言不等于人工听音验收。 |
| Vulkan 与 HDR 门控 | 实际应用使用随包 Vulkan 驱动解码 Dolby Vision 样本，浮点像素大于 1；当前 SDR 屏拒绝 HDR 上传及无效帧，安全回退通过。未验 HDR/EDR 实屏亮度。 |
| 打印 | 打印机查询成功，返回 0 台；CBZ 内图片的打印预览与取消通过，未执行物理打印。 |
| Release | 正常产品入口的 macOS Release 构建通过；`codesign --verify --deep --strict` 通过。签名为开发/临时签名，不代表公证或 Gatekeeper 分发验收。 |

Release 位于 `apps/viewer/build/macos/Build/Products/Release/ShenView.app`，
主程序 SHA-256 为 `7eeceeb00430b1d1cfc835132443aa47b600512ab755ae8e8c710ed8c99c6d0b`。
集成测试修改的是 Debug 构建入口，日常使用应打开上述正常 Release，或重新构建普通 Debug。

## 验证入口

本轮运行以下 8 个集成测试文件，最终用例合计 12 项通过、0 失败、0 跳过，
均使用 `flutter test <文件> -d macos --no-pub`：

- `macos_system_integration_test.dart`、`macos_file_operations_test.dart`。
- `native_decode_queue_test.dart`、`viewer_regression_test.dart`。
- `photo_media_playback_test.dart`、`macos_vulkan_runtime_test.dart`、`hdr_display_test.dart`。
- 新增 `macos_viewer_acceptance_test.dart`，覆盖窗口主题组合、复杂 SVG 和相机 RAW。

样本目录和 JSON 输出参数见原始命令记录；集成测试文件位于 `apps/viewer/integration_test/`。
新增测试的复现命令在 `apps/viewer/` 执行：

```sh
flutter test integration_test/macos_viewer_acceptance_test.dart -d macos --no-pub \
  --dart-define=MACOS_ACCEPTANCE_CAPTURES="$PWD/../../artifacts/acceptance-v0.2.0-local-20261205/visual"
```

新增测试的定向静态检查、Dart 格式检查及 diff 检查均通过。
本轮未修改产品实现，没有重复全量 Flutter 单元/Widget 测试及完整检查入口。

## 尚待验收

- Finder 双击及“打开方式”精确交付到仓库版、真实名称/时间/大小正倒序比对；
  当前环境有相同 bundle ID 的日常安装版，不能以候选存在或另一份进程打开成功替代。
- 目录/照片权限的拒绝、重新授权与恢复。
- 真实触控板缩放/平移、AirDrop 接收、物理打印、HDR/EDR 实屏、跨屏、热插拔及休眠恢复。
- macOS 15 最低版本、干净设备、DMG 安装/卸载、正式签名、公证及 Gatekeeper。

初轮证据边界：

本轮 Flutter 启动测试应用时提示 `Failed to foreground app; open returned 1`，
但应用已连接测试服务并完成断言。截图来自实际应用的 Flutter 画布或 WKWebView，
不能证明系统桌面的前台激活、遮挡、标题栏和首次显示行为。第一轮桌面操作工具不可用，
未将程序内部事件注入写成鼠标、触控板或系统面板操作通过。

初轮未修改全局默认应用；后续 BMP 专项变更及恢复见下文。未发送分享文件或创建外部缺陷 Issue。

## 原生桌面补验

用户启用桌面权限后，使用同一份已核对 SHA-256 的正常 Release，通过桌面工具操作。
工具检查辅助功能与屏幕录制权限均为 granted；验证进程的实际路径位于仓库 Release
目录，没有使用 `/Applications/ShenView.app` 中的另一份日常应用。
证据位于同一产物目录的 `desktop/`；测试文件集中在其 `fixtures/` 子目录。

已实际确认：

- 无图片时原生“图片”菜单的翻页、缩放、旋转、翻转项禁用。
- 通过 Cmd+O 打开真实 macOS 文件面板；在前往路径面板选择中文及空格路径 JPEG，
  点击“打开”后主图、文件名、尺寸和状态栏正确。
- 图片加载后原生“下一张”菜单可用，点击后切换到第二张 PNG；原生“顺时针旋转”
  将横向渐变图旋转为纵向显示，图像方向及状态栏随之更新。
- 原生“全屏”进入新的 macOS Space，窗口从 1280 × 800 变为 1710 × 1069。
  无边框与退出全屏操作尚未完成，不将进入全屏单项写成窗口组合验收通过。

后台键盘事件未能提交“前往路径”面板；改在确认用户输入空闲后对该面板使用前台操作，
成功完成选择。另一次前台输入被 `USER_INPUT_ACTIVE` 拒绝，未发送到应用。
这些记录属于工具投递限制，没有作为产品缺陷计入。

全屏后的全桌面截图显示两张系统授权弹窗：神羊看图访问“下载”文件夹，以及
CuaDriver 请求直接访问屏幕和音频。单窗口截图不包含这两个系统弹窗，
此前的窗口操作受它们影响。工具拒绝代替用户回答系统安全/同意弹窗，没有发送点击；
已请求用户在本机处理。待弹窗处理后继续保存、分享、Finder、窗口组合及权限场景。

### 2026-12-08 继续验收

用户确认处理授权后，工具查询未发现剩余 UserNotificationCenter 弹窗。
仓库 HEAD 及 Release 主程序哈希与前轮一致，沿用同一产物目录；验收测试和报告仍为未提交改动。

已补验通过：

- 普通 PNG 的原生保存面板将文件保存为 `验收 副本.png`；与源图逐字节相同，
  当前显示的旋转未写入副本。
- 普通图片的系统分享面板显示原文件名及可用服务，按 Escape 后正常关闭。
- 中文路径 CBZ 可通过原生打开面板加载；压缩包内 JPEG 能打开系统分享面板并取消；
  打印预览显示正确图片及 A4 页面，可取消返回。不代表 AirDrop 或物理打印通过。
- 窗口化无边框隐藏工具栏与底栏；进入全屏后保持无边框，再关闭无边框恢复面板；
  退出全屏恢复原来的 1280 × 800 窗口，当前旋转方向保留。
- 切到多进程后，通过系统“新建窗口”产生独立仓库 Release 进程及窗口，原窗口保留。
  主进程为 38909，新增进程为 63938，实际路径均核对为仓库 Release。
- Finder 的 JPEG“打开方式”候选包含神羊看图。点击候选后，不能从仓库两份窗口确认
  目标 JPEG 已交付；机器还有 `/Applications/ShenView.app` 的存活进程，因此文件交付项保持待验，
  不把候选存在写成正确路由通过。

发现的失败与观察：

1. **单进程下系统“新建窗口”无效。** 设置为单进程且未打开设置页时，菜单可用，
   Cmd+N 与菜单调用均没有新窗口；切到多进程后同一入口能创建新窗口。
   `ViewerPage._newWindow` 在非 multiProcess 时直接返回，与
   [macOS 集成说明](../guide/macos-integration.md)中“显式新建窗口不受单进程复用限制”的承诺冲突。
   这是本轮确认的功能失败，未修改产品实现、未创建外部 Issue。
2. 压缩包内 `01 图片.jpg` 的分享面板显示 `entry-6f0c4de8eac6639c`，暴露缓存文件名。
   已确认显示问题；未实际发送文件，不能据此推断接收端文件名或内容错误。
3. 设置搜索可输入 `acceptance` 并显示无匹配结果。工具在前后台切换时造成编辑焦点和
   原生菜单启用状态变化，后台全选/剪切被拒绝，未把输入投递成功当作完整编辑菜单验收通过。

新证据为 `desktop/08-` 至 `desktop/33-` 的截图；其中 `06-` 仍只是前轮拒绝后的截图。
只读 `read-associations.swift` 通过 LaunchServices 查询 JPEG/PNG/BMP/HEIC 的 all-role
默认应用为 Preview、SVG 为 Chrome、NEF 为日常 ShenView、CBZ 为 Keka，结果保存在
`associations-before.json`。首次按不存在文件查询的空结果已用按类型查询替代。
随后实际执行 BMP 单格式默认应用更改和恢复，详情如下。

后续补验与恢复：

- 在文件关联面板仅选择 `.bmp` 并应用，LaunchServices all-role 默认应用从 Preview
  变为 `app.shenview.desktop`；JPEG、PNG、HEIC、NEF、SVG、CBZ 的记录未改变。
  通过 Finder“显示简介 → 打开方式 → Preview → 全部更改”恢复，
  `associations-restored.json` 与 `associations-before.json` 七种类型记录完全相同。
  这证明选择性修改及恢复，不代表双击精确路由到某个同 bundle ID 副本。
- 明确指定仓库版 URL 交付 JPEG，工具回执为原进程 38909，画面切到 `01 图片.jpg`；
  一次交付 PNG 和 HEIC 后，原进程最终显示最后一张 `03 透明.heic`。
  该结果覆盖 NSWorkspace 外部文件交付，不替代 Finder 双击与副本选择验收。
- 置顶按钮使主窗口层级从 0 变为 3，关闭后回到 0；本轮未跨启动验证置顶记忆。
  系统黄色按钮使窗口离开屏幕列表，指定原 PID/窗口的前台操作恢复后窗口可见且尺寸不变。
  用 Cmd+M 试操作时实际命中产品“水平翻转”绑定，已观察翻转并再次翻回；
  最小化结论来自黄色按钮，不来自该快捷键。
- 将 Finder 列表改为大小排序后，应用“文件夹顺序”的缩略图顺序未证明跟随 Finder；
  未确认该进程的 Finder 自动化授权状态，因此此项保持待确认，不记为完整排序失败或通过。
- 已恢复实例模式（singleProcess）、文件名升序、隐藏缩略图及非置顶；
  与备份按缺失键的产品默认值归一化后，设置无差异。保留此次看图新增的阅读/最近记录，
  没有整体覆盖用户配置。新增验收窗口已关闭，原仓库版窗口保留。

有一次无 URL 的应用定位返回 `/Applications/ShenView.app` 的日常版 PID，
未将它当作仓库版恢复成功；改用精确 PID/窗口操作恢复仓库版，并将日常版重新最小化。
后续窗口证据为 `desktop/34-` 至 `desktop/52-`，包含实际文件交付、置顶及恢复截图。
仅调整报告和忽略目录内的证据脚本，产品及新增集成测试代码未再修改；
执行 `git diff --check`、配置恢复核对和关联恢复核对通过，没有重复构建或全量测试。

## 2026-12-08 菜单与分享修正复验

用户确定单进程隐藏“新建窗口”并禁用快捷键；多进程继续保留。原生菜单按实例模式
生成，查看器对单进程下默认及自定义的新建窗口快捷键返回 ignored，原有启动复用逻辑保留。

压缩包分享持有源文件租约，将原始字节复制到独立临时目录，使用包内图片原文件名及扩展名。
系统完成、取消或失败后删除临时目录并释放源租约；同名分享各用独立目录，本地图片直接分享原文件。
共享缓存文件未重命名或删除，旋转、翻转及缩放不写入分享副本。

验证结果：

- `flutter test test/system_share_service_test.dart test/macos_integration_test.dart test/color_picker_viewer_test.dart`：
  33 项通过、0 失败。覆盖菜单随模式变化、默认及改键后的单进程快捷键禁用、分享文件名与字节、
  完成/取消/失败清理、同名并发隔离、复制失败释放租约、无效名称及本地图片原路径。
- 七个修改文件的定向 `flutter analyze`、`dart format --output=none --set-exit-if-changed`、
  `flutter pub run custom_lint` 及 `git diff --check` 均通过。
- macOS arm64 Release 构建和 `codesign --verify --deep --strict` 通过；新主程序 SHA-256：
  `2e4dee4c2efaa35c9c65f04c3f009b07e356950c13d973414587db63a69bbb4b`。
- 实际运行仓库新 Release：单进程原生文件菜单无“新建窗口”，Cmd+N 不创建进程；
  切到多进程后菜单出现，Cmd+N 创建独立仓库 Release 进程，原窗口保留。
- CBZ 原生分享面板显示“01 图片”，系统按设置隐藏扩展名；实际分享路径为独立临时目录内
  `01 图片.jpg`，逐字节匹配压缩包成员。取消分享、原生 Future 完成后，临时目录已删除。

新证据位于 `artifacts/acceptance-v0.2.0-fixes-20261208/`，包含定向测试/检查/构建日志、
`native-ui-evidence.json`、分享面板截图、`share-files-during.json` 与取消后清理结果。
初次测试缺少一条导入、初次设计检查的子进程 PATH 缺少 Dart，均已修正并重跑通过，原日志保留。
本次为局部菜单和分享修正，未重复全量测试，也未复验 Windows 平台构建或 AirDrop 实际接收；
本页其他待验范围不因这两项修正而变为通过。

## 2026-12-08 剩余项目补验与完整检查

在菜单与分享修正后的当前工作区执行，未修改产品代码。Release 主程序哈希仍为
`2e4dee4c2efaa35c9c65f04c3f009b07e356950c13d973414587db63a69bbb4b`。
本轮证据在 `artifacts/acceptance-v0.2.0-remaining-20261208/`，汇总为 `summary.json`。

### 自动检查

本机没有 PowerShell，按 `tool/check/check.ps1` 的三个检查顺序执行等价命令，
各命令的退出码及时间保存到 `checks.json`，未把失败的完整检查记为通过：

- `flutter pub run custom_lint`：通过。
- `flutter analyze`：通过。
- `flutter test --reporter expanded`：1122 项通过、24 项跳过、1 项失败，退出码 1。
  唯一失败为 `format_rendering_test.dart` 中的 JXL 像素验证：测试进程找到的
  Homebrew ImageMagick 没有 JXL 解码 delegate。

分别用 Homebrew 和 Release 内置 ImageMagick 读取同一个 JXL 样本，前者失败，
后者识别为 4096 × 2160。设置 `SHENVIEW_MAGICK` 指向 Release 内置版本后：

- `test/format_rendering_test.dart`：14 项全部通过，包含原先失败的 JXL。
- `test/native_format_pipeline_test.dart` 与 `test/hdr_rendering_test.dart`：
  14 项全部通过，包含原先因未指定 HDRI 解码器而跳过的两项。

上述是定向补跑，不是重新执行整个测试套件。初次 24 项跳过中，另有 19 项限 Windows，
3 项依赖当前环境未提供的外置 HDR video helper；macOS 原生 Dolby/Vulkan 路径由下面的
集成测试单独验证，不能把两条路径混为同一组通过结果。

对修正后的当前源码重新构建并运行八个 macOS 集成测试文件，12 项通过、0 失败、0 跳过：
`macos_system_integration`、`macos_file_operations`、`native_decode_queue`、
`viewer_regression`、`photo_media_playback`、`macos_vulkan_runtime`、`hdr_display`、
`macos_viewer_acceptance`。命令和退出码在 `integration.json`，单项日志及原生结果另存。
复查本轮生成的 15 张图，包括浅深主题、两种窗口尺寸、目录/CBZ、复杂 SVG 和两种相机 RAW，
汇总图为 `visual-contact-sheet.png`。集成启动仍提示 `Failed to foreground app; open returned 1`，
测试服务连接及断言成功，不将它作为真实前台菜单和物理手势通过的证据。

### 原生窗口重开

在仓库 Release 进程 6243 的设置页启用置顶，确认配置写入且实际窗口层级为 3。
通过原生关闭按钮退出该进程后，精确启动同一仓库 Release，得到新进程 16703：
窗口恢复到 x=57、y=177、1280 × 800，初始化完成后层级恢复为 3，置顶图标选中。
关闭置顶后层级回到 0。进程路径、窗口边界及层级回执在 `window-restore-receipts.json`。
本项补齐跨启动位置、尺寸及置顶恢复，不代表跨屏或休眠恢复已验证。

### 仍未得到通过结论的项目

- **原生编辑菜单完整矩阵（后续已取消，见下节）**：前台输入被工具以 `USER_INPUT_ACTIVE` 拒绝，未发送；
  一次后台输入回执称成功，但目标窗口截图没有对应文字，不能仅凭回执判定输入或菜单成功。
  已确认设置搜索可输入、清除，完整撤销/剪切/复制/粘贴/全选仍需保持前台焦点补验。
  未把工具交付或焦点变化记录成产品缺陷。
- **Finder 精确交付与排序**：同机仍存在同 bundle ID 的日常版、仓库 Release 及测试构建。
  本轮 Finder“打开方式 → 其他…”未得到可确认的仓库目标选择面板；排序切换和刷新没有完成
  名称/时间/大小六种组合的逐项比较，也未证明应用的 Finder 自动化授权状态。
  对生产代码提取的原始 AppleScript 单独编译检查通过；不执行脚本，不以命令行进程的权限
  替代应用权限。初次沙箱内编译无法读取 Finder 脚本字典，沙箱外复测通过。
- **权限拒绝与恢复**：需真实的系统同意/拒绝操作；未替用户回答安全授权弹窗或重置 TCC。
- **硬件与外部环境**：真实触控板、AirDrop 接收端、物理打印、HDR/EDR 实屏、跨屏、
  热插拔及休眠恢复仍未验证。本机打印机枚举为 0，当前只有内置 SDR 屏幕。
- **分发**：macOS 15.0 最低版本、干净设备、DMG、正式签名、公证、Gatekeeper 仍未验证，
  主要归属分发验收 #7。

临时修改的应用排序、置顶和窗口位置/尺寸已核对恢复；Finder fixtures 窗口恢复为原来的
大小倒序。保留验收产生的最近打开/阅读记录，没有整体覆盖用户配置，也未更改默认文件关联。
证据为 `settings-restored.json`。本轮未创建或更新 GitHub Issue，#6 仍保持未关闭。


## 2026-12-08 删除顶部编辑菜单与右键复验

用户确定顶部“编辑”菜单没有使用价值，删除整个菜单及其文字编辑分发代码。
输入框保留标准文本快捷键和右键操作，图片文件操作继续使用应用自身右键菜单。
历史记录中的原生编辑菜单矩阵不再属于 #6 的待验项。

- 四个相关 Dart 文件的格式及定向静态检查、custom_lint、diff 检查通过。
- `macos_integration_test.dart`、`color_picker_viewer_test.dart`、
  `external_open_viewer_test.dart`、`viewer_keyboard_test.dart` 共 62 项 Widget 测试通过。
  覆盖顶部无 Edit 菜单、编辑焦点仍禁用图片动作、右键重开/关闭、子菜单、焦点恢复及快捷键。
- `macos_system_integration_test.dart` 在实际 macOS 测试应用中验证：无 Edit 菜单，
  AppInput 的 Cmd+A 全选，以及右键 Copy/Cut/Paste 的实际文字和系统剪贴板结果，1 项通过。
  测试结束恢复原文本剪贴板。Flutter 的 macOS 默认文本右键菜单不提供 Select All，
  全选按实际行为验证 Cmd+A，没有为满足原验收清单而增加产品菜单。
- `viewer_regression_test.dart` 2 项实机集成测试通过，其中图片右键进入“查看方式 → 长图”，
  随后连续滚动输入可用。
- macOS arm64 Release 构建和 deep/strict 签名校验通过，新主程序 SHA-256：
  `3b22552986eaacd66c537b767d8f45f33fc58deda005bc718929965a7838023c`。
- 运行新 Release 进程 48895，系统 AX 菜单栏只有应用、文件、图片、显示、窗口，
  不包含“编辑”；图片右键面板展开，点击“查看方式”展开子菜单，选中“长图”后生效，
  再恢复“单页”。截图保存在本轮证据目录；旧仓库 Release 进程 16703 已正常关闭。

证据：`artifacts/acceptance-v0.2.0-context-menu-20261208/`。
初次检查缺少鼠标常量导入，随后修正；初次文本右键测试误把 macOS 未提供的 Select All
当作必需菜单项，按实际行为改用 Cmd+A 后重跑通过，失败日志保留。
本次仅移除局部原生菜单，按影响范围执行定向测试、macOS 构建及实机右键检查，
没有重复上一轮的完整测试套件或未受影响的解码验收。


## 2026-12-08 Finder 打开与排序专项（历史记录，排序功能后续移除）

受验版本为上一节的新 Release，进程 48895；本轮开始时窗口为 748 × 754，
保持用户当前尺寸。证据在 `artifacts/acceptance-v0.2.0-finder-20261208/`。
准备四张名称、大小和修改时间均不重复的 PNG，预期六种顺序记录于 `fixtures.json`。

已确认：

- Finder 对 `01 amber.png` 使用“打开方式 → 其他…”，在原生选择面板明确选中仓库
  `apps/viewer/build/macos/Build/Products/Release/ShenView.app`，交付到原进程 48895，
  画面、尺寸和配置中的实际文件路径正确，没有把同名日常版当作受验版本。
- 对独立测试文件 `02 blue.png` 设置文件自身的“始终以此方式打开”，其
  `com.apple.LaunchServices.OpenWith` 属性中的 path 为仓库 Release。先切回 amber，
  再从 Finder 列表实际双击 blue，原仓库进程正确切到 blue。
- 七种全局默认关联在打开验收前后记录一致，没有修改全局 PNG 默认应用。

排序选择应用的“文件夹顺序”，Finder 分别设名称正序与倒序，等待缓存有效期结束并刷新后，
应用仍显示同一目录枚举顺序（jade、amber、blue、cyan）。应用仍可逐张浏览。
随后只读检查系统设置“隐私与安全性 → 自动化 → 神羊看图 → 访达”，确认开关关闭，
因此上述结果记录为未授权时回退，不作为已授权排序功能失败。
授权前两组截图和识别结果保存在 `before-authorization-*`。

已将自动化设置页面打开并展开神羊看图，等待用户手动开启 Finder 权限；未代点开关、
未重置 TCC。剩余六种授权后排序及恢复检查尚未完成，应用临时保留缩略图与文件夹顺序，
待继续验收后恢复本轮 `settings-before.json` 中的设置。


### 用户授权后的最终结果

用户开启 Finder 自动化权限后，截图确认开关开启。刷新、重新打开目录仍没有跟随排序，
随后正常关闭 48895 并精确重启同一 Release 为进程 70532，继续完成六组实机比较。
每组先确认 Finder 实际列表顺序，再切出并重新打开测试目录；两次排序请求间超过
5 秒缓存期限，最后逐个点击四个缩略图，保存实际图片标题截图。没有使用命令行脚本
读取 Finder 顺序来替代应用内读取。

**确认失败：Finder 排序六组均未跟随。** 名称正倒序、修改日期正倒序、大小正倒序
共 0 项通过、6 项失败。六组应用实际顺序始终是：
`04 jade.png → 01 amber.png → 02 blue.png → 03 cyan.png`，与该目录文件系统枚举顺序相同。
授权开关开启、应用已重启且目录匹配，按可复现产品失败记录；根因尚未定位，
不能继续仅归因于缺少授权。权限关闭时浏览回退可用，但重新授权后的排序恢复未通过。

原始 Finder AX 列表、每组四张图片截图、标题文字识别及预期比较分别保存在
`final-receipts.json`、各排序命名 PNG、`*-ocr.json`、`sort-results.json`。
`sort-title-contact-sheet.png` 汇总 24 张标题，人工复查与识别结果一致。

额外尝试 Finder 多选文件批量“打开方式”时，前台输入被 `USER_INPUT_ACTIVE` 拒绝，
未完成批量交付断言；已取消选择面板。早先 NSWorkspace 多文件交付通过的记录仍保留，
不将它冒充本轮 Finder 批量打开通过。

已恢复应用名称升序、隐藏缩略图，与本轮备份的 settings 对象完全相同；删除测试文件自身的
OpenWith 属性，七种全局默认文件关联与开始时一致。用户新授予的 Finder 权限保持开启，
未代替用户撤回。应用返回验收前图片，保留最近打开/阅读记录。窗口尺寸仍为 748 × 754；
本机操作期间观察到窗口位置变化，保留当前用户位置，没有覆盖。证据为 `restoration.json`。
本轮只做实机验收及报告记录，未修改产品代码，没有新增或更新 GitHub Issue。


## 2026-12-08 macOS 仅保留六种本地排序

用户确认 macOS“文件夹顺序”属于已取消功能，本轮移除工具栏、图片右键和设置页入口，
删除设置页 Finder 自动化说明及指南中的跟随 Finder 排序要求。保留名称、大小、修改时间
的六种本地排序，Windows 的文件夹顺序行为不变。旧 macOS 配置的 `fileSystem` 在读取时
回退为名称升序，传入初始设置及后续应用设置也执行同样归一化。

上一节 Finder 排序不跟随属于已取消功能的历史观察，不再作为 #6 或 v0.2 的修复目标、
验收条件或阻塞项；Finder 文件打开和双击的通过结果继续有效。

验证：

- 七个相关 Dart 文件定向 `flutter analyze`、格式检查、custom_lint 和 diff 检查通过。
- `viewer_settings_test.dart`、`settings_page_test.dart`、`folder_index_service_test.dart`、
  `viewer_controller_test.dart`、`viewer_keyboard_test.dart`：96 项通过。
- `macos_local_sort_test.dart`：1 项实机集成验收通过。使用名称、大小、修改时间互不重复的
  四张图片，逐项选择六种本地排序并断言实际图片列表顺序；工具栏及图片右键均不出现
  “文件夹顺序”，旧初始设置回退为名称升序。设置页回归另验证六个选项及旧值显示。
- 实际渲染图 `local-sort-menu.png` 已检查，六项文字完整，无已删除入口。
- macOS arm64 Release 构建、deep/strict 签名校验通过，主程序 SHA-256：
  `7ef3c9019bbc4b85d4a241cc9376f01525c57bf0be106807d271cec1a34faa24`。

证据位于 `artifacts/acceptance-v0.2.0-local-sorting-20261208/`。
本轮按局部选项过滤和设置兼容影响选择定向测试及原生构建，没有重复完整测试套件；
Windows 未构建，保留其选项和设置的行为由平台分支回归覆盖。未改动系统 Finder 授权。
