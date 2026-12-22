# 开发入门

按以下步骤准备环境并运行 ShenView。提交规则见 [Git 工作流](git-workflow.md)，配置位置与常见问题见[配置排查](troubleshooting.md)。

## 准备工具

| 工具 | 要求 |
| --- | --- |
| Flutter / Dart | Flutter 3.47.9 stable / Dart 3.13.7，或更高的兼容稳定版 |
| Git / Git LFS | 获取源码、测试资料并运行仓库 hooks |
| CMake | 构建原生组件 |
| Windows 工具链 | Visual Studio C++ 工具链、Windows SDK、7-Zip、Git Bash、MSYS2 UCRT64 GCC x64 |
| macOS 工具链 | Xcode、Clang、make；原生链路需在 Mac 上构建验收 |

将 Flutter、CMake 和 Windows 使用的 UCRT64 GCC 加入 PATH。SDK 约束以
[pubspec.yaml](../../apps/viewer/pubspec.yaml) 为准，Dart 依赖版本以 `pubspec.lock` 为准。

Windows 使用 MSYS2 UCRT64，安装 `mingw-w64-ucrt-x86_64-gcc`，并将
`C:\msys64\ucrt64\bin`（实际安装路径下）加入 PATH。

## 准备仓库

克隆仓库后，从仓库根目录执行一次：

```sh
git config --local core.hooksPath .githooks
git lfs install --local --skip-repo
git lfs pull
```

`--skip-repo` 保留仓库维护的 hooks，只配置本地 LFS filters。测试资料使用 Git LFS，
缺少实际文件时重新执行 `git lfs pull`。

Flutter/Dart 命令在 `apps/viewer/` 执行；仓库级构建、检查和打包脚本从仓库根调用。
目录职责见[项目结构](../architecture/project-layout.md)。

## 构建与运行

### Windows

首次构建从仓库根目录执行：

```powershell
cd apps/viewer
flutter pub get
flutter build windows --release --no-pub
cd ../..
powershell -ExecutionPolicy Bypass -File tool/build/build_archive_helper.ps1
powershell -ExecutionPolicy Bypass -File tool/build/build_hdr_codecs.ps1
```

Flutter 构建会准备归档、SVG、AVIF 和 FFmpeg 后端，固定依赖会自动下载并校验。
Windows x64 默认复用[版本化原生 SDK](native-sdk.md)，仅编译自有 helper，仍需 MSVC
和 UCRT64 GCC。明确选择第三方源码构建时还需要 Git Bash 和 7-Zip。上面的独立脚本
也准备原生测试与探针使用的组件；清理后会重新获取并校验 SDK。

之后在 `apps/viewer/` 中启动开发运行：

```powershell
flutter run -d windows
```

### macOS

macOS 0.2 的目标为 macOS 15 及以上、Apple 芯片（arm64）；不构建 Intel 版本。

先安装 CMake、`pkgconf`、`dav1d`、`zimg`、`libplacebo`、`vulkan-loader` 和
`imagemagick-full`，然后在 `apps/viewer/` 中运行：

```sh
flutter pub get
flutter run -d macos
```

构建依赖使用 Homebrew 安装 `molten-vk` 和完整的 `imagemagick-full`。
Debug、Profile 和 Release 使用相同的原生组件准备与打包入口：自动构建归档、SVG、
AVIF 动画、RAW 和增益图 helper，以及锁定源码的 FFmpeg，并将完整 ImageMagick、
FFmpeg、helper、MoltenVK 驱动、依赖动态库和许可复制进应用及签名。首次构建需要下载和编译依赖；
之后复用仓库根 `build/` 下的构建缓存。开发运行优先使用包内组件。

照片视频和 HEIF 时序媒体测试需要 FFmpeg 9.0.2，并包含 zscale、libplacebo 滤镜。
可用 `SHENVIEW_FFMPEG`、`SHENVIEW_FFPROBE` 指向本机完整构建；开发环境也会查找
Homebrew 的 `ffmpeg-full`。应用构建使用
`tool/build/build_ffmpeg_macos.sh` 从锁定源码编译精简播放组件，
`tool/build/bundle_macos_codecs.sh` 将 FFmpeg、ImageMagick、动态库及解码模块
复制进应用并签名；不会复制 Homebrew 的完整 FFmpeg 可执行文件。
打包时会检查每个组件的 CPU 架构和
最低 macOS 版本；依赖不覆盖目标平台时构建失败。
构建约束见 [FFmpeg 播放组件](../../third_party/ffmpeg/README.md)。

DMG 社区预览、首次打开、签名和公证流程见 [macOS 分发](../release/macos-distribution.md)；
完整功能与干净设备验收仍在进行。

### 编辑器

VS Code 使用 Flutter 扩展选择设备，主工程不交给 CMake Tools 自动接管。
个人路径与缓存问题见[配置排查](troubleshooting.md#移动仓库后构建异常)。

## 提交前检查

按 [AGENTS.md](../../AGENTS.md) 选择与改动相关的验证。完整检查从仓库根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File tool/check/check.ps1
```

静态检查、专项测试和视觉复核的说明集中在[验证入口](validation.md)。
提交格式、文件大小与 LFS 检查见 [Git 工作流](git-workflow.md)。

## 开发约定

### 代码与界面

静态规则以 [analysis_options.yaml](../../apps/viewer/analysis_options.yaml) 为准。
页面遵循[界面设计规范](../design/spec.md)，使用共享主题、控件和 Fluent 图标。
设计 lint 的范围与执行方式见[规则包说明](../../apps/viewer/tool/design_lints/README.md)；
`custom_lint` 需显式运行，不由 `analyze` 自动执行。

Flutter 默认控件仍引用 Material 图标，因此保留 `uses-material-design`。
移除前需覆盖默认返回、关闭、菜单与文字选择等路径，不能只看业务图标是否迁移完成。
视觉测试从应用资源加载字体，不依赖固定 SDK 或 Pub 缓存路径。

### 依赖与工程标识

依赖更新后检查实际解析结果，不用 `dependency_overrides` 跨越不兼容约束。
运行时许可按依赖闭包生成，开发依赖若被运行时传递引用仍需保留，流程见[许可维护](../release/open-source-licenses.md)。

显示名为 ShenView，仓库与 Dart 包名为 `shen_view`。修改品牌显示不顺带变更平台身份、
MethodChannel 或数据目录；这些标识以对应平台工程和源码为准。

## 自定义工具路径

脚本通过 PATH 和系统安装目录查找工具，不要求固定盘符。需要指定其他工具时使用对应入口支持的参数：

| 工具 | 环境变量或脚本参数 |
| --- | --- |
| Flutter SDK | `FLUTTER_ROOT`，或 `-Flutter` |
| Dart / CMake | `-Dart` / `-CMake` |
| FFmpeg 构建工具 | `-CompilerDirectory` / `-Bash` |
| 编解码器组装工具 | `-ImageMagickDirectory` / `-SevenZipDirectory` |
| 测试与探针使用的 7-Zip | `SHENVIEW_7ZIP` |

脚本入口与构建输出目录见[项目结构](../architecture/project-layout.md)。
