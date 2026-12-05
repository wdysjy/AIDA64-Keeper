# uninstall.ps1 - removes the AIDA64 Panel Keeper scheduled task.
# Self-elevates (one UAC prompt).

[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'AIDA64-Panel-Keeper'),
    [string]$TaskName = 'AIDA64 Panel Keeper',
    [switch]$Purge
)

$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath),
        '-InstallDir', ('"{0}"' -f $InstallDir), '-TaskName', ('"{0}"' -f $TaskName)
    )
    if ($Purge) { $arguments += '-Purge' }
    Write-Host 'Requesting administrator rights (UAC prompt)...'
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments | Out-Null
    exit
}

Write-Host ("Removing scheduled task: {0}" -f $TaskName)
$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task) {
    if ($task.State -eq 'Running') { Stop-ScheduledTask -TaskName $TaskName; Start-Sleep -Seconds 2 }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host '  task removed'
}
else {
    Write-Host '  task was not registered'
}

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.CommandLine -and $_.CommandLine -like '*panel-keeper.ps1*' -and $_.ProcessId -ne $PID) {
        Write-Host ("  killing keeper process {0}" -f $_.ProcessId)
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

if ($Purge) {
    if (Test-Path -LiteralPath $InstallDir) {
        Write-Host ("Purging {0}" -f $InstallDir)
        Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
else {
    Write-Host ("Install folder kept: {0}" -f $InstallDir)
    Write-Host '  (re-run with -Purge to delete it, including the logs)'
}

Write-Host ''
Write-Host 'Done. The AIDA64 SensorPanel is no longer repositioned automatically.'
try { Read-Host 'Press Enter to close' | Out-Null } catch { }
