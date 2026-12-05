# AIDA64 Panel Keeper

Pins the AIDA64 SensorPanel window to a chosen monitor, and puts it back within two
seconds after input-source switches, cable replugs, sleep/wake, resolution changes or
display re-arrangement.

Generic enough for any "window keeps ending up on the wrong screen" case; defaults are
tuned for the AIDA64 SensorPanel on a 3840x1100 secondary display.

## Why the obvious approaches fail

| Approach | Failure mode |
| --- | --- |
| Scheduled task with "Run whether user is logged on or not" (`S4U`) | Runs in **session 0**, which has no desktop and no real monitors (a 1024x768 virtual screen only). The script cannot find the target display. |
| Event trigger on `System` log, `Provider='Display' and EventID=2003` | Many machines never emit that event, so the trigger never fires at all. |
| Polling `[System.Windows.Forms.Screen]::AllScreens` | The monitor list is **cached in a static field** and only invalidated by `SystemEvents.DisplaySettingsChanging`, which requires a message pump. In a hidden console loop it returns the layout captured at process start, forever, so the loop always concludes "already in place". |

This project uses an **interactive** logon trigger, **highest privileges**, no event-log
dependency, and a **fresh Win32 `EnumDisplayMonitors`** call on every tick.

## How it works

Every 2 seconds: enumerate monitors → pick the one matching `TargetResolution` → find
windows of `ProcessName` whose title contains `WindowTitle` → compare the window's
top-left against the monitor origin → `SetWindowPos` if they differ. Two consecutive
mismatches are required before moving (debounce during display re-enumeration). A
single-instance mutex prevents duplicates. A heartbeat line is written every 5 minutes
so the log proves liveness.

## Install

Requires Windows 10/11 and PowerShell 5.1+.

```
git clone <repo>
install\install.cmd          # double-click, accepts the UAC prompt
```

Installs to `%LOCALAPPDATA%\AIDA64-Panel-Keeper`, runs a `-Once` pre-flight check,
registers the task **AIDA64 Panel Keeper** (logon trigger, +20s delay, interactive,
highest privileges, no time limit, restart on failure) and starts it.

Uninstall: `install\uninstall.cmd` (add `-Purge` to delete the install folder and logs).

## Configuration

Edit `<install dir>\panel-keeper.config.psd1`, then restart the task. Command-line
parameters override the file.

| Key | Default | Meaning |
| --- | --- | --- |
| `TargetResolution` | `3840x1100` | Monitor size to pin to; first match wins. Empty = primary monitor |
| `TargetDevice` | `''` | Pin by device name (`\\.\DISPLAY6`); overrides `TargetResolution` |
| `Anchor` | `TopLeft` | Window position inside the monitor: `TopLeft`, `Center`, `BottomRight`, ... |
| `OffsetX` / `OffsetY` | `0` | Extra pixels after the anchor (negative allowed) |
| `ProcessName` | `aida64` | Window owner, without `.exe` |
| `WindowTitle` | `SensorPanel` | Case-insensitive title substring |
| `IntervalSeconds` | `2` | Poll interval |
| `HeartbeatSeconds` | `300` | Minimum interval between status lines |
| `MaxLogKB` | `512` | Rotate to `.log.1` at this size (one rotation kept) |
| `SettleTicks` | `2` | Consecutive mismatches before moving |
| `ShowIfHidden` | `$false` | Also un-hide a hidden window |

## Different monitor or smaller panel

`install\learn.cmd` is the easy path: it stops the keeper, asks you to drag the window
where you want it, then rewrites the config with the matching monitor, anchor and offset
and restarts the task. No need to look up resolutions or compute coordinates.

Manual equivalents:

```powershell
# panel fills the whole monitor (most common)
TargetResolution = '1920x1080'

# panel smaller than the screen: centre it, then nudge 40px up
TargetResolution = '2560x1440'
Anchor           = 'Center'
OffsetY          = -40

# two monitors with the same size: pin by device instead
TargetDevice     = '\\.\DISPLAY6'
TargetResolution = ''
```

`-List` prints every monitor (position, size, device name) plus the target window's
current rectangle, which is usually all you need to fill the config in by hand.

## Resource use (measured)

| Metric | Value |
| --- | --- |
| CPU | 0.00-0.05 s per 20 s (~0.1% of one core) |
| Memory | ~77 MB working set (PowerShell baseline) |
| Disk | capped at ~1 MB of logs (512 KB + one rotation) |

## Logs

`<install dir>\panel-keeper.log`

```
[2026-12-05 11:16:05] moved hwnd 132870: (4425,1280) -> (1818,1280) on \\.\DISPLAY6  (uptime 00:00:39)
[2026-12-05 11:16:07] in place on \\.\DISPLAY6 (1818,1280), window (1818,1280)  (uptime 00:00:41)
```

`move FAILED win32=5` means the keeper and the target process run at different
integrity levels - the task must use highest privileges.

## Self-test

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File "$env:LOCALAPPDATA\AIDA64-Panel-Keeper\panel-keeper.ps1" -Once
```

Prints every enumerated monitor, the resolved target and the window's current position.

## Limitations

- Multiple monitors with the same resolution: first match wins.
- Moves windows, never resizes them (`SWP_NOSIZE`).
- The keeper must run at the same or higher integrity level as the target process.

## License

MIT - see [LICENSE](LICENSE).
