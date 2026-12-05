<#
.SYNOPSIS
    Keeps a window (default: the AIDA64 SensorPanel) pinned to a chosen monitor.

.DESCRIPTION
    A resident watchdog. Every few seconds it:
      1. enumerates monitors through Win32 EnumDisplayMonitors (always fresh),
      2. finds the target window by process name + title substring,
      3. moves the window back to the configured anchor point on the target monitor.

    Works across display reconfiguration: unplug/replug, KVM or input-source switches,
    resolution and DPI changes, arrangement changes, sleep/wake, and AIDA64 restarts -
    exactly where a "run once at logon" script fails.

    Deliberately does NOT use System.Windows.Forms.Screen.AllScreens: that property caches
    the monitor list in a static field and only invalidates it through a SystemEvents
    message-pump callback, so in a console loop it returns the layout captured at process
    start, forever.

.PARAMETER TargetResolution
    Pick the monitor by size, e.g. '3840x1100'. Ignored when TargetDevice is set.

.PARAMETER TargetDevice
    Pick the monitor by device name, e.g. '\\.\DISPLAY6' or just 'DISPLAY6'.
    Overrides TargetResolution. Note device names can change after KVM switches, so the
    resolution selector is usually the safer choice.

.PARAMETER Anchor
    Where the window sits inside the monitor: TopLeft, TopCenter, TopRight, CenterLeft,
    Center, CenterRight, BottomLeft, BottomCenter, BottomRight. Default TopLeft.

.PARAMETER OffsetX
    Extra pixels added to the anchor position (negative values are allowed).

.PARAMETER OffsetY
    Extra pixels added to the anchor position (negative values are allowed).

.PARAMETER ProcessName
    Process that owns the window, without .exe. Default 'aida64'.

.PARAMETER WindowTitle
    Case-insensitive substring of the window title. Default 'SensorPanel'.

.PARAMETER IntervalSeconds
    Poll interval. Default 2.

.PARAMETER HeartbeatSeconds
    Write a status line at least this often, so the log proves the keeper is alive.
    Default 300.

.PARAMETER MaxLogKB
    Rotate the log when it reaches this size (keeps one .1 file). Default 512.

.PARAMETER SettleTicks
    Consecutive mismatches required before a move. Default 2.

.PARAMETER ShowIfHidden
    Also un-hide the window when it is not visible.

.PARAMETER Once
    Run a single check, print the result, exit.

.PARAMETER List
    Print every monitor and every matching window, then exit. No changes made.

.PARAMETER Learn
    Interactive: drag the window where you want it, press Enter, and the config file is
    rewritten with the matching monitor, anchor and offset. Stop the scheduled task first
    (learn.cmd does that for you), otherwise the keeper keeps moving the window back.

.PARAMETER NoMutex
    Skip the single-instance guard.

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File panel-keeper.ps1 -List

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File panel-keeper.ps1 -Learn

.EXAMPLE
    powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File panel-keeper.ps1
#>

[CmdletBinding()]
param(
    [string]$TargetResolution = '3840x1100',
    [string]$TargetDevice = '',
    [string]$Anchor = 'TopLeft',
    [int]$OffsetX = 0,
    [int]$OffsetY = 0,
    [string]$ProcessName = 'aida64',
    [string]$WindowTitle = 'SensorPanel',
    [int]$IntervalSeconds = 2,
    [int]$HeartbeatSeconds = 300,
    [int]$MaxLogKB = 512,
    [int]$SettleTicks = 2,
    [switch]$ShowIfHidden,
    [switch]$Once,
    [switch]$List,
    [switch]$Learn,
    [switch]$NoMutex,
    [string]$ConfigPath
)

$ErrorActionPreference = 'Continue'

# Resolved in the body, not in the param block: $PSScriptRoot is not reliably populated
# while default parameter values are being bound.
if (-not $PSBoundParameters.ContainsKey('ConfigPath')) {
    $ConfigPath = Join-Path $PSScriptRoot 'panel-keeper.config.psd1'
}

# ---------------------------------------------------------------- configuration
$Defaults = @{
    TargetResolution = '3840x1100'
    TargetDevice     = ''
    Anchor           = 'TopLeft'
    OffsetX          = 0
    OffsetY          = 0
    ProcessName      = 'aida64'
    WindowTitle      = 'SensorPanel'
    IntervalSeconds  = 2
    HeartbeatSeconds = 300
    MaxLogKB         = 512
    SettleTicks      = 2
    ShowIfHidden     = $false
}

