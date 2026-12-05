# learn.ps1 - re-calibrates the keeper for your own monitor / panel size.
#
# Stops the keeper, lets you drag the window where you want it, saves the matching
# monitor size + anchor + offset into panel-keeper.config.psd1, then restarts the task.
# Self-elevates (one UAC prompt).

[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'AIDA64-Panel-Keeper'),
    [string]$TaskName = 'AIDA64 Panel Keeper'
)

$ErrorActionPreference = 'Stop'

# --- elevation ---------------------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Requesting administrator rights (UAC prompt)...'
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath),
        '-InstallDir', ('"{0}"' -f $InstallDir), '-TaskName', ('"{0}"' -f $TaskName)
    )
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments | Out-Null
    exit
}

$keeper = Join-Path $InstallDir 'panel-keeper.ps1'
$config = Join-Path $InstallDir 'panel-keeper.config.psd1'

if (-not (Test-Path -LiteralPath $keeper)) {
    throw "panel-keeper.ps1 not found in $InstallDir - run install.cmd first."
}

Write-Host '=========================================='
Write-Host ' AIDA64 Panel Keeper - calibration'
Write-Host '=========================================='
Write-Host ''
Write-Host 'The keeper is being stopped so it does not fight you while you drag the window.'
Write-Host ''

$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task -and $task.State -eq 'Running') {
    Stop-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 2
}

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.CommandLine -and $_.CommandLine -like '*panel-keeper.ps1*' -and $_.ProcessId -ne $PID) {
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

# --- interactive capture -----------------------------------------------------
$exitCode = 0
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $keeper -Learn -ConfigPath $config
if ($LASTEXITCODE -ne 0) { $exitCode = $LASTEXITCODE }

# --- restart -----------------------------------------------------------------
if ($task) {
    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 4
    $info = Get-ScheduledTaskInfo -TaskName $TaskName
    Write-Host ''
    Write-Host ("Task restarted: state={0} result=0x{1:X}" -f (Get-ScheduledTask -TaskName $TaskName).State, $info.LastTaskResult)
}

Write-Host ''
Write-Host 'Current config:'
if (Test-Path -LiteralPath $config) {
    Get-Content -LiteralPath $config | Where-Object { $_ -match '=' } | ForEach-Object { Write-Host ('  ' + $_.Trim()) }
}

$log = Join-Path $InstallDir 'panel-keeper.log'
if (Test-Path -LiteralPath $log) {
    Write-Host ''
    Write-Host 'Recent log:'
    Get-Content -LiteralPath $log -Tail 6 | ForEach-Object { Write-Host ('  ' + $_) }
}

Write-Host ''
try { Read-Host 'Press Enter to close' | Out-Null } catch { }
exit $exitCode
