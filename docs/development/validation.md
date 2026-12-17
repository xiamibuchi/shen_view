# 验证入口与验收边界

仓库级 PowerShell 入口从仓库根调用；Flutter/Dart 命令及 test/、testdata/ 路径
以 apps/viewer/ 为工作目录。以下原生 CMake 命令从仓库根执行。日常修改按 [AGENTS.md](../../AGENTS.md) 选择最小充分验证，
完整发布再覆盖全部检查及对应平台专项。测试缺少原生 helper 而跳过时，不能计为实际解码通过。

## 完整检查

先按 [开发环境](getting-started.md) 准备原生组件，再运行：

~~~powershell
powershell -ExecutionPolicy Bypass -File tool/check/check.ps1
~~~

脚本依次执行 custom_lint、analyze 和单元/Widget 测试，全部通过才返回 0。
CI 可通过 -Mode Static 或 -Mode Test 分别执行静态检查或完整测试；不传参数仍运行全部。
原生构建、集成和实屏效果另验，Windows 总流程见 [真机回归](windows-regression.md)。

## CI 测试分组

公共测试在 Ubuntu 执行；平台行为与真实解码在 Windows/macOS 各自的验收 job 中执行。
`apps/viewer/dart_test.yaml` 声明标签，测试文件以库级注解选择分组：

~~~dart
@Tags(['native'])
library;
~~~

无标签的测试属于公共组；真实解码标为 `native`，文件锁、目录监听、平台路径和进程行为标为
`platform`。使用 mock 并显式注入目标平台的逻辑测试仍可放公共组。
混合文件先按依赖最强的用例归组，不能仅为迁移而删除真实解码断言。
新增依赖原生工具或条件跳过的测试必须声明分组，选择脚本会拒绝未归类的可选依赖。
真实 ZIP/TAR 阅读也会启动归档 helper，不能因测试用 Dart 构造压缩包就归入公共组；
通过 ViewerController 间接打开压缩包的用例同样属于原生组。仅编码样本或 mock 失败不需要 helper。
WebView 插件的 mock 不会覆盖 `dart:io Platform`；依赖宿主桌面路由的 SVG 生命周期测试
仍在平台组运行，显式注入 browserBuilder 的路由逻辑测试可以在公共组执行。

在仓库根目录执行，依赖与生成文件需先准备好：

~~~sh
python3 tool/check/flutter_tests.py --group common
python3 tool/check/flutter_tests.py --group platform --require-native
python3 tool/check/flutter_tests.py --files test/image_resource_service_test.dart
~~~

可用 `--flutter <SDK中的flutter路径>` 指定 SDK，`--inventory` 查看将运行的文件。
默认 `--group all` 运行当前主机上的完整集合；`platform` 同时包含平台行为和真实解码，
`--files` 只运行列出的测试文件。`windows` 用于仅 Windows 随包提供的 GPU worker，
不把 macOS 的 Metal/Vulkan 验证移出平台验收。公共组与平台组不会重复选中文件。
本地不带 `--require-native` 时保留可选工具缺失的跳过行为；公共组始终不允许跳过。
完整平台验收对真实解码强制执行，缺少 ImageMagick、RAW/AVIF/HEIF helper、FFmpeg、resvg
或测试编码器不能得到成功结论。PR 通过 `affected_ci.py` 选择直接 import 改动源码的测试、
引用改动样本的测试和改动的集成测试；原生、构建、打包及 CI 服务也按组件选择。
完整发布仍运行全部测试和平台验包。

查看某个 PR 在指定平台会选择的测试：

~~~sh
python3 tool/check/affected_ci.py --base origin/release/0.4.0 --head HEAD --platform macos
~~~

报告默认写入 `artifacts/ci/flutter-<分组>.jsonl` 和对应 `.summary.json`，
包括实际通过、失败与跳过用例；报告缺失、运行未结束或选中零用例均会失败。
失败用例的名称、错误和堆栈也写入摘要；GitHub Actions 直接输出检查注释，
原始日志存储暂时不可达时仍能从 PR 检查看到前十个失败用例的具体原因。