$ConfigKeyOrder = @(
    'TargetResolution', 'TargetDevice', 'Anchor', 'OffsetX', 'OffsetY',
    'ProcessName', 'WindowTitle', 'IntervalSeconds', 'HeartbeatSeconds',
    'MaxLogKB', 'SettleTicks', 'ShowIfHidden'
)

$fromFile = @{}
if (Test-Path -LiteralPath $ConfigPath) {
    try { $fromFile = Import-PowerShellDataFile -LiteralPath $ConfigPath }
    catch { Write-Warning ("Could not read config {0}: {1}" -f $ConfigPath, $_.Exception.Message) }
}

$script:Cfg = @{}
foreach ($key in $Defaults.Keys) {
    if ($PSBoundParameters.ContainsKey($key)) { $script:Cfg[$key] = Get-Variable -Name $key -ValueOnly }
    elseif ($fromFile.ContainsKey($key))    { $script:Cfg[$key] = $fromFile[$key] }
    else                                    { $script:Cfg[$key] = $Defaults[$key] }
}

$script:LogPath  = Join-Path $PSScriptRoot 'panel-keeper.log'
$script:LogLimit = [int64]$script:Cfg.MaxLogKB * 1024
$script:Started  = Get-Date

# ---------------------------------------------------------------- native layer
$source = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace PanelKeeper
{
    public static class Win32
    {
        public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, IntPtr lprc, IntPtr data);
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT { public int Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        public struct MONITORINFOEX
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string szDevice;
        }

        [DllImport("user32.dll")]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc cb, IntPtr data);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX mi);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc cb, IntPtr p);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr h);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern int GetWindowText(IntPtr h, StringBuilder s, int n);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool GetWindowRect(IntPtr h, out RECT r);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr h, int cmd);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();

        private const uint SWP_NOSIZE     = 0x0001;
        private const uint SWP_NOZORDER   = 0x0004;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint MONITORINFOF_PRIMARY = 0x1;

        // Fresh enumeration on every call -> "x|y|width|height|device|primary"
        public static string[] Monitors()
        {
            List<string> list = new List<string>();
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate(IntPtr h, IntPtr hdc, IntPtr r, IntPtr d)
            {
                MONITORINFOEX mi = new MONITORINFOEX();
                mi.cbSize = Marshal.SizeOf(typeof(MONITORINFOEX));
                if (GetMonitorInfo(h, ref mi))
                {
                    list.Add(string.Format("{0}|{1}|{2}|{3}|{4}|{5}",
                        mi.rcMonitor.Left,
                        mi.rcMonitor.Top,
                        mi.rcMonitor.Right - mi.rcMonitor.Left,
                        mi.rcMonitor.Bottom - mi.rcMonitor.Top,
                        mi.szDevice,
                        (mi.dwFlags & MONITORINFOF_PRIMARY) != 0 ? "1" : "0"));
                }
                return true;
            }, IntPtr.Zero);
            return list.ToArray();
        }

        public static IntPtr[] WindowsForProcess(int pid, string titleContains)
        {
            List<IntPtr> list = new List<IntPtr>();
            EnumWindows(delegate(IntPtr h, IntPtr l)
            {
                uint p;
                GetWindowThreadProcessId(h, out p);
                if (p == (uint)pid)
                {
                    StringBuilder sb = new StringBuilder(512);
                    GetWindowText(h, sb, 512);
                    if (sb.ToString().IndexOf(titleContains, StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        list.Add(h);
                    }
                }
                return true;
            }, IntPtr.Zero);
            return list.ToArray();
        }

        public static int[] Rect(IntPtr h)
        {
            RECT r;
            if (!GetWindowRect(h, out r)) return null;
            return new int[] { r.Left, r.Top, r.Right, r.Bottom };
        }

        public static bool IsVisible(IntPtr h) { return IsWindowVisible(h); }

        public static void Show(IntPtr h) { ShowWindow(h, 1); }

        public static bool Move(IntPtr h, int x, int y)
        {
            return SetWindowPos(h, IntPtr.Zero, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        }

        public static int LastError() { return Marshal.GetLastWin32Error(); }
    }
}
'@

