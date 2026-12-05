# AIDA64 Panel Keeper

把 AIDA64 的 SensorPanel 死死钉在某一块显示器上。切换输入源、拔插线、休眠唤醒、改分辨率或显示器排列之后，它会在两秒内自己回到原位。

适用于任何"窗口总是跑错屏"的场景，只是默认参数是按 AIDA64 SensorPanel + 3840×1100 副屏调的。

---

## 它解决什么问题

AIDA64 自带的「Pin SensorPanel to monitor / 固定到显示器」依赖 Windows 给显示器临时分配的编号，而不是硬件标识。于是：

- 用 KVM / 切换器把这块屏切走再切回来 → 编号变了，面板跑到主屏或错位
- 显示器休眠、唤醒、拔插、改缩放 / 排列 → 同上
- 面板"消失"时，往往只是被挪到了当前不存在的坐标上

**关键在于：问题发生在系统运行期间，不在登录那一刻。** 所以"登录时跑一次"的脚本注定无效——它跑的时候一切正常，之后再也不管了。

---

## 为什么常见做法不管用（三个已踩实的坑）

| 做法 | 为什么会失败 |
| --- | --- |
| 计划任务勾"不管用户是否登录都要运行"（LogonType=`S4U`） | 任务被放进 **会话 0**。那里没有你的桌面，也没有你的显示器布局——只有一个 1024×768 的虚拟屏。脚本必然报"找不到 3840x1100 显示器"。 |
| 事件触发器订阅 `System` 日志 `Provider='Display' and EventID=2003` | 大量机器上这个提供程序**一条事件都不产生**，触发器永远不会命中，任务根本不会被唤起。 |
| 循环里用 `[System.Windows.Forms.Screen]::AllScreens` 判断位置 | 该属性把显示器列表缓存在**静态字段**里，只有 `SystemEvents.DisplaySettingsChanging`（需要 Windows 消息泵）才会失效。无消息循环的隐藏控制台里，它永远返回**进程启动那一刻**的布局，于是循环每次都认为"位置正确"，安静地什么都不做。 |

本项目对这三点的处理：任务用**交互式登录触发 + 最高权限**、不依赖事件日志、显示器列表每轮用 **Win32 `EnumDisplayMonitors` 实时枚举**。

---

## 工作原理

```
每 2 秒：
  EnumDisplayMonitors  ──► 按分辨率找到目标屏（实时，无缓存）
  Get-Process          ──► 找到目标进程（AIDA64 重启后自动重新认领）
  EnumWindows          ──► 按标题找到 SensorPanel 窗口
  GetWindowRect        ──► 和屏幕左上角比对
        不一致 ──► 连续 2 次后 SetWindowPos 归位，写日志
        一致   ──► 静默（每 5 分钟写一行心跳，证明还活着）
```

其他保障：

- **单实例互斥量**：重复启动只会有一个真正在跑
- **防抖**：连续 2 次不一致才动，避开 Windows 重新枚举显示器的过渡态
- **不动窗口大小**：只用 `SWP_NOSIZE`，面板尺寸仍由 AIDA64 决定
- **目标屏断开时静默等待**，不会像一次性脚本那样超时退出

---

## 快速开始

**要求**：Windows 10 / 11，PowerShell 5.1+，AIDA64（任何版本，含 7.x）。

1. 下载或克隆本仓库
2. 双击 `install\install.cmd`（会弹一次 UAC）
3. **如果你的副屏不是 3840×1100，双击 `install\learn.cmd`**，把面板拖到想要的位置后回车（见下一节）
4. 切几次屏，然后看日志

安装脚本会：

- 把脚本复制到 `%LOCALAPPDATA%\AIDA64-Panel-Keeper`（可用 `-InstallDir` 改）
- 先跑一次 `-Once` 自检，失败则不注册任务
- 注册计划任务 **AIDA64 Panel Keeper** 并立即启动
- 打印任务状态和日志末尾

**卸载**：双击 `install\uninstall.cmd`，或

```powershell
Unregister-ScheduledTask -TaskName 'AIDA64 Panel Keeper' -Confirm:$false
```

加 `-Purge` 会连同安装目录和日志一起删掉。

---

## 换一台机器 / 换分辨率 / 面板比屏幕小

别人的屏幕尺寸、面板尺寸肯定和默认值（3840×1100）不同。三种做法，从省事到精确：

### 做法 1：让程序自己学（推荐）

双击 `install\learn.cmd`。它会先停掉守护进程，然后提示：

```
Monitors:
  #1  0,0      2560x1440   \\.\DISPLAY1  (primary)
  #2  2560,0   1920x1280   \\.\DISPLAY5
  #3  4425,1280 3840x1100  \\.\DISPLAY6

Drag the panel where you want it, then press Enter.
```

