# San Chat watcher - runs hidden at logon (installed by install-watcher.ps1).
# Waits for the San flash drive to be plugged in, then opens San Chat from it.
# Only reacts to the exact drive recorded at install time (label + volume serial),
# so a different stick that happens to be named "San" can't run code on this PC.

$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = Get-Content (Join-Path $Dir 'watcher.json') -Raw | ConvertFrom-Json

# one watcher at a time
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\SanChatWatcher', [ref]$created)
if (-not $created) { exit }

function Find-SanDrive {
    Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' -ErrorAction SilentlyContinue |
        Where-Object { $_.VolumeName -eq $cfg.label -and $_.VolumeSerialNumber -eq $cfg.serial } |
        Select-Object -First 1 -ExpandProperty DeviceID
}

# If the drive is already in at logon, don't pop; wait for the next plug-in.
$launched = [bool](Find-SanDrive)

Register-WmiEvent -Query 'SELECT * FROM Win32_VolumeChangeEvent' -SourceIdentifier 'SanVolume' | Out-Null

while ($true) {
    $e = Wait-Event -SourceIdentifier 'SanVolume'
    Remove-Event -EventIdentifier $e.EventIdentifier
    Start-Sleep -Milliseconds 800            # let Windows finish mounting
    Get-Event -SourceIdentifier 'SanVolume' -ErrorAction SilentlyContinue | Remove-Event   # collapse bursts

    $drive = Find-SanDrive
    if (-not $drive) { $launched = $false; continue }   # unplugged -> re-arm
    if ($launched) { continue }

    $chat = Join-Path $drive 'SanChat\chat.ps1'
    if (Test-Path $chat) {
        $launched = $true
        Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" `
            -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$chat`""
    }
}
