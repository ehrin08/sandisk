# San Chat - flash-drive extras: where the stick has been, lost-and-found card, drive health. ASCII only.

$script:WherePath = Join-Path $MemDir 'whereabouts.json'

function Get-SanDriveInfo {
    try { return (New-Object System.IO.DriveInfo ($DriveRoot.Substring(0, 1))) } catch { return $null }
}

# ---------- whereabouts ----------
function Write-SanWhereabouts {
    try {
        $w = Read-JsonObject $WherePath
        $key = '{0}|{1}' -f $env:COMPUTERNAME, $env:USERNAME
        $now = (Get-Date).ToString('o')
        if ($w.ContainsKey($key)) {
            $w[$key].last = $now
            $w[$key].visits = [int]$w[$key].visits + 1
        } else {
            $w[$key] = @{ pc = $env:COMPUTERNAME; user = $env:USERNAME; first = $now; last = $now; visits = 1 }
        }
        Write-JsonObject $WherePath $w
    } catch {}   # never block the chat over this
}

function Show-SanWhereabouts {
    $w = Read-JsonObject $WherePath
    if ($w.Count -eq 0) { Write-Dim 'No visits recorded yet.'; return }
    $fmt = { param($s) [datetime]::Parse([string]$s, $null, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() }
    Write-Dim 'PCs this drive has opened San Chat on:'
    $rows = $w.Values | Sort-Object { & $fmt $_.last } -Descending
    foreach ($r in $rows) {
        $here = if ($r.pc -eq $env:COMPUTERNAME -and $r.user -eq $env:USERNAME) { '  <- this PC' } else { '' }
        Write-Dim ('  {0,-18} {1,-14} {2,4} visits   first {3}   last {4}{5}' -f $r.pc, $r.user, $r.visits,
            (& $fmt $r.first).ToString('MMM d yyyy'), (& $fmt $r.last).ToString('MMM d, h:mm tt'), $here)
    }
}

# ---------- lost and found ----------
function Write-SanFoundCard($owner) {
    $lines = @(
        ('THIS FLASH DRIVE BELONGS TO: ' + $owner.name),
        ('Contact: ' + $owner.contact)
    )
    if ($owner.note) { $lines += $owner.note }
    $lines += @('', 'If you found it, please get in touch so it can find its way home. Thank you!')
    $path = Join-Path $DriveRoot 'README-IF-FOUND.txt'
    [IO.File]::WriteAllLines($path, [string[]]$lines, $Utf8NoBom)
    return $path
}

function Set-SanOwner($cfg) {
    if ($cfg.owner -and $cfg.owner.name) {
        Write-Dim ('Current owner card: {0}, {1}' -f $cfg.owner.name, $cfg.owner.contact)
    }
    Write-Dim 'This goes in README-IF-FOUND.txt on the drive, so anyone who finds it can reach you.'
    $name = (Read-Host '  Your name').Trim()
    if (-not $name) { Write-Dim 'Cancelled.'; return }
    $contact = (Read-Host '  Phone or email to reach you').Trim()
    if (-not $contact) { Write-Dim 'Cancelled.'; return }
    $note = (Read-Host '  Extra note, e.g. "Reward if returned" (optional)').Trim()
    $owner = [pscustomobject]@{ name = $name; contact = $contact; note = $note }
    if ($cfg.PSObject.Properties.Name -contains 'owner') { $cfg.owner = $owner } else { $cfg | Add-Member -NotePropertyName owner -NotePropertyValue $owner }
    Save-SanConfig $cfg
    $path = Write-SanFoundCard $owner
    Write-Dim "saved: $path"
}

# ---------- health ----------
function Get-SanSpaceWarning {
    $d = Get-SanDriveInfo
    if (-not $d -or -not $d.IsReady -or $d.TotalSize -le 0) { return $null }
    $pct = $d.AvailableFreeSpace / $d.TotalSize
    if ($pct -lt 0.10 -or $d.AvailableFreeSpace -lt 500MB) {
        return ('heads up: the drive is almost full ({0:N1} GB free, {1:P0}). Type /health for details.' -f ($d.AvailableFreeSpace / 1GB), $pct)
    }
    return $null
}

function Show-SanHealth {
    $d = Get-SanDriveInfo
    if (-not $d -or -not $d.IsReady) { Write-Dim "Can't read the drive."; return }
    $pct = if ($d.TotalSize) { $d.AvailableFreeSpace / $d.TotalSize } else { 0 }
    Write-Dim ('drive {0} "{1}"  {2}' -f $d.Name, $d.VolumeLabel, $d.DriveFormat)
    Write-Dim ('space: {0:N1} GB free of {1:N1} GB ({2:P0} free)' -f ($d.AvailableFreeSpace / 1GB), ($d.TotalSize / 1GB), $pct)
    if ($pct -lt 0.10) { Write-Host '  almost full: delete or move some files' -ForegroundColor Yellow }
    if ($d.DriveFormat -eq 'FAT32') { Write-Dim 'note: FAT32 cannot hold single files bigger than 4 GB' }

    $mb = 16
    if ($d.AvailableFreeSpace -lt ($mb * 3) * 1MB) { Write-Dim 'not enough free space for a speed test'; return }
    $tmp = Join-Path $Here ('.speedtest-{0}.tmp' -f $PID)
    $buf = New-Object byte[] (1MB)
    (New-Object Random).NextBytes($buf)
    Write-Host -NoNewline '  testing speed...' -ForegroundColor DarkGray
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $fs = New-Object IO.FileStream $tmp, 'Create', 'Write', 'None', 4096, ([IO.FileOptions]::WriteThrough)
        try { for ($i = 0; $i -lt $mb; $i++) { $fs.Write($buf, 0, $buf.Length) }; $fs.Flush($true) } finally { $fs.Dispose() }
        $write = $mb / [Math]::Max(0.001, $sw.Elapsed.TotalSeconds)

        $read = $null
        try {
            # 0x20000000 = no buffering, so the test reads the stick and not Windows' memory cache
            $sw.Restart()
            $fs = New-Object IO.FileStream $tmp, 'Open', 'Read', 'None', 1, ([IO.FileOptions]0x20000000)
            try { while ($fs.Read($buf, 0, $buf.Length) -gt 0) {} } finally { $fs.Dispose() }
            $read = $mb / [Math]::Max(0.001, $sw.Elapsed.TotalSeconds)
        } catch {}
        Write-Host -NoNewline "`r                    `r"
        Write-Dim ('write speed: {0:N1} MB/s' -f $write)
        if ($read) { Write-Dim ('read speed:  {0:N1} MB/s' -f $read) }
        $kind = if ($write -ge 60) { 'USB 3 speeds, nice' } elseif ($write -ge 15) { 'decent' } else { 'slow: maybe a USB 2 port, or the stick is wearing out' }
        Write-Dim "verdict: $kind"
    } catch {
        Write-Host ''
        Write-Wrapped ("Speed test failed: " + $_.Exception.Message) ([ConsoleColor]::Red)
    } finally {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    }
}