你把面板**拖到想要的位置**（拖到哪块屏、屏幕的哪个角落都行），回车即可。它会自动识别这块屏的分辨率和你的落点，写回配置，再重启任务。

不用查分辨率、不用算坐标，这一步也顺便解决了"面板比屏幕小、想放中间/右下"的情况。

### 做法 2：先看自己有什么屏

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File "$env:LOCALAPPDATA\AIDA64-Panel-Keeper\panel-keeper.ps1" -List
```

输出每块屏的坐标、分辨率、设备名，以及目标窗口当前的位置和大小。照着结果改配置即可。

### 做法 3：手改配置

编辑 `<安装目录>\panel-keeper.config.psd1`，重启任务生效。

**面板和屏幕一样大**（最常见）——只需改分辨率：

```powershell
TargetResolution = '1920x1080'
Anchor           = 'TopLeft'
```

**面板比屏幕小、想居中或靠角落**——加锚点：

```powershell
TargetResolution = '2560x1440'
Anchor           = 'Center'      # TopLeft / Center / BottomRight / ...
```

**还想再微调几个像素**——加偏移：

```powershell
TargetResolution = '2560x1440'
Anchor           = 'Center'
OffsetX          = 0
OffsetY          = -40           # 相对锚点再往上 40px
```

支持的锚点：`TopLeft` `TopCenter` `TopRight` `CenterLeft` `Center` `CenterRight` `BottomLeft` `BottomCenter` `BottomRight`。

**两块屏分辨率相同**（按分辨率分不清）——改用设备名：

```powershell
TargetDevice     = '\\.\DISPLAY6'   # 或简写 'DISPLAY6'
TargetResolution = ''
```

设备名在 KVM 切换后可能变，所以能按分辨率区分时优先用分辨率。

---

## 配置

编辑 `<安装目录>\panel-keeper.config.psd1`，然后重启任务：

```powershell
Stop-ScheduledTask 'AIDA64 Panel Keeper'; Start-ScheduledTask 'AIDA64 Panel Keeper'
```

| 配置项 | 默认 | 说明 |
| --- | --- | --- |
| `TargetResolution` | `3840x1100` | 按**尺寸**锁定目标屏，同尺寸多屏时取第一个；留空表示主屏 |
| `TargetDevice` | `''` | 按**设备名**锁定，如 `\\.\DISPLAY6`；填了它就忽略 `TargetResolution` |
| `Anchor` | `TopLeft` | 窗口在屏幕内的锚点，见上一节；面板比屏幕小时用它 |
| `OffsetX` / `OffsetY` | `0` | 在锚点基础上再偏移的像素，可为负 |
| `ProcessName` | `aida64` | 窗口所属进程名，不带 `.exe` |
| `WindowTitle` | `SensorPanel` | 窗口标题的**子串**，不区分大小写 |
| `IntervalSeconds` | `2` | 轮询间隔。5 秒更省资源，代价是归位慢一点 |
| `HeartbeatSeconds` | `300` | 至少这么久写一行状态，用于确认进程还活着 |
| `MaxLogKB` | `512` | 日志达到该大小就轮转为 `.log.1`（只保留一份） |
| `SettleTicks` | `2` | 连续几次不一致才移动，防抖 |
| `ShowIfHidden` | `$false` | 是否顺带把隐藏的窗口显示出来 |

命令行参数优先级最高，例如 `panel-keeper.ps1 -TargetResolution 2560x1440 -Anchor Center`。

---

## 计划任务设置

| 项目 | 值 | 原因 |
| --- | --- | --- |
| 触发器 | 登录时（延迟 20 秒） | 等 AIDA64 先起来；延迟期间窗口还没出现也无所谓，守护进程会等 |
| 运行身份 | **交互式**（InteractiveToken） | 必须在你的桌面会话里，会话 0 看不到窗口 |
| 权限 | **最高权限**（HighestAvailable） | AIDA64 通常提权运行，不同完整性级别下 `SetWindowPos` 会被 UIPI 拒绝（win32=5） |
| 时间限制 | 无（`PT0S`） | 它是常驻进程，**永远显示"正在运行"是正常的** |
| 多实例 | 忽略新实例 | 防止重复启动 |
| 失败重启 | 3 次 / 间隔 1 分钟 | 万一崩溃能自愈 |
| 电池条件 | 允许 | 台式机无关，笔记本插拔电源时不要被打断 |
| 错过后补跑 | 是 | 合盖/睡眠错过触发后仍会启动 |

任务定义另有一份可读的导出版本：[`install/task-reference.xml`](install/task-reference.xml)（文档用途，`install.ps1` 才是权威）。

---

## 资源占用

在本项目实测（Windows 11，2 秒轮询，三块屏）：

| 指标 | 实测值 |
| --- | --- |
| CPU | 20 秒内累计 0.00–0.05 秒（≈ **0.1% 单核**，绝大多数时间在 `Start-Sleep`） |
| 内存 | 工作集 ≈ **77 MB**（PowerShell 5.1 进程基线，与轮询频率基本无关） |
| 磁盘 | 日志上限 **512 KB × 2**（当前 + `.1`），不随时间增长 |
| 网络 | 无 |

嫌内存高的话，改用常驻 Windows 服务的方案能压到几 MB，但代价是引入服务安装、跨会话窗口操作等复杂度——对一个桌面工具不值得。

---

## 日志

位置：`<安装目录>\panel-keeper.log`，UTF-8，一行一条：

```
[2026-12-05 11:16:05] moved hwnd 132870: (4425,1280) -> (1818,1280) on \\.\DISPLAY6  (uptime 00:00:39)
[2026-12-05 11:16:07] in place on \\.\DISPLAY6 (1818,1280), window (1818,1280)  (uptime 00:00:41)
[2026-12-05 11:19:38] in place on \\.\DISPLAY6 (4425,1280), window (4425,1280)  (uptime 00:03:32)
```

- **moved**：移动成功
- **in place**：位置正确（心跳，默认每 5 分钟一行）
- **not connected / not running / no window**：目标屏或目标进程暂时不在，安静等待
- **move FAILED win32=5**：权限不匹配（守护进程没提权，或与 AIDA64 完整性级别不同）

达到 `MaxLogKB` 时轮转：当前日志改名为 `panel-keeper.log.1`（旧的 `.1` 被覆盖），继续写新文件。总量恒定在约 1 MB 以内。

---

## 排错

| 症状 | 最可能的原因 | 处理 |
| --- | --- | --- |
| 任务显示"正在运行"但日志不更新 | 任务被以 `S4U` 身份运行，进程在会话 0 | 用本项目的安装脚本重新注册，确认 `LogonType=Interactive` |
| 日志里 `move FAILED win32=5` | 守护进程与 AIDA64 权限级别不同 | 任务必须是"最高权限"；别用普通命令行手动起 |
| 日志里一直 `target monitor ... not connected` | 目标分辨率写错 / 那块屏确实不在 | 用 `-Once` 看实际枚举结果，改 `TargetResolution` |
| 日志里 `no 'SensorPanel' window` | 标题不匹配 / 面板被关闭 | 确认 AIDA64 里 SensorPanel 已开启；必要时改 `WindowTitle` |
| 完全看不到窗口也没日志 | 脚本没跑起来 | `Get-ScheduledTaskInfo -TaskName 'AIDA64 Panel Keeper'` 看 `LastTaskResult` |
| 面板位置对但内容被裁切 | 面板尺寸与屏幕尺寸不一致 | 这是 AIDA64 侧的设置，本项目只移动位置、不缩放 |
| 面板比屏幕小、想要居中/靠角 | 默认锚点是左上角 | 用 `learn.cmd` 拖一次，或改 `Anchor` / `OffsetX` / `OffsetY` |

自检（都不需要管理员权限）：

```powershell
$keeper = "$env:LOCALAPPDATA\AIDA64-Panel-Keeper\panel-keeper.ps1"

