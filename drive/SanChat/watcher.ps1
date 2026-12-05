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

# Reminders on the drive (SanChat\memory\reminders.json) that came due while San is closed.
# San itself shows them while it's open (it holds the Local\SanChatOpen mutex).
function Show-SanDueReminders {
    try {
        $m = $null
        if ([System.Threading.Mutex]::TryOpenExisting('Local\SanChatOpen', [ref]$m)) { $m.Dispose(); return }
        $drive = Find-SanDrive
        if (-not $drive) { return }
        $path = Join-Path $drive 'SanChat\memory\reminders.json'
        if (-not (Test-Path $path)) { return }
        $list = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json   # assign first: PS 5.1 pipeline quirk
        $list = @($list)
        $now = Get-Date
        $due = @($list | Where-Object { $_ -and -not $_.done -and ([datetime]::Parse([string]$_.due, $null, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() -le $now) })
        if ($due.Count -eq 0) { return }
        foreach ($r in $due) { $r.done = $true }
        [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject @($list) -Depth 5), (New-Object System.Text.UTF8Encoding $false))
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $tray = New-Object System.Windows.Forms.NotifyIcon
        $ico = Join-Path $drive 'SanChat\san.ico'
        $tray.Icon = if (Test-Path $ico) { New-Object System.Drawing.Icon $ico } else { [System.Drawing.SystemIcons]::Information }
        $tray.Text = 'San Chat'
        $tray.Visible = $true
        foreach ($r in $due) {
            $tray.ShowBalloonTip(10000, 'San reminder', [string]$r.text, [System.Windows.Forms.ToolTipIcon]::Info)
            Start-Sleep -Seconds 6
        }
        Start-Sleep -Seconds 4
        $tray.Visible = $false; $tray.Dispose()
    } catch {}
}

while ($true) {
    $e = Wait-Event -SourceIdentifier 'SanVolume' -Timeout 30
    if (-not $e) { Show-SanDueReminders; continue }   # no plug/unplug for 30 s: check reminders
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
