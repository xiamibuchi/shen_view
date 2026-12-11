# macOS 启动测量工具

这些工具只测量 ShenView 产品，构建输出与批次数据均不提交 Git。
历史阶段端点见[启动测量](../../docs/development/macos-startup-measurement.md)，
最新产品对照见[冷启动复测](../../docs/development/flutter-startup-benchmark-20261204.md)。

## 准备构建

在 `apps/viewer/` 构建带标记的 Release，并将应用复制到独立目录冻结：

```sh
flutter build macos --release --no-pub --dart-define=SHENVIEW_STARTUP_TRACE=true
```

改动前后应用应分别保留源码快照和二进制哈希。从仓库根构建独立采集器（macOS 15+、arm64、Xcode）：

```sh
bash tool/performance/build_startup_observers.sh
```

输出位于 `build/startup-measurement/`，不依赖其他应用工程或额外图像解码器。
需要屏幕录制权限、已解锁的主显示器及缩放 2；测试窗口须处于前台且不被遮挡。

## 正式对照和视觉验证

```sh
python3 -B tool/performance/compare_startup_variants.py \
  --variant before=/absolute/path/before/ShenView.app \
  --variant after=/absolute/path/after/ShenView.app \
  --rounds 30 --warmups 3 --output artifacts/performance/flutter-startup/new-batch
```

先在独立输出目录使用 `--capture --rounds 1 --warmups 0`，查看保存的 `first-frame.png`，
核对目标图片、方向和构图；正式计时不加 `--capture`。
默认场景为空窗口、JPEG、HEIC、RAW 和千图目录，可用 `--scenarios empty jpeg` 筛选。
样本来自仓库 LFS 测试资料，需先下载。千图目录是同一 JPEG 的 1000 个硬链接，仅为索引控制组。

每次通过 LaunchServices 启动新进程，隔离 HOME/配置，系统、文件及 shader 缓存保持已暖。
每轮交替优化前后启动顺序；每批 30 轮时，各版本先启动和后启动各 15 次。
每个输出目录只用于一个批次，已存在时拒绝覆盖。保留失败、事件、源文件快照和二进制/样本哈希。
合入候选应在第二个独立批次复现，不挑选多个批次中最快的一份。
测量期间不要构建、测试或运行其他高负载任务。

起点为调用 LaunchServices 前的 mach uptime，包含启动器和文件事件投递。
`screen_present` 在计时前建立 ScreenCaptureKit 桌面流，使用原生像素、BGRA、
请求 120 Hz、队列深度 8；实际节奏应从 `screen.jsonl` 核对。
64 位黑白标记验证 magic、运行 nonce、UI/正式图片阶段与校验值；目标路径另由本次应用进程确认。
首次合格通知后再收集 250 ms，取最早合格帧的 `SCStreamFrameInfoDisplayTime` 转换为 uptime。
此元数据不是面板发光时间，也不能用 CPU 回调到达时间替代。

空窗口输出 `launchToUiPresentedMs`，图片另输出 `launchToImagePresentedMs`。
每次核验主进程 PID、目标路径、随机标记及退出前的前台窗口回执。
缺失目标、时间异常、采集错误或窗口不在前台均使该次失败，不回退到引擎帧回调。
目录就绪及 RAW helper/传输事件仅供诊断；旧版本缺失的事件不填为零。
普通产品构建不绘制标记；采集和标记均有开销，因此数字不等同于未插桩发行版的绝对耗时。

## 独立资源采样

`profile_startup_resources.py` 接受相同的 `--variant` 和 `--output` 参数，单独运行：

```sh
python3 -B tool/performance/profile_startup_resources.py \
  --variant before=/absolute/path/before/ShenView.app \
  --variant after=/absolute/path/after/ShenView.app \
  --rounds 3 --output artifacts/performance/flutter-startup/resources
```

用 `--scenarios raw` 可复测完整 RAW 组。采样到首帧计时回执后约 5 秒的 `idle.begin`，
核对结束时 active/可见窗口。失焦组保留后另行复测，不与有效前台组混算。
持续检查进程身份，轮询主进程及应用内 helper 的 RSS；该批次的启动耗时不用于正式时间统计。
聚合 RSS 可能重复计入共享页、轮询可能漏过短峰值，不是精确物理内存或 GPU 总占用。

## 回归及专项验证

```sh
python3 -B -m unittest discover -s tool/performance -p 'test_*.py'
python3 -B tool/performance/verify_native_startup.py --output artifacts/performance/native-audio-new
```

音频验证从实际 Swift 桥接提取代码，使用真实 AVFoundation 核验通道注册、首播/重复播放、
过期 owner、停止回调和退出。它不启动 Flutter，耗时不能直接当作完整应用点击到声音延迟。
`apps/viewer/tool/raw_transfer_probe.dart` 是 RGB16 复制及临时 PNG 的 AOT 微基准；
在 Flutter 工程用 `dart compile exe` 编译，传入 RAW helper 和样本路径，不能替代正式首图复测。