# 看当前所有显示器 + 目标窗口当前坐标
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $keeper -List

# 跑一次归位检查并打印结果
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $keeper -Once
```

`-Learn` 是交互式的（要你先拖动窗口再按回车），请用 `learn.cmd` 启动，它会顺便停/启任务。

---

## 目录结构

```
AIDA64-Panel-Keeper/
├─ src/
│  ├─ panel-keeper.ps1            守护进程（唯一的核心脚本）
│  └─ panel-keeper.config.psd1    默认配置模板
├─ install/
│  ├─ install.ps1 / install.cmd       安装（自提权）
│  ├─ learn.ps1 / learn.cmd           校准：拖动窗口位置后自动写配置
│  ├─ uninstall.ps1 / uninstall.cmd   卸载（自提权）
│  └─ task-reference.xml              计划任务的可读导出（文档用）
├─ CHANGELOG.md
├─ LICENSE
└─ README.md / README.en.md
```

---

## 兼容性

- Windows 10 / 11，Windows PowerShell 5.1 与 PowerShell 7 均可
- 路径含空格、中文已验证
- 多屏同分辨率时取第一个匹配项；需要精确指定可自行扩展 `Get-TargetMonitor`
- 只调整位置，不调整大小、不调整内容缩放

---

## 许可证

MIT，见 [LICENSE](LICENSE)。
