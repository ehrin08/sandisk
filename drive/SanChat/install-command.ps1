# Run once on a PC (from the flash drive) to get the `san` command in any cmd/PowerShell window.
# No admin needed; only affects the current user. Undo with uninstall-command.ps1. ASCII only.

$ErrorActionPreference = 'Stop'
$Here   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Letter = Split-Path -Qualifier $Here
$Bin    = Join-Path $env:LOCALAPPDATA 'SanChat\bin'

$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$Letter'"
if (-not $disk -or $disk.DriveType -ne 2) {
    Write-Host "Run this from the flash drive itself (found $Letter, which isn't a removable drive)." -ForegroundColor Red
    exit 1
}

# remove the old `ej` command (from before the rename to San)
$OldBin = Join-Path $env:LOCALAPPDATA 'EJChat\bin'
$up = [Environment]::GetEnvironmentVariable('Path', 'User')
$keep = @($up -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ine $OldBin })
if ($keep.Count -ne @($up -split ';' | Where-Object { $_ }).Count) { [Environment]::SetEnvironmentVariable('Path', ($keep -join ';'), 'User') }
Remove-Item $OldBin -Recurse -Force -ErrorAction SilentlyContinue
$OldDir = Join-Path $env:LOCALAPPDATA 'EJChat'
if ((Test-Path $OldDir) -and -not (Get-ChildItem $OldDir -Force)) { Remove-Item $OldDir -Force }

New-Item -ItemType Directory -Force $Bin | Out-Null
@{ label = $disk.VolumeName; serial = $disk.VolumeSerialNumber } | ConvertTo-Json |
    Set-Content (Join-Path $Bin 'drive.json') -Encoding ASCII

Set-Content (Join-Path $Bin 'san.cmd') -Encoding ASCII -Value @'
@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0san-launch.ps1" %*
'@

Set-Content (Join-Path $Bin 'san-launch.ps1') -Encoding ASCII -Value @'
# Finds the San flash drive (whatever letter it got) and runs SanChat\ask.ps1 from it.
$cfg = Get-Content (Join-Path $PSScriptRoot 'drive.json') -Raw | ConvertFrom-Json
$drive = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' -ErrorAction SilentlyContinue |
    Where-Object { $_.VolumeName -eq $cfg.label -and $_.VolumeSerialNumber -eq $cfg.serial } |
    Select-Object -First 1 -ExpandProperty DeviceID
if (-not $drive) { Write-Host "  San's flash drive isn't plugged in." -ForegroundColor Yellow; exit 1 }
$ask = Join-Path $drive 'SanChat\ask.ps1'
if (-not (Test-Path $ask)) { Write-Host "  San Chat isn't on the drive ($ask missing)." -ForegroundColor Yellow; exit 1 }
& $ask @args
'@

# add to the user PATH (once)
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($userPath -split ';' | Where-Object { $_ })
if (-not ($parts | Where-Object { $_.TrimEnd('\') -ieq $Bin })) {
    [Environment]::SetEnvironmentVariable('Path', (($parts + $Bin) -join ';'), 'User')
}

Write-Host ''
Write-Host '  The san command is installed.' -ForegroundColor Green
Write-Host '  Open a NEW cmd or PowerShell window and try:' -ForegroundColor Green
Write-Host '     san what time is it' -ForegroundColor Yellow
Write-Host '     san cmd find files bigger than 1GB in Downloads' -ForegroundColor Yellow
Write-Host '     san            (opens the full chat)' -ForegroundColor Yellow
Write-Host '  To remove it later, run "Remove san command.bat".' -ForegroundColor DarkGray