if (-not ('PanelKeeper.Win32' -as [type])) { Add-Type -TypeDefinition $source -Language CSharp }
try { [void][PanelKeeper.Win32]::SetProcessDPIAware() } catch { }

# ---------------------------------------------------------------- logging
function Rotate-LogIfNeeded {
    try {
        if (-not (Test-Path -LiteralPath $script:LogPath)) { return }
        if ((Get-Item -LiteralPath $script:LogPath).Length -lt $script:LogLimit) { return }
        $previous = $script:LogPath + '.1'
        if (Test-Path -LiteralPath $previous) { Remove-Item -LiteralPath $previous -Force -ErrorAction SilentlyContinue }
        Move-Item -LiteralPath $script:LogPath -Destination $previous -Force -ErrorAction SilentlyContinue
    } catch { }
}

function Write-KLog([string]$message) {
    Rotate-LogIfNeeded
    $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $message
    try { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 } catch { }
}

# ---------------------------------------------------------------- monitor helpers
function Get-MonitorList {
    $list = @()
    $index = 0
    foreach ($entry in [PanelKeeper.Win32]::Monitors()) {
        $f = $entry -split '\|'
        $index++
        $list += [pscustomobject]@{
            Index    = $index
            X        = [int]$f[0]
            Y        = [int]$f[1]
            Width    = [int]$f[2]
            Height   = [int]$f[3]
            Device   = $f[4]
            Primary  = ($f[5] -eq '1')
            Resolution = ('{0}x{1}' -f $f[2], $f[3])
        }
    }
    return $list
}

function Get-TargetMonitor {
    $monitors = Get-MonitorList
    if ($monitors.Count -eq 0) { return $null }

    $device = ([string]$script:Cfg.TargetDevice).Trim()
    if ($device) {
        $short = $device -replace '^\\\\[.?]\\', '' -replace '^\\\\\.\\', ''
        foreach ($m in $monitors) {
            if ($m.Device -ieq $device) { return $m }
            if (($m.Device -replace '^\\\\\.\\', '') -ieq $short) { return $m }
        }
        return $null
    }

    $resolution = ([string]$script:Cfg.TargetResolution).Trim()
    if ($resolution) {
        foreach ($m in $monitors) {
            if ($m.Resolution -ieq $resolution) { return $m }
        }
        return $null
    }

    foreach ($m in $monitors) { if ($m.Primary) { return $m } }
    return $monitors[0]
}

function Resolve-AnchorPosition($monitor, [int]$windowWidth, [int]$windowHeight) {
    $anchor = [string]$script:Cfg.Anchor
    # 'Center' on its own is a valid shorthand for CenterCenter.
    if ($anchor -ieq 'Center' -or $anchor -ieq 'Middle') { $anchor = 'CenterCenter' }
    if ($anchor -notmatch '^(Top|Center|Bottom)(Left|Center|Right)$') { $anchor = 'TopLeft' }

    $vertical = 'Center'
    if ($anchor -like 'Top*')    { $vertical = 'Top' }
    if ($anchor -like 'Bottom*') { $vertical = 'Bottom' }

    $horizontal = 'Center'
    if ($anchor -like '*Left')  { $horizontal = 'Left' }
    if ($anchor -like '*Right') { $horizontal = 'Right' }

    $x = switch ($horizontal) {
        'Left'  { $monitor.X }
        'Right' { $monitor.X + $monitor.Width - $windowWidth }
        default { $monitor.X + [int](($monitor.Width - $windowWidth) / 2) }
    }
    $y = switch ($vertical) {
        'Top'    { $monitor.Y }
        'Bottom' { $monitor.Y + $monitor.Height - $windowHeight }
        default  { $monitor.Y + [int](($monitor.Height - $windowHeight) / 2) }
    }

    # Parentheses matter: the comma operator binds tighter than '+', so
    # @([int]$x + $ox, ...) would be parsed as $x + ($ox, $y) + ... and throw.
    return @(([int]$x + [int]$script:Cfg.OffsetX), ([int]$y + [int]$script:Cfg.OffsetY))
}

