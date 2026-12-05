# install.ps1 - installs / upgrades AIDA64 Panel Keeper.
# Self-elevates (one UAC prompt), then:
#   1. stops any running keeper,
#   2. copies the scripts to the install folder,
#   3. runs a one-shot pre-flight check,
#   4. registers the scheduled task,
#   5. starts it and prints the log tail.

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

# --- locate sources ----------------------------------------------------------
$sourceDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
$sourceScript = Join-Path $sourceDir 'panel-keeper.ps1'
$sourceConfig = Join-Path $sourceDir 'panel-keeper.config.psd1'

if (-not (Test-Path -LiteralPath $sourceScript)) {
    throw "panel-keeper.ps1 not found in $sourceDir - run install.cmd from the repository root."
}

Write-Host '=========================================='
Write-Host ' AIDA64 Panel Keeper - installer'
Write-Host '=========================================='
Write-Host ("Install folder : {0}" -f $InstallDir)
Write-Host ("Scheduled task : {0}" -f $TaskName)
Write-Host ''

# --- stop the old instance ---------------------------------------------------
$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existing -and $existing.State -eq 'Running') {
    Write-Host 'Stopping the running keeper...'
    Stop-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 2
}

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.CommandLine -and $_.CommandLine -like '*panel-keeper.ps1*' -and $_.ProcessId -ne $PID) {
        Write-Host ("  killing stray keeper (pid {0})" -f $_.ProcessId)
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

# --- deploy ------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}

$keeper = Join-Path $InstallDir 'panel-keeper.ps1'
$config = Join-Path $InstallDir 'panel-keeper.config.psd1'

Copy-Item -LiteralPath $sourceScript -Destination $keeper -Force
Write-Host ("Deployed script : {0}" -f $keeper)

# Never overwrite a config the user already edited - only seed it on first install.
if (Test-Path -LiteralPath $sourceConfig) {
    if (Test-Path -LiteralPath $config) {
        Write-Host ("Kept existing config: {0}" -f $config)
    }
    else {
        Copy-Item -LiteralPath $sourceConfig -Destination $config -Force
        Write-Host ("Deployed config : {0}" -f $config)
    }
}

# --- pre-flight --------------------------------------------------------------
Write-Host ''
Write-Host '--- pre-flight check (-Once) ---'
$preFlight = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $keeper -Once 2>&1
$preFlight | ForEach-Object { Write-Host ("  " + $_) }
if ($LASTEXITCODE -ne 0) {
    throw "Pre-flight check failed (exit $LASTEXITCODE). Nothing was registered."
}

# --- register ----------------------------------------------------------------
$user = '{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME

$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument ('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $keeper)

$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
$trigger.Delay = 'PT20S'

$taskPrincipal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest

$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Principal $taskPrincipal -Settings $settings -Force | Out-Null
Write-Host ''
Write-Host ("Registered task: {0}" -f $TaskName)

# --- start and verify --------------------------------------------------------
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 5

$task = Get-ScheduledTask -TaskName $TaskName
$info = Get-ScheduledTaskInfo -TaskName $TaskName
Write-Host ("Task state    : {0}   last result: 0x{1:X}   (0x41301 = still running, expected)" -f $task.State, $info.LastTaskResult)

$log = Join-Path $InstallDir 'panel-keeper.log'
Write-Host ''
Write-Host 'Recent log:'
if (Test-Path -LiteralPath $log) {
    Get-Content -LiteralPath $log -Tail 10 | ForEach-Object { Write-Host ("  " + $_) }
}
else {
    Write-Host '  (no log yet - check again in a few seconds)'
}

Write-Host ''
Write-Host 'Done. Switch displays a few times and re-check the log.'
Write-Host 'Different monitor or a panel smaller than the screen? Run learn.cmd to calibrate.'
Write-Host ('To uninstall: run uninstall.cmd, or Unregister-ScheduledTask -TaskName "{0}"' -f $TaskName)
try { Read-Host 'Press Enter to close' | Out-Null } catch { }
