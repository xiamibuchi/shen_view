# macOS 启动与首图测量

本文保留历史阶段测量入口；原产品与三批改造版的最新统一桌面帧结果见
[冷启动复测](flutter-startup-benchmark-20261204.md)。两种端点的数据不直接相减。

测量入口为 [macos_startup_baseline.py](../../tool/performance/macos_startup_baseline.py)。
它通过 LaunchServices 新建应用进程，把图片作为系统文件打开事件交付，
给每次启动提供独立的 `HOME` 和配置文件；不会修改日常使用的设置及最近记录。
每次测完只向本次启动的 trace PID 发送 SIGTERM；测量配置不用于验证正常退出持久化。

## 构建与执行

在 `apps/viewer/` 构建带标记的 Release：

```sh
flutter build macos --release --no-pub --dart-define=SHENVIEW_STARTUP_TRACE=true
```

从仓库根运行：

```sh
python3 tool/performance/macos_startup_baseline.py \
  --output artifacts/performance/macos-startup/baseline \
  --rounds 30
```

默认交错采集空窗口、JPEG、HEIC、RAW、HDR、CBZ 和千图目录七种场景。
JPEG／HEIC／RAW 使用仓库内真实设备样本，HDR 和 CBZ 使用格式测试样本。
千图目录使用同一张 JPEG 的 1000 个硬链接，是目录索引和重复图片工作负载，
不代表 1000 张不同照片的真实图库。

`--scenarios empty jpeg` 可选择场景；`--timeout` 为单次启动超时秒数。
用单独输出目录采集静置资源，避免混入启动统计：

```sh
python3 tool/performance/macos_startup_baseline.py \
  --output artifacts/performance/macos-startup/idle \
  --rounds 1 --scenarios empty jpeg --idle-seconds 60
```

`--capture` 在完成时间采样后截取 trace 窗口，只建议用于试跑和视觉确认。
程序会短暂将测量窗口显示在桌面；采集期间避免其他构建、测试和高负载操作。
保留每次快照中的可见、最小化和焦点状态，不把非焦点样本当作聚焦阅读结果。

## 标记开关与时钟

Dart 标记由 `SHENVIEW_STARTUP_TRACE` 编译常量控制，默认关闭。
测量脚本还给应用设置同名运行环境变量为 `1`，以启用原生标记及资源查询通道。
两者都开启才有完整链路。普通构建不执行 Dart 记录逻辑，未设置运行环境变量时
原生层不注册诊断通道、不记录事件。

[StartupTrace](../../apps/viewer/lib/src/application/startup_trace.dart) 在同一 isolate
用 Darwin `clock_gettime_nsec_np(CLOCK_UPTIME_RAW)` 校准 Dart Timeline 时钟。
原生 `DispatchTime` 和 Python 的 Mach absolute time 使用相同 uptime 口径。
`dart.clock_aligned.calibrationSpanUs` 记录校准区间，其一半加 1 µs 的量化误差为中点校准的误差边界；
不通过平台通道串行等待来对齐时钟。Python 3.9 在 macOS 的 `time.monotonic`
可能使用进程局部起点，因此只将它用于超时，不与原生事件直接相减。

原生事件同时写入 OS signpost；Dart 写入 Timeline；两者均输出
`SHENVIEW_TRACE` JSON 行。JSON 中 `uptimeUs` 是测量用时间，
`observedUptimeUs` 是脚本收到事件的时间。
延迟通知的 Timeline／signpost 事件自身发生在通知时，原始时刻以载荷为准，
Dart Timeline 载荷额外包含 `eventDartUs`。

## 时间指标的含义

- 启动起点是脚本提交 `open` 请求前的 Mach 时钟，包含 `open`／LaunchServices、
  进程加载和原生窗口初始化开销，不是 native `awakeFromNib` 的起点。
- `dart.window_shown` 表示 `windowManager.show` 返回，不保证 Flutter 已绘制内容。
- `flutter.first_frame_rasterized` 取首份引擎 `FrameTiming` 的 rasterFinish，
  另记 `waitUntilFirstFrameRasterized` 的通知时刻；不使用通知到达时刻代替 rasterFinish。
- `image.frame_built` 只在目标主图有像素帧且处于 Flutter build 阶段时记录。
  使用 `PlatformDispatcher.frameData.frameNumber` 与 `FrameTiming.frameNumber`
  精确匹配，取得 `image.first_frame_rasterized`。macOS 预测 vsync 的时间戳
  不保证与实际 buildStart 相等，不能据此假定是哪一帧。
- `image.decode_ready` 表示静态 codec 已取得首帧；SVG/WebView 的显示回调另记，
  不伪装成位图 raster 时间。本工具默认场景不含 SVG 和动画播放基线。
- HDR 另外记录 `native.hdr.submit` 和 drawable 的 `native.hdr.first_presented`。
  SDR 屏幕／EDR headroom 不足时没有后者，不能把 SDR 图像 raster 当作原生 HDR 呈现。

Flutter rasterFinish 是引擎完成绘制的时间，不是屏幕扫描输出时间；Metal 呈现时间
也不验证 HDR 亮度或色彩保真。进程重复启动没有清除文件、shader 或系统缓存，
应称作进程冷启动、系统缓存已暖；安装首启和重启系统后首启需要另测。

## CPU 与内存

首帧／首图的 `FrameTiming` 回调触发原生资源快照，取主进程的 `task_vm_info`
RSS、physical footprint 以及 `getrusage` 累计 CPU 时间。
Release 的帧报告可能批量延迟到达，所以快照不是 raster 时刻的瞬时内存，
`afterRaster.snapshotDelayMs` 会报告两者的间隔。
这些值不包含 helper／WebKit 进程总量，也不是内存峰值或 GPU 独占总量。

设置 `--idle-seconds` 后，首份帧报告通知后等待 5 秒，再对指定静置区间取两次快照。
CPU 使用累计 CPU 时间增量除以真实区间，按单核 100% 报告；
内存报告区间末端快照，不把缓存保留直接判为泄漏。

## 结果及验证

输出目录包含源提交、工作区 diff 和源文件哈希、应用二进制哈希、系统／样本信息，
每次启动的原始 stdout／stderr、事件 JSON 和结果，以及汇总 P50／P95。
P50／P95 使用 nearest-rank，失败样本保留并计数，不混入成功耗时分位数。
同一输出目录不应复用于不同构建；复测请使用新目录。

回归验证入口：

```sh
python3 -B tool/performance/test_macos_startup_baseline.py
cd apps/viewer
flutter test test/startup_trace_test.dart --dart-define=SHENVIEW_STARTUP_TRACE=true
```

首次基线与环境限制见 [2026-12-02 基线记录](macos-startup-baseline-20261202.md)。