function Get-Windows {
    $procs = @(Get-Process -Name $script:Cfg.ProcessName -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return @() }
    $windows = @()
    foreach ($proc in $procs) { $windows += [PanelKeeper.Win32]::WindowsForProcess($proc.Id, $script:Cfg.WindowTitle) }
    return @($windows)
}

function Find-MonitorForRect($monitors, [int[]]$rect) {
    $cx = [int](($rect[0] + $rect[2]) / 2)
    $cy = [int](($rect[1] + $rect[3]) / 2)
    foreach ($m in $monitors) {
        if ($cx -ge $m.X -and $cx -lt ($m.X + $m.Width) -and $cy -ge $m.Y -and $cy -lt ($m.Y + $m.Height)) { return $m }
    }
    $best = $null
    $bestArea = 0
    foreach ($m in $monitors) {
        $left   = [Math]::Max($rect[0], $m.X)
        $top    = [Math]::Max($rect[1], $m.Y)
        $right  = [Math]::Min($rect[2], $m.X + $m.Width)
        $bottom = [Math]::Min($rect[3], $m.Y + $m.Height)
        if ($right -gt $left -and $bottom -gt $top) {
            $area = ($right - $left) * ($bottom - $top)
            if ($area -gt $bestArea) { $bestArea = $area; $best = $m }
        }
    }
    if ($best) { return $best }
    return $monitors[0]
}

function Format-ConfigValue($value) {
    if ($value -is [bool]) { if ($value) { return '$true' } else { return '$false' } }
    if ($value -is [int] -or $value -is [long]) { return ([string]$value) }
    return ("'{0}'" -f ([string]$value -replace "'", "''"))
}

