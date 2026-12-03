# Run once on a PC (from the flash drive) to get the `ej` command in any cmd/PowerShell window.
# No admin needed; only affects the current user. Undo with uninstall-command.ps1. ASCII only.

$ErrorActionPreference = 'Stop'
$Here   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Letter = Split-Path -Qualifier $Here
$Bin    = Join-Path $env:LOCALAPPDATA 'EJChat\bin'

$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$Letter'"
if (-not $disk -or $disk.DriveType -ne 2) {
    Write-Host "Run this from the flash drive itself (found $Letter, which isn't a removable drive)." -ForegroundColor Red
    exit 1
}

New-Item -ItemType Directory -Force $Bin | Out-Null
@{ label = $disk.VolumeName; serial = $disk.VolumeSerialNumber } | ConvertTo-Json |
    Set-Content (Join-Path $Bin 'drive.json') -Encoding ASCII

Set-Content (Join-Path $Bin 'ej.cmd') -Encoding ASCII -Value @'
@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0ej-launch.ps1" %*
'@

Set-Content (Join-Path $Bin 'ej-launch.ps1') -Encoding ASCII -Value @'
# Finds the EJ flash drive (whatever letter it got) and runs EJChat\ask.ps1 from it.
$cfg = Get-Content (Join-Path $PSScriptRoot 'drive.json') -Raw | ConvertFrom-Json
$drive = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' -ErrorAction SilentlyContinue |
    Where-Object { $_.VolumeName -eq $cfg.label -and $_.VolumeSerialNumber -eq $cfg.serial } |
    Select-Object -First 1 -ExpandProperty DeviceID
if (-not $drive) { Write-Host "  EJ's flash drive isn't plugged in." -ForegroundColor Yellow; exit 1 }
$ask = Join-Path $drive 'EJChat\ask.ps1'
if (-not (Test-Path $ask)) { Write-Host "  EJ Chat isn't on the drive ($ask missing)." -ForegroundColor Yellow; exit 1 }
& $ask @args
'@

# add to the user PATH (once)
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($userPath -split ';' | Where-Object { $_ })
if (-not ($parts | Where-Object { $_.TrimEnd('\') -ieq $Bin })) {
    [Environment]::SetEnvironmentVariable('Path', (($parts + $Bin) -join ';'), 'User')
}

Write-Host ''
Write-Host '  The ej command is installed.' -ForegroundColor Green
Write-Host '  Open a NEW cmd or PowerShell window and try:' -ForegroundColor Green
Write-Host '     ej what time is it' -ForegroundColor Yellow
Write-Host '     ej cmd find files bigger than 1GB in Downloads' -ForegroundColor Yellow
Write-Host '     ej            (opens the full chat)' -ForegroundColor Yellow
Write-Host '  To remove it later, run "Remove ej command.bat".' -ForegroundColor DarkGray
