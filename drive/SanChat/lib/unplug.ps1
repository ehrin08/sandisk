# San Chat - notices when the flash drive is pulled out, hides the chat and waits for it to come back. ASCII only.

$script:SanUnplugged  = ([string][char]1) + 'unplugged'   # what Read-SanInput returns when the drive goes away
$script:SanReminderSignal = ([string][char]1) + 'reminder' # ... and when a reminder comes due
$script:SanVolume     = $null    # @{ serial; label } of the drive San started from
$script:SanUnsaved    = $false   # the last turn couldn't be saved (drive gone mid-reply)
$script:SanDriveGone  = $false   # closing without the drive: don't try to write to it
$script:PausedHandle  = $null    # named handle that tells a second San window "I'm waiting, don't open"
$script:PausedUntil   = [datetime]::MinValue
$script:PausedName    = 'Local\SanChatPaused'

function Get-SanVolumeId([string]$root) {
    try {
        $d = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $root.Substring(0, 2)) -ErrorAction Stop
        if ($d -and $d.VolumeSerialNumber) { return @{ serial = [string]$d.VolumeSerialNumber; label = [string]$d.VolumeName } }
    } catch {}
    return $null
}

function Initialize-SanPresence { $script:SanVolume = Get-SanVolumeId $DriveRoot }

# Cheap check, run about once a second while San waits for you to type.
function Test-SanDriveHere {
    try { return [IO.Directory]::Exists((Join-Path $Here 'lib')) } catch { return $false }
}

# Run while San waits for input: returns a signal for Read-SanInput, or $null.
# Also lets go of the "paused" handle once San has been back for a while.
function Update-SanPresence {
    if ($script:PausedHandle -and (Get-Date) -gt $script:PausedUntil) { $script:PausedHandle.Dispose(); $script:PausedHandle = $null }
    if (-not (Test-SanDriveHere)) { return $script:SanUnplugged }
    if ((Get-Command Test-SanReminderDue -ErrorAction SilentlyContinue) -and (Test-SanReminderDue)) { return $script:SanReminderSignal }
    return $null
}

# Where San's folder sits under the drive root, e.g. "SanChat".
function Get-SanRelHere {
    if ($Here.StartsWith($DriveRoot, [StringComparison]::OrdinalIgnoreCase)) { return $Here.Substring($DriveRoot.Length) }
    return 'SanChat'
}

# The root (e.g. "E:\") the same drive is mounted at now, or $null.
function Find-SanDriveRoot {
    $rel = Get-SanRelHere
    if ($script:SanVolume) {
        $disks = @(Get-CimInstance Win32_LogicalDisk -ErrorAction SilentlyContinue |
            Where-Object { $_.VolumeSerialNumber -eq $script:SanVolume.serial })
        # the old letter first, then any other letter that has San on it
        $roots = @($disks | ForEach-Object { $_.DeviceID + '\' } | Sort-Object { $_ -ne $DriveRoot })
        foreach ($root in $roots) {
            if (Test-Path (Join-Path (Join-Path $root $rel) 'chat.ps1')) { return $root }
        }
        return $null
    }
    if (Test-SanDriveHere) { return $DriveRoot }
    return $null
}

# True if another San window is waiting for its drive (the watcher just reopened San because it came back).
function Test-SanOtherWindowPaused {
    $h = $null
    try {
        if ([System.Threading.EventWaitHandle]::TryOpenExisting($script:PausedName, [ref]$h)) { $h.Dispose(); return $true }
    } catch {}
    return $false
}

# Hides the chat and waits. Returns the drive root when it's back, or $null (Esc, or 10 minutes passed).
function Wait-SanDriveBack([int]$minutes = 10) {
    if (-not $script:PausedHandle) {
        try { $script:PausedHandle = New-Object System.Threading.EventWaitHandle ($false, [System.Threading.EventResetMode]::ManualReset, $script:PausedName) } catch {}
    }
    $script:PausedUntil = [datetime]::MaxValue
    Clear-Host
    Write-Host ''
    Write-Host '  San is paused: the flash drive was unplugged.' -ForegroundColor Yellow
    Write-Dim 'Plug it back in and I''ll pick up where we left off.'
    Write-Dim ('Esc closes now. This window closes by itself in {0} minutes.' -f $minutes)
    $deadline = (Get-Date).AddMinutes($minutes)
    $root = $null
    while ((Get-Date) -lt $deadline) {
        while ($k = Read-SanKeyNow) { if ($k -eq 'Escape') { $deadline = Get-Date; break } }
        if ((Get-Date) -ge $deadline) { break }
        $root = Find-SanDriveRoot
        if ($root) { break }
        Start-Sleep -Milliseconds 1000
    }
    # keep telling new San windows "I've got this" for a bit, so the watcher's pop-up steps aside
    $script:PausedUntil = (Get-Date).AddSeconds(30)
    return $root
}

# Re-shows the last couple of exchanges after a pause.
function Show-SanRecap($cfg, $history) {
    $turns = @($history | Where-Object { Get-SanPartText $_ })
    if ($turns.Count -eq 0) { return }
    Write-Dim 'where we left off:'
    foreach ($m in ($turns | Select-Object -Last 4)) {
        $t = ((Get-SanPartText $m) -replace '\s+', ' ').Trim()
        if ($t.Length -gt 160) { $t = $t.Substring(0, 157) + '...' }
        $who = if ($m.role -eq 'user') { $cfg.user_name } else { $cfg.bot_name }
        Write-Dim ('{0}: {1}' -f $who, $t)
    }
}

# The drive came back at a different letter: save the chat there and restart San from it, in this window.
function Restart-SanFrom([string]$root, $cfg, $history) {
    $newHere = Join-Path $root (Get-SanRelHere)
    if ($cfg.memory) {
        $old = $script:RecentPath; $oldDir = $script:MemDir
        try {
            $script:MemDir = Join-Path $newHere 'memory'
            $script:RecentPath = Join-Path $script:MemDir 'recent.json'
            Save-RecentTurns $cfg $history
        } catch {} finally { $script:RecentPath = $old; $script:MemDir = $oldDir }
    }
    if ($script:PausedHandle) { $script:PausedHandle.Dispose(); $script:PausedHandle = $null }
    Write-Dim ('the drive came back as {0} - restarting from there...' -f $root.TrimEnd('\'))
    $ps = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    if ($script:SanGuiMode) {
        # the window: start a new San window from the new letter and let this one close
        Start-Process -FilePath $ps -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f (Join-Path $newHere 'chat.ps1')), '-Resume'
    } else {
        & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $newHere 'chat.ps1') -Resume -Terminal
    }
}
