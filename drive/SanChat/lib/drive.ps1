# San Chat - flash-drive extras: where the stick has been, lost-and-found card, drive health. ASCII only.

$script:WherePath = Join-Path $MemDir 'whereabouts.json'

function Get-SanDriveInfo {
    try { return (New-Object System.IO.DriveInfo ($DriveRoot.Substring(0, 1))) } catch { return $null }
}

# ---------- whereabouts / PC recognition ----------
$script:SanPc = $null   # this PC's record, set by Write-SanWhereabouts

# Stable id for this PC + Windows user: hash of the Windows MachineGuid (survives renaming the PC).
# Only the hash is stored on the drive. Falls back to the computer name if the registry can't be read.
function Get-SanPcId {
    $src = $null
    try { $src = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid -ErrorAction Stop).MachineGuid } catch {}
    if (-not $src) { $src = [string]$env:COMPUTERNAME }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $h = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(('{0}|{1}' -f $src, $env:USERNAME).ToLowerInvariant())) } finally { $sha.Dispose() }
    return ('pc-' + (-join ($h[0..7] | ForEach-Object { $_.ToString('x2') })))
}

function ConvertFrom-SanStamp($s) {
    try { return [datetime]::Parse([string]$s, $null, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch { return $null }
}

# "earlier today", "yesterday", "3 days ago", "2 months ago"
function Format-SanAgo($when) {
    if (-not $when) { return 'a while ago' }
    $days = ((Get-Date).Date - $when.Date).Days
    if ($days -le 0) { return 'earlier today' }
    if ($days -eq 1) { return 'yesterday' }
    if ($days -lt 14) { return "$days days ago" }
    if ($days -lt 60) { return ('{0} weeks ago' -f [Math]::Floor($days / 7)) }
    if ($days -lt 730) { return ('{0} months ago' -f [Math]::Floor($days / 30)) }
    return ('{0} years ago' -f [Math]::Floor($days / 365))
}

# This PC's entry from whereabouts.json (adopting an old "PC|USER" entry), or $null. Read-only.
function Find-SanPcEntry($w, [string]$id) {
    if ($w.ContainsKey($id)) { return @{ key = $id; entry = $w[$id] } }
    $old = '{0}|{1}' -f $env:COMPUTERNAME, $env:USERNAME
    if ($w.ContainsKey($old)) { return @{ key = $old; entry = $w[$old] } }
    return $null
}

function New-SanPcRecord([string]$id, $e, [bool]$isNew, $prevLast) {
    return @{ id = $id; pc = [string]$e.pc; user = [string]$e.user; name = [string]$e.name; owner = [string]$e.owner; notes = @($e.notes | Where-Object { $_ }); visits = [int]$e.visits
              first = (ConvertFrom-SanStamp $e.first); prevLast = $prevLast; isNew = $isNew }
}

# Counts this visit and returns this PC's record (also kept in $script:SanPc).
function Write-SanWhereabouts {
    try {
        $w = Read-JsonObject $WherePath
        $id = Get-SanPcId
        $now = (Get-Date).ToString('o')
        $found = Find-SanPcEntry $w $id
        if ($found) {
            $e = $found.entry
            if ($found.key -ne $id) { $w.Remove($found.key); $w[$id] = $e }   # move an old-style entry to the new id
            $prev = ConvertFrom-SanStamp $e.last
            $e.pc = $env:COMPUTERNAME
            $e.last = $now
            $e.visits = [int]$e.visits + 1
            $isNew = $false
        } else {
            $e = @{ pc = $env:COMPUTERNAME; user = $env:USERNAME; name = ''; first = $now; last = $now; visits = 1 }
            $w[$id] = $e
            $prev = $null
            $isNew = $true
        }
        Write-JsonObject $WherePath $w
        $script:SanPc = New-SanPcRecord $id $e $isNew $prev
    } catch { $script:SanPc = $null }   # never block the chat over this
    return $script:SanPc
}

# This PC's record without counting a visit (for ask.ps1 and the system prompt).
function Get-SanPcInfo {
    if ($script:SanPc) { return $script:SanPc }
    try {
        $id = Get-SanPcId
        $found = Find-SanPcEntry (Read-JsonObject $WherePath) $id
        if (-not $found) { return $null }
        return (New-SanPcRecord $id $found.entry $false (ConvertFrom-SanStamp $found.entry.last))
    } catch { return $null }
}

function Get-SanPcLabel($pc) {
    if ($pc -and $pc.name) { return $pc.name }
    if ($pc -and $pc.pc) { return $pc.pc }
    return [string]$env:COMPUTERNAME
}

# Saves one field (name, owner) on this PC's entry. Returns $false if it couldn't.
function Set-SanPcField([string]$field, $value) {
    try {
        $w = Read-JsonObject $WherePath
        $id = Get-SanPcId
        $found = Find-SanPcEntry $w $id
        if (-not $found) { [void](Write-SanWhereabouts); $w = Read-JsonObject $WherePath; $found = Find-SanPcEntry $w $id }
        if (-not $found) { return $false }
        $e = $found.entry
        if ($found.key -ne $id) { $w.Remove($found.key); $w[$id] = $e }
        $e[$field] = $value
        Write-JsonObject $WherePath $w
        if ($script:SanPc) { $script:SanPc[$field] = $value }
        return $true
    } catch { return $false }
}

function Set-SanPcName([string]$name) {
    $name = ($name -replace '\s+', ' ').Trim()
    if ($name.Length -gt 40) { $name = $name.Substring(0, 40) }
    return (Set-SanPcField 'name' $name)
}

# ---------- notes about this PC ("the printer is on the 2nd floor") ----------
function Get-SanPcNotes { $pc = Get-SanPcInfo; if (-not $pc) { return ,@() }; return ,@($pc.notes | Where-Object { $_ }) }

function Add-SanPcNote([string]$note) {
    $note = ($note -replace '\s+', ' ').Trim()
    if (-not $note) { return 'nothing to note' }
    if ($note.Length -gt 150) { $note = $note.Substring(0, 150) }
    $notes = New-Object System.Collections.ArrayList
    foreach ($n in (Get-SanPcNotes)) { [void]$notes.Add([string]$n) }
    foreach ($n in $notes) { if ($n -ieq $note) { return 'already noted' } }
    [void]$notes.Add($note)
    while ($notes.Count -gt 10) { $notes.RemoveAt(0) }
    if (Set-SanPcField 'notes' @($notes)) { return ('noted for {0}' -f (Get-SanPcLabel (Get-SanPcInfo))) }
    return "couldn't save the note"
}

function Invoke-SanPcNoteCommand([string]$arg) {
    $arg = ([string]$arg).Trim()
    if ($arg -eq 'clear') {
        if (Set-SanPcField 'notes' @()) { Write-Dim 'notes for this PC cleared.' } else { Write-Dim "couldn't clear them." }
        return
    }
    if ($arg) { Write-Dim (Add-SanPcNote $arg); return }
    $notes = Get-SanPcNotes
    if ($notes.Count -eq 0) { Write-Dim 'no notes for this PC yet. /pcnote <text> adds one, or just tell me ("remember the printer here is upstairs").'; return }
    Write-Dim ('notes for {0}:' -f (Get-SanPcLabel (Get-SanPcInfo)))
    foreach ($n in $notes) { Write-Dim ('- ' + $n) }
    Write-Dim '/pcnote clear removes them.'
}

# ---------- borrowed PCs: leave nothing behind ----------
# owner: 'mine', 'borrowed', or '' (PCs from before this existed count as yours)
function Test-SanBorrowedPc {
    $pc = Get-SanPcInfo
    return [bool]($pc -and $pc.owner -eq 'borrowed')
}

# San's own installs on this PC (auto-pop watcher, the san command), as "how to remove" hints.
function Get-SanPcInstalls {
    $base = Join-Path $env:LOCALAPPDATA 'SanChat'
    $found = @()
    if (Test-Path (Join-Path $base 'watcher.ps1')) { $found += 'auto-pop (run "Remove auto-pop.bat" in SanChat)' }
    if (Test-Path (Join-Path $base 'bin')) { $found += 'the san command (run "Remove san command.bat" in SanChat)' }
    return ,$found
}

function Write-SanBorrowedWarnings {
    $any = $false
    foreach ($i in (Get-SanPcInstalls)) { Write-Host ('  heads up: {0} is installed on this borrowed PC.' -f $i) -ForegroundColor Yellow; $any = $true }
    Write-Dim $(if ($any) { 'or type /panic to wipe everything San put on this PC and close.' } else { 'tip: type /panic before you leave to wipe anything San put on this PC.' })
}

$script:SanClipText = $null   # the last thing San put on the clipboard

function Set-SanClipboard([string]$text) {
    Set-Clipboard -Value $text
    $script:SanClipText = $text
}

# On a borrowed PC (or with -Always), empty the clipboard if it still holds what San put there.
function Clear-SanClipboard([switch]$Always) {
    if (-not $script:SanClipText) { return $false }
    if (-not $Always -and -not (Test-SanBorrowedPc)) { return $false }
    try {
        $now = [string](Get-Clipboard -Raw)
        if ($now.TrimEnd("`r", "`n") -ne $script:SanClipText.TrimEnd("`r", "`n")) { $script:SanClipText = $null; return $false }
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.Clipboard]::Clear()
        $script:SanClipText = $null
        return $true
    } catch { return $false }
}

function Set-SanPcOwner($cfg, [string]$owner) {
    if (-not (Set-SanPcField 'owner' $owner)) { return $false }
    if ($owner -eq 'borrowed' -and (Test-SanKeyLocked $cfg)) {
        if (Remove-SanPcKey $cfg.api_key_enc) { Write-Dim 'removed the remembered key from this PC.' }
    }
    if ($owner -eq 'borrowed' -and (Get-Command Remove-SanBackupPass -ErrorAction SilentlyContinue) -and (Remove-SanBackupPass)) { Write-Dim 'removed the auto-backup passphrase from this PC.' }
    if ($owner -eq 'borrowed' -and (Get-Command Remove-SanSyncPass -ErrorAction SilentlyContinue) -and (Remove-SanSyncPass)) { Write-Dim 'removed the phone sync passphrase from this PC.' }
    return $true
}

function Show-SanWhereabouts {
    $w = Read-JsonObject $WherePath
    if ($w.Count -eq 0) { Write-Dim 'No visits recorded yet.'; return }
    $id = Get-SanPcId
    $old = '{0}|{1}' -f $env:COMPUTERNAME, $env:USERNAME
    Write-Dim 'PCs this drive has opened San Chat on:'
    $rows = $w.GetEnumerator() | Sort-Object { ConvertFrom-SanStamp $_.Value.last } -Descending
    foreach ($kv in $rows) {
        $r = $kv.Value
        $here = if ($kv.Key -eq $id -or $kv.Key -eq $old) { '  <- this PC' } else { '' }
        $label = if ($r.name) { '{0} ({1})' -f $r.name, $r.pc } else { [string]$r.pc }
        if ($r.owner -eq 'borrowed') { $label += ' [borrowed]' }
        $first = ConvertFrom-SanStamp $r.first; $last = ConvertFrom-SanStamp $r.last
        Write-Dim ('  {0,-30} {1,-14} {2,4} visits   first {3}   last {4}{5}' -f $label, $r.user, $r.visits,
            $(if ($first) { $first.ToString('MMM d yyyy') } else { '?' }), $(if ($last) { $last.ToString('MMM d, h:mm tt') } else { '?' }), $here)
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