分组方式参考 [Dart test 标签](https://pub.dev/packages/test#tagging-tests)、
[Flutter 测试分层](https://docs.flutter.dev/testing/overview)。跨 job 产物使用
[artifact](https://docs.github.com/en/actions/tutorials/store-and-share-data)，
[缓存](https://docs.github.com/en/actions/concepts/workflows-and-actions/dependency-caching)仅用于加速；
公共检查与平台验收通过 `PR checks` 集中汇总，必需任务取消不会按成功处理。

## 专项入口

| 领域 | 测试或工具 |
| --- | --- |
| 归档条目与固实包 | test/archive_session_test.dart、test/solid_archive_batch_test.dart、test/archive_disk_batch_test.dart、test/comic_archive_formats_test.dart |
| 归档画布与导航 | test/archive_viewer_integration_test.dart、test/archive_navigation_test.dart |
| 调度和预算 | test/decode_scheduler_test.dart、test/image_resource_budget_test.dart、test/image_resource_cancellation_test.dart |
| 缩略图 | test/thumbnail_prefetch_service_test.dart、test/thumbnail_prefetch_settings_test.dart、test/resource_image_recovery_test.dart |
| 平台解码 | test/platform_image_decoder_test.dart、integration_test/native_decode_queue_test.dart |
| RAW | test/raw_preview_test.dart、test/raw_developer_test.dart、integration_test/raw_display_test.dart、integration_test/raw_actual_size_test.dart |
| HDR | test/hdr_rendering_test.dart、test/hdr_display_policy_test.dart、integration_test/hdr_display_test.dart、integration_test/hdr_type_settings_test.dart |
| SVG | test/svg_routing_test.dart、test/svg_widget_routing_test.dart、test/svg_fallback_test.dart、integration_test/svg_browser_test.dart |
| 配置与多进程 | test/config_resilience_test.dart、test/windows_persistence_concurrency_test.dart、test/app_instance_coordinator_test.dart |
| 界面与 IME | test/style_review_test.dart、test/settings_page_test.dart、integration_test/settings_ime_test.dart |
| macOS 系统集成 | test/macos_integration_test.dart、test/system_share_service_test.dart、integration_test/macos_system_integration_test.dart、integration_test/macos_vulkan_runtime_test.dart |
| macOS 看图功能验收 | integration_test/macos_viewer_acceptance_test.dart：真实应用的主题/窗口尺寸、目录/CBZ 翻页与缩放、WKWebView 复杂 SVG、相机 RAW；[本机验收记录](macos-functional-acceptance-20261205.md) |
| macOS 菜单与工具栏验收 | integration_test/macos_menu_acceptance_test.dart：真实应用的原生菜单、工具栏、全屏、打印和窄窗口溢出；CI 中跳过 |
| macOS DMG 安装/卸载 | tool/check/macos_dmg_smoke.sh；[本机干净应用状态验收](macos-clean-install-acceptance-20261210.md) |
| 设置生效 | test/borderless_viewer_test.dart、test/animation_viewer_test.dart；integration_test/macos_settings_acceptance_test.dart 手动验证原生置顶、语言/主题、排序、文件监听和配置重载；[设置核对记录](settings-audit-20261209.md) |

macOS 文档类型声明与支持格式保持一致，修改格式清单后在 `apps/viewer/` 执行
`dart run tool/macos_document_types.dart`，提交更新后的 Info.plist。测试会检查生成内容。
系统菜单、文件关联、分享与本地排序的行为和实机边界见
[macOS 系统集成](../guide/macos-integration.md)。

在 macOS 上运行原生系统集成测试：

~~~sh
flutter test integration_test/macos_system_integration_test.dart -d macos --dart-define=NATIVE_DECODER_FIXTURES="$(pwd)/testdata/formats"
~~~

该测试查询候选与分享服务并验证输入框右键菜单，不修改默认应用或发送文件。
集成测试会用测试入口构建应用；供日常体验前需重新执行 `flutter build macos --debug`。
`macos_file_operations_test.dart` 依赖 Finder、剪贴板和打印机枚举，CI 中按 `CI=true`
跳过；需在已登录桌面手动运行。
`macos_system_integration_test.dart` 依赖 LaunchServices 文件关联、共享服务和桌面文本菜单，
同样只在登录桌面会话中运行。
`macos_menu_acceptance_test.dart` 依赖原生菜单、全屏和打印，要求已登录桌面会话，CI 中跳过。
DMG 打包后运行 `bash tool/check/macos_dmg_smoke.sh`；community-preview 会校验
`FIRST-OPEN.txt`，加 `--launch` 需要已登录的桌面会话。

完整 Windows 集成测试从仓库根运行 tool/check/windows_integration.ps1。
入口会传入真实样本目录，并使用下方原生测试构建出的 RAW 追踪代理；需先准备 HDR helper。
单元测试和集成构建顺序执行，避免运行中的 helper 占用链接输出。

### 路径、异步清理与播放状态

路径拼接和本地路径比较使用已有的 [path](https://pub.dev/packages/path)：
`join` 构造平台路径，`equals` 比较文件位置；不将归档资源 ID 一律当作本地路径。
首图测试还应覆盖含 `.` 的打开路径，确认规范化后仍能复用同一资源版本。

Widget 测试应先卸载页面，再等待实际 I/O 和缓存维护完成，最后删除测试目录。
`test/support/viewer_test_workspace.dart` 跟踪配置读写并驱动测试帧直到清理结束；
取消可选读取的结果不等于关闭底层文件。归档缓存操作的 Future 必须在维护锁关闭后完成，
失败路径也应释放锁并允许下一项操作继续。

社区工具的适用范围：

- [test_descriptor](https://pub.dev/packages/test_descriptor) 用于声明目录结构与自动清理 sandbox；
  其清理仍是 `Directory.delete`，不会结束应用自己的后台任务。
- [file](https://pub.dev/packages/file) 的 `MemoryFileSystem` 适合可注入文件系统的纯逻辑测试；
  原生解码、文件锁与实际系统路径仍须使用真实文件。
- [async](https://pub.dev/packages/async) 的 `CancelableOperation` 需要显式 `onCancel` 释放底层资源；
  将一个 Future 包装成可取消操作不能自动关闭文件或终止进程。

因此上述清理测试复用 Dart Future 与现有服务，不增加依赖。文件占用持续存在应让测试失败，
不通过忽略删除错误、整组重试或固定延长等待掩盖。

播放控制器测试可以直接验证 `setSuspended`；完整页面回归通过窗口生命周期回调触发暂停与恢复，
使页面和控制器的状态一致。保留暂停位置不变、恢复继续播放和音频队列清空的断言。
`photo_media_playback_test.dart` 的音频播放验收需要真实音频输出设备，CI 中按
`CI=true` 跳过；静态图和单帧 HEIF 的播放条检查仍会运行。

最近打开页面的主题/尺寸矩阵只重复布局与悬停检查，搜索、移除和清空独立验证一次。
设置页的实例选择行为独立验证一次，主题/尺寸布局由分类页矩阵覆盖；不重复执行排序控件
没有选中语义的状态组合。最近打开、设置、许可和 SVG 测试默认不导出未参与断言的 PNG，
需要人工看图时设置 `SHENVIEW_CAPTURE_TESTS=1`；已有设置页专项截图环境变量仍可使用。
这些页面测试关闭与断言无关的系统目录监听；真实目录变化仍由
`test/folder_change_watch_test.dart` 和 `test/folder_change_watcher_test.dart` 验证。
最近打开页面的截图位于 `artifacts/recent-open/` 及 `artifacts/style-followup/`。

原生队列 C++ 测试复用生产队列：

~~~powershell
cmake -S native/tests -B build/native-tests -A x64
cmake --build build/native-tests --config Release
./build/native-tests/Release/native_decode_queue_test.exe
~~~

Windows 平台通道和 SVG 实测需要明确的样本目录：

~~~powershell
$fixtures = (Resolve-Path testdata/formats).Path
flutter test integration_test/native_decode_queue_test.dart -d windows --dart-define=NATIVE_DECODER_FIXTURES=$fixtures
$svgFixtures = (Resolve-Path testdata/svg).Path
$svgOutput = Join-Path (Get-Location).Path '../../artifacts/svg-routing/native'
flutter test integration_test/svg_browser_test.dart -d windows --dart-define=SVG_FIXTURES=$svgFixtures --dart-define=SVG_ARTIFACTS=$svgOutput
~~~

Windows 的 flutter_inappwebview_windows 0.6.0 将线程 dispatcher 和合成器保留到 DLL 卸载。
[构建补丁](../../native/svg_codec/webview_windows_lifetime.cmake)生成私有源码，
由 runner 在销毁引擎前释放 WebView 并排空 dispatcher，避免转发后退出或关窗时访问已释放资源。
它不修改 Pub 缓存；升级插件时必须核对补丁锚点及生命周期，并复跑 SVG 集成测试和
tool/check/windows_instance_smoke.ps1 的启动、转发、正常退出及强退重启检查。
上游覆盖相同清理流程后移除补丁及 runner 的调用。

Windows ImageMagick 的动态 coder 依赖随包目录中的 DLL，解码子进程必须将自身目录
放在 PATH 首位。tool/check/windows_codec_layout.ps1 用随包目录和 System32 检查
实际 PNG 导出；发行验收另在未安装 ImageMagick 和开发工具的干净虚拟机运行，
避免系统安装的库和注册表配置掩盖问题。版本信息或图片尺寸读取成功不能代替像素验证。

RAW 100% 专项另需 RAW_TRACE_HELPER 和 RAW_TRACE_LOG，代理逐字节转发实际 LibRaw 输出并记录调用，
缺少追踪 helper 的测试会跳过。测试视图模拟四档 DPI，不能写成四种物理屏幕验收。
RAW 的曝光与原尺寸断言以测试为准。

## HDR 专项

准备原生 helper 后，按改动范围选择运行：

~~~powershell
flutter test test/hdr_rendering_test.dart test/hdr_color_profile_test.dart test/gain_map_sdr_test.dart
flutter test integration_test/hdr_display_test.dart -d windows
flutter test integration_test/gain_map_display_test.dart -d windows
flutter test integration_test/hdr_type_settings_test.dart -d windows
dart run tool/verify_hdr_avif.dart
~~~

macOS 对应显示测试使用 -d macos，并另验 EDR 与窗口行为。
原生集成检查 FP16 回读、屏幕门控、释放和 SDR 底图一致性；SDR 设备上的 Debug 探针
只验证表面创建，不能报告 HDR 屏幕可用。
样本生成、已知亮度、PQ/HLG 独立解码比较与合成 Gain Map 的适用范围见
[HDR 样本](../../apps/viewer/testdata/formats/HDR.md)，显示机制见 [HDR 显示](../architecture/hdr-rendering.md)。

## 视觉复核

在 apps/viewer/ 中运行浅色、深色并排主题预览：

~~~powershell
flutter run -d windows --dart-define=SHENVIEW_THEME_DEMO=true
~~~

macOS 使用 `-d macos`。Release 也支持 `ShenView.exe --theme-demo`。
预览只用于视觉评审，真实文件索引、解码、窗口与打印以查看器为准。

设置以下变量可重新导出相关 Widget 测试截图：

| 测试 | 输出目录变量 |
| --- | --- |
| style_review_test.dart | STYLE_CAPTURE_DIR |
| settings_page_test.dart | SETTINGS_CAPTURE_DIR |
| shared_viewer_components_test.dart | SHARED_UI_CAPTURE_DIR |
| app_notification_test.dart | NOTIFICATION_CAPTURE_DIR |
| color_picker_viewer_test.dart | COLOR_PICKER_CAPTURE_DIR |
| image_histogram_test.dart | HISTOGRAM_CAPTURE_DIR |
| archive_viewer_integration_test.dart | ARCHIVE_VIEWER_CAPTURE_DIR |

实际查看深浅主题、宽窄布局、文字缩放和加载/空/错误/成功状态，检查正文对齐、
最小间距、按钮尺寸、遮挡、截断、焦点与按下组合。原生最小窗口为 600 × 460，
Widget 测试中的 440 px 等尺寸属于额外布局压力测试。

## 探针与性能

macOS 应用级启动与首图测量见 [启动测量](macos-startup-measurement.md)。
该入口使用带可选标记的 Release、引擎帧编号和原生资源快照；与下面的后端探针分开统计。

工具包括 format_probe.dart、performance_probe.dart、folder_scan_probe.dart、
directory_navigation_probe.dart、archive_performance_probe.dart、archive_solid_probe.dart 和 decode_worker_probe.dart。
它们测量各自的后端或合成负载，不能直接替代真实查看器的首帧、翻页 P50/P95、CPU/RSS 和 GPU 测量。

归档冷暖缓存、普通与固实包分别统计；模拟数据不代表真实漫画吞吐。
原生 HDR 的 FP16 回读和 SDR 截图不证明显示器 HDR 亮度保真，
macOS 编译、WKWebView、EDR、Finder 和签名权限需在 Mac 上验证。

截图、日志、探针报告和构建产物写入 Git 忽略的 artifacts/ 或 build/，不作为文档永久附件。
文档保留输入、命令、断言和待验证范围，历史测试数量与单机耗时通过 Git 历史追溯。