function Save-Config([hashtable]$values, [string]$path) {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# panel-keeper.config.psd1')
    $lines.Add(('# Written {0} by panel-keeper.ps1 -Learn.' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    $lines.Add('# See README.md for every key. Command line parameters override this file.')
    $lines.Add('')
    $lines.Add('@{')
    foreach ($key in $ConfigKeyOrder) {
        if (-not $values.ContainsKey($key)) { continue }
        $lines.Add(('    {0,-16} = {1}' -f $key, (Format-ConfigValue $values[$key])))
    }
    $lines.Add('}')
    $lines.Add('')
    Set-Content -LiteralPath $path -Value $lines -Encoding UTF8
}

# ---------------------------------------------------------------- modes
if ($List) {
    Write-Output 'Monitors:'
    foreach ($m in Get-MonitorList) {
        $tag = ''
        if ($m.Primary) { $tag = '  (primary)' }
        Write-Output ('  #{0}  {1,-11} {2,-11} {3}{4}' -f $m.Index, ('{0},{1}' -f $m.X, $m.Y), $m.Resolution, $m.Device, $tag)
    }
    Write-Output ''
    Write-Output ('Windows ({0} / *{1}*):' -f $script:Cfg.ProcessName, $script:Cfg.WindowTitle)
    $found = $false
    foreach ($hWnd in (Get-Windows)) {
        $rect = [PanelKeeper.Win32]::Rect($hWnd)
        if (-not $rect) { continue }
        $found = $true
        Write-Output ('  hwnd {0}  at ({1},{2})  size {3}x{4}  visible={5}' -f $hWnd, $rect[0], $rect[1], ($rect[2]-$rect[0]), ($rect[3]-$rect[1]), [PanelKeeper.Win32]::IsVisible($hWnd))
    }
    if (-not $found) { Write-Output '  (none - is the application running?)' }
    Write-Output ''
    Write-Output ('Configured: TargetResolution={0} TargetDevice={1} Anchor={2} Offset=({3},{4})' -f $script:Cfg.TargetResolution, $script:Cfg.TargetDevice, $script:Cfg.Anchor, $script:Cfg.OffsetX, $script:Cfg.OffsetY)
    exit 0
}

if ($Learn) {
    $monitors = Get-MonitorList
    Write-Output 'Monitors:'
    foreach ($m in $monitors) {
        $tag = ''
        if ($m.Primary) { $tag = '  (primary)' }
        Write-Output ('  #{0}  {1,-11} {2,-11} {3}{4}' -f $m.Index, ('{0},{1}' -f $m.X, $m.Y), $m.Resolution, $m.Device, $tag)
    }
    Write-Output ''

    $windows = Get-Windows
    if ($windows.Count -eq 0) {
        Write-Output ('ERROR: no {0} window matching *{1}* - start the application first.' -f $script:Cfg.ProcessName, $script:Cfg.WindowTitle)
        exit 1
    }

    Write-Output 'Drag the window to where you want it (any monitor), then come back here.'
    try { Read-Host 'Press Enter when it is in place' | Out-Null } catch { }

    $hWnd = $windows[0]
    $rect = [PanelKeeper.Win32]::Rect($hWnd)
    if (-not $rect) { Write-Output 'ERROR: could not read the window position.'; exit 1 }

    $monitor = Find-MonitorForRect -monitors $monitors -rect $rect
    $offsetX = $rect[0] - $monitor.X
    $offsetY = $rect[1] - $monitor.Y

    $values = @{}
    foreach ($key in $Defaults.Keys) { $values[$key] = $script:Cfg[$key] }
    $values['TargetResolution'] = $monitor.Resolution
    $values['TargetDevice']     = ''
    $values['Anchor']           = 'TopLeft'
    $values['OffsetX']          = [int]$offsetX
    $values['OffsetY']          = [int]$offsetY

    Save-Config -values $values -path $ConfigPath

    Write-Output ''
    Write-Output ('Saved to {0}' -f $ConfigPath)
    Write-Output ('  TargetResolution = ''{0}''' -f $monitor.Resolution)
    Write-Output ('  Anchor           = ''TopLeft''')
    Write-Output ('  OffsetX/Y        = {0}, {1}' -f $offsetX, $offsetY)
    Write-Output ('  Window size      = {0}x{1}' -f ($rect[2]-$rect[0]), ($rect[3]-$rect[1]))

    $sameResolution = @($monitors | Where-Object { $_.Resolution -eq $monitor.Resolution })
    if ($sameResolution.Count -gt 1) {
        Write-Output ''
        Write-Output ('NOTE: {0} monitors share the resolution {1}. If the window lands on the wrong one,' -f $sameResolution.Count, $monitor.Resolution)
        Write-Output ('      pin it by device name instead: TargetDevice = ''{0}''' -f $monitor.Device)
        Write-Output '      (device names can change after KVM switches, so prefer resolution when possible).'
    }
    exit 0
}

# ---------------------------------------------------------------- single instance
if (-not $Once -and -not $NoMutex) {
    try {
        $script:Mutex = New-Object System.Threading.Mutex($false, 'Local\AIDA64-Panel-Keeper')
        if (-not $script:Mutex.WaitOne(0)) { exit 0 }
    } catch { }
}

# ---------------------------------------------------------------- one tick
function Invoke-KeeperTick {
    # Back off after a failed move: never retry (and never log) more than once a minute,
    # otherwise a persistent permission problem would write 40k identical lines a day.
    if ($script:RetryAfter -and (Get-Date) -lt $script:RetryAfter) {
        return [pscustomobject]@{ Changed = $false; Text = $script:LastFailureText }
    }

    $target = Get-TargetMonitor
    if (-not $target) {
        $selector = $script:Cfg.TargetDevice
        if (-not $selector) { $selector = $script:Cfg.TargetResolution }
        $script:BadTicks = 0
        return [pscustomobject]@{ Changed = $true; Text = ("target monitor '{0}' not connected - waiting" -f $selector) }
    }

    $windows = Get-Windows
    if ($windows.Count -eq 0) {
        $script:BadTicks = 0
        return [pscustomobject]@{ Changed = $true; Text = ("target {0} {1} at ({2},{3}) ok, no '{4}' window - waiting" -f $target.Device, $target.Resolution, $target.X, $target.Y, $script:Cfg.WindowTitle) }
    }

    $pending = @()
    $where   = @()
    $expect  = @()
    $failure = $null

    foreach ($hWnd in $windows) {
        if ($script:Cfg.ShowIfHidden -and -not [PanelKeeper.Win32]::IsVisible($hWnd)) {
            [PanelKeeper.Win32]::Show($hWnd)
            Write-KLog ("window was hidden -> shown (hwnd {0})" -f $hWnd)
        }
        $rect = [PanelKeeper.Win32]::Rect($hWnd)
        if (-not $rect) { continue }
        $w = $rect[2] - $rect[0]
        $h = $rect[3] - $rect[1]
        $pos = Resolve-AnchorPosition -monitor $target -windowWidth $w -windowHeight $h
        $where  += ("({0},{1})" -f $rect[0], $rect[1])
        $expect += ("({0},{1})" -f $pos[0], $pos[1])
        if ($rect[0] -ne $pos[0] -or $rect[1] -ne $pos[1]) { $pending += ,@($hWnd, $rect[0], $rect[1], $pos[0], $pos[1]) }
    }

    if ($where.Count -eq 0) {
        $script:BadTicks = 0
        return [pscustomobject]@{ Changed = $true; Text = 'window exists but its rectangle is unreadable - waiting' }
    }

    if ($pending.Count -eq 0) {
        $script:BadTicks = 0
        $script:RetryAfter = $null
        return [pscustomobject]@{ Changed = $false; Text = ("in place on {0} ({1}), window {2}" -f $target.Device, ($expect -join ','), ($where -join ',')) }
    }

    # Ride out the transient window while Windows re-enumerates displays.
    $script:BadTicks++
    if ($script:BadTicks -lt [int]$script:Cfg.SettleTicks) {
        return [pscustomobject]@{ Changed = $true; Text = ("misaligned (settling {0}/{1}) target {2} {3}, expect {4} window {5}" -f $script:BadTicks, $script:Cfg.SettleTicks, $target.Device, $target.Resolution, ($expect -join ','), ($where -join ',')) }
    }

    $moved = 0
    foreach ($item in $pending) {
        if ([PanelKeeper.Win32]::Move($item[0], $item[3], $item[4])) {
            $moved++
            Write-KLog ("moved hwnd {0}: ({1},{2}) -> ({3},{4}) anchor={5}" -f $item[0], $item[1], $item[2], $item[3], $item[4], $script:Cfg.Anchor)
        }
        else {
            $failure = [PanelKeeper.Win32]::LastError()
        }
    }

    if ($null -ne $failure) {
        $script:BadTicks = 0
        $script:LastFailureText = ("move FAILED win32={0} (are both processes at the same elevation? retrying every 60s) target {1} ({2}) window {3}" -f $failure, $target.Device, ($expect -join ','), ($where -join ','))
        $script:RetryAfter = (Get-Date).AddSeconds(60)
        return [pscustomobject]@{ Changed = $true; Text = $script:LastFailureText }
    }

    $script:BadTicks = 0
    $script:RetryAfter = $null
    return [pscustomobject]@{ Changed = $true; Text = ("now in place on {0} ({1})" -f $target.Device, ($expect -join ',')) }
}

# ---------------------------------------------------------------- main
$elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$script:BadTicks = 0
$script:RetryAfter = $null
$script:LastFailureText = ''

Write-KLog ("keeper started: interval={0}s monitor='{1}' device='{2}' anchor={3} offset=({4},{5}) process={6} window=*{7}* heartbeat={8}s logLimit={9}KB elevated={10} monitors=[{11}]" -f `
    $script:Cfg.IntervalSeconds, $script:Cfg.TargetResolution, $script:Cfg.TargetDevice, $script:Cfg.Anchor, $script:Cfg.OffsetX, $script:Cfg.OffsetY,
    $script:Cfg.ProcessName, $script:Cfg.WindowTitle, $script:Cfg.HeartbeatSeconds, $script:Cfg.MaxLogKB, $elevated, ([PanelKeeper.Win32]::Monitors() -join ' ; '))

if ($Once) {
    $tick = Invoke-KeeperTick
    Write-KLog ("once: " + $tick.Text)
    Write-Output $tick.Text
    exit 0
}

$lastText = ''
$lastBeat = Get-Date
while ($true) {
    try {
        $tick = Invoke-KeeperTick
        $now  = Get-Date
        if ($tick.Text -ne $lastText -or ($now - $lastBeat).TotalSeconds -ge [int]$script:Cfg.HeartbeatSeconds) {
            $uptime = $now - $script:Started
            Write-KLog ("{0}  (uptime {1:hh\:mm\:ss})" -f $tick.Text, $uptime)
            $lastText = $tick.Text
            $lastBeat = $now
        }
    }
    catch {
        Write-KLog ("keeper error: " + $_.Exception.Message)
        $lastBeat = Get-Date
    }
    Start-Sleep -Seconds ([int]$script:Cfg.IntervalSeconds)
}
