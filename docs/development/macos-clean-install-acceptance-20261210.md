# macOS 0.2 本机干净应用状态验收 · 2026-12-10

维护者确认：本次验收无问题即视为 #7 的通过范围。本记录明确边界：这是同一台 Mac、
同一用户下的“清空 ShenView 应用状态”验收，不是全新设备；Gatekeeper 首次打开、
TCC 权限和 LaunchServices 状态没有完全清零。

## 输入与环境

- 安装包：`artifacts/releases/0.2.0.1/macos-arm64/community-preview/ShenView-0.2.0.1-macos-arm64.dmg`
- DMG SHA256：`30eed012b4f453550a0082058c507050c5a3a391d6037e9eb90dd85cbc8cf808`
- 应用版本：`0.2.0+1`，bundle ID `app.shenview.desktop`，arm64，最低 macOS 15.0。
- 主机：macOS 15.8.1（24H32），Apple 芯片 arm64。
- 旧安装：`/Applications/ShenView.app` 也是 `0.2.0 (build 1)`；本次不是升级测试。
- 备份：`artifacts/install-acceptance/20261210-165652/`，约 249 MB。
- 回执：`artifacts/install-acceptance/20261210-165652/receipt.json`。
- 回滚说明：`artifacts/install-acceptance/20261210-165652/RESTORE.txt`。

## 操作与结果

1. 退出正在运行的旧应用，注销旧 `/Applications/ShenView.app` 的 LaunchServices 记录。
2. 将旧应用、`Application Support/ShenView`、`Caches/ShenView`、偏好设置、WebKit/
   HTTPStorages 和旧容器移入备份。`Containers/app.shenview.desktop` 被 macOS TCC 阻止
   普通进程移动，原目录保留在活动位置，备份中只有部分 Data；空的 Application Scripts
   已移除。
3. 从社区预览 DMG 安装到 `/Applications/ShenView.app`，复核版本、build、arm64、
   最低 macOS、应用内 LICENSE 和 `codesign --verify --deep --strict`。
4. 用仓库的 `format_static.jpg` 作为启动参数打开应用；进程存活约 8 秒。窗口数量检查因
   Automation 权限未授权而没有执行，因此只证明进程启动，不证明窗口内容已人工目视验收。
5. 退出应用，将应用和启动产生的用户数据移入 `installed-uninstall/`，确认活动
   `/Applications/ShenView.app`、Application Support、Caches 和偏好设置均不存在。
6. 从同一 DMG 重新安装干净应用；签名复核通过，用户数据目录为空，应用当前未运行。

## 验收结论

| 项目 | 结果 |
| --- | --- |
| 旧应用和用户数据移出活动位置 | 通过；备份保留 |
| DMG 安装到 Applications | 通过 |
| 版本、arm64、最低 macOS | 通过 |
| 代码签名完整性 | 通过；ad-hoc，无 Developer ID |
| 应用启动 | 进程存活约 8 秒，启动参数为真实 JPG；窗口未人工目视 |
| 卸载应用和用户数据 | 通过；活动路径为空 |
| 干净重装 | 通过；无用户数据 |
| FIRST-OPEN.txt | DMG 内存在，包含中英文首次打开步骤 |
| Gatekeeper 首次打开 | 未实测：本地 DMG 没有 quarantine；`spctl` 对 ad-hoc 应用返回 rejected |
| TCC / LaunchServices | 未完全清零；旧容器仍保留，系统权限可能按 bundle ID 继承 |

维护者于 2026-12-10 接受本次本机干净应用状态验收作为 #7 的通过范围。该结论不声称
全新设备、Gatekeeper 首次打开或签名公证发行版已验收；后续 Developer ID/公证版本仍应
在干净 Mac 或全新用户环境复验。
