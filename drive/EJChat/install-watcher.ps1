# Run this once on a PC (from the flash drive) so EJ Chat pops up whenever
# this drive is plugged in. No admin needed; only affects the current user.
# Undo with uninstall-watcher.ps1.

$ErrorActionPreference = 'Stop'
$Here    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Letter  = Split-Path -Qualifier $Here
$Target  = Join-Path $env:LOCALAPPDATA 'EJChat'
$Startup = [Environment]::GetFolderPath('Startup')
$Link    = Join-Path $Startup 'EJ Chat Watcher.lnk'

$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$Letter'"
if (-not $disk -or $disk.DriveType -ne 2) {
    Write-Host "Run this from the flash drive itself (found $Letter, which isn't a removable drive)." -ForegroundColor Red
    Read-Host 'Press Enter to close'; exit 1
}

# stop an older watcher if one is running
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*EJChat\watcher.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

New-Item -ItemType Directory -Force $Target | Out-Null
Copy-Item (Join-Path $Here 'watcher.ps1') $Target -Force
@{ label = $disk.VolumeName; serial = $disk.VolumeSerialNumber } | ConvertTo-Json |
    Set-Content (Join-Path $Target 'watcher.json') -Encoding ASCII

# wscript launcher = truly hidden (no console flash, even with Windows Terminal as default)
$ps  = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
$vbs = Join-Path $Target 'watcher.vbs'
$cmd = '"' + $ps + '" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + (Join-Path $Target 'watcher.ps1') + '"'
Set-Content $vbs -Encoding ASCII -Value ('CreateObject("WScript.Shell").Run "' + $cmd.Replace('"', '""') + '", 0, False')

$sh = New-Object -ComObject WScript.Shell
$lnk = $sh.CreateShortcut($Link)
$lnk.TargetPath = "$env:WINDIR\System32\wscript.exe"
$lnk.Arguments = '"' + $vbs + '"'
$lnk.Description = 'Opens EJ Chat when the EJ flash drive is plugged in'
$lnk.Save()

Start-Process "$env:WINDIR\System32\wscript.exe" -ArgumentList ('"' + $vbs + '"')

Write-Host ''
Write-Host "  Watcher installed for drive '$($disk.VolumeName)' (serial $($disk.VolumeSerialNumber))." -ForegroundColor Green
Write-Host '  Unplug and re-plug the drive: EJ Chat should pop up.' -ForegroundColor Green
Write-Host '  To remove it later, run uninstall-watcher.ps1.' -ForegroundColor DarkGray
