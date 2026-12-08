# San Chat - encrypted backup of your data (config, memory, notes, history), so losing the stick
# doesn't lose what San knows. Same crypto as the key lock (lib/secure.ps1). ASCII only.

$script:BackupInfoPath = Join-Path $MemDir 'backup.json'
$script:BackupKeep = 10   # newest backups kept per folder

function Get-SanBackupDir { return (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'San backups') }

# Your data files: relative path ("memory\facts.json") -> full path. Uses sync.ps1's rule for what is data.
function Get-SanDataFiles {
    $map = [ordered]@{}
    foreach ($f in (Get-ChildItem -LiteralPath $Here -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $rel = $f.FullName.Substring($Here.TrimEnd('\').Length + 1)
        if ($rel -like '.speedtest*' -or $rel -like 'memory\restore-undo*') { continue }
        if (Test-SanUserData ('SanChat\' + $rel)) { $map[$rel] = $f.FullName }
    }
    return $map
}

function New-SanZipBytes($files) {
    Add-Type -AssemblyName System.IO.Compression
    $ms = New-Object System.IO.MemoryStream
    $zip = New-Object System.IO.Compression.ZipArchive ($ms, [System.IO.Compression.ZipArchiveMode]::Create, $true)
    try {
        foreach ($rel in $files.Keys) {
            $entry = $zip.CreateEntry(($rel -replace '\\', '/'), [System.IO.Compression.CompressionLevel]::Optimal)
            $s = $entry.Open()
            try { $b = [IO.File]::ReadAllBytes($files[$rel]); $s.Write($b, 0, $b.Length) } finally { $s.Dispose() }
        }
    } finally { $zip.Dispose() }
    return ,$ms.ToArray()
}

# relative path -> bytes, from zip bytes
function Read-SanZipBytes([byte[]]$bytes) {
    Add-Type -AssemblyName System.IO.Compression
    $out = [ordered]@{}
    $zip = New-Object System.IO.Compression.ZipArchive ((New-Object System.IO.MemoryStream (,$bytes)), [System.IO.Compression.ZipArchiveMode]::Read)
    try {
        foreach ($e in $zip.Entries) {
            if (-not $e.Name) { continue }
            $ms = New-Object System.IO.MemoryStream
            $s = $e.Open(); try { $s.CopyTo($ms) } finally { $s.Dispose() }
            $out[($e.FullName -replace '/', '\')] = $ms.ToArray()
        }
    } finally { $zip.Dispose() }
    return $out
}

function Read-SanNewPassphrase {
    $a = Read-SanSecretLine 'Backup passphrase (8+ characters; you need it to restore)'
    if ($a.Length -lt 8) { Write-Dim 'Too short, no backup made.'; return $null }
    $b = Read-SanSecretLine 'Type it again'
    if ($a -ne $b) { Write-Dim "They don't match, no backup made."; return $null }
    return $a
}

# Encrypt $files into a new .sanbak in $folder and keep the newest $BackupKeep. Returns @{ file; removed }.
function New-SanBackupFile($files, [string]$folder, [string]$pass) {
    $box = Protect-SanBytes (New-SanZipBytes $files) $pass
    $doc = [ordered]@{ kind = 'san-backup'; v = 1; made = (Get-Date).ToString('o'); pc = $env:COMPUTERNAME; files = $files.Count
                       salt = $box.salt; iv = $box.iv; data = $box.data; mac = $box.mac }
    New-Item -ItemType Directory -Force $folder | Out-Null
    $file = Join-Path $folder ('San-backup-{0}.sanbak' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $doc -Depth 3), $Utf8NoBom)
    # keep the newest backups only (just San's own .sanbak files in that folder)
    $old = @(Get-ChildItem -LiteralPath $folder -Filter 'San-backup-*.sanbak' -File | Sort-Object Name -Descending | Select-Object -Skip $BackupKeep)
    foreach ($o in $old) { Remove-Item -LiteralPath $o.FullName -Force -ErrorAction SilentlyContinue }
    Write-JsonObject $BackupInfoPath @{ last = (Get-Date).ToString('o'); file = $file }
    return @{ file = $file; removed = $old.Count }
}

# /backup [folder] | /backup auto [daily|weekly|off]
function Invoke-SanBackup($cfg, [string]$folder) {
    $folder = ([string]$folder).Trim().Trim('"')
    if ($folder -match '^auto(\s+(\S+))?$') { Set-SanBackupAuto $cfg $Matches[2]; return }
    if (-not $folder) {
        if (Test-SanBorrowedPc) { Write-Dim 'This is a borrowed PC, so I won''t leave a backup here. Use /backup <folder> on a drive of yours.'; return }
        $folder = Get-SanBackupDir
    }
    $files = Get-SanDataFiles
    if ($files.Count -eq 0) { Write-Dim 'Nothing to back up yet.'; return }
    $size = 0; foreach ($p in $files.Values) { $size += (Get-Item -LiteralPath $p).Length }
    Write-Dim ('{0} files ({1:N1} MB): settings, memory, notes and saved chats. Encrypted with a passphrase.' -f $files.Count, ($size / 1MB))
    $pass = Read-SanNewPassphrase
    if (-not $pass) { return }
    try {
        Write-Host -NoNewline '  encrypting...' -ForegroundColor DarkGray
        $r = New-SanBackupFile $files $folder $pass
        Write-Host "`r              `r" -NoNewline
        Write-Host ('  Backed up to {0}' -f $r.file) -ForegroundColor Green
        if ($r.removed) { Write-Dim ('removed {0} older backup(s); the newest {1} are kept.' -f $r.removed, $BackupKeep) }
        Write-Dim 'To get it back on a new stick: copy San onto it, then /restore.'
    } catch {
        Write-Host ''
        Write-Wrapped ('Backup failed: ' + $_.Exception.Message) ([ConsoleColor]::Red)
    }
}

function Get-SanBackupFile([string]$where) {
    $where = ([string]$where).Trim().Trim('"')
    if (-not $where) { $where = Get-SanBackupDir }
    if (Test-Path -LiteralPath $where -PathType Leaf) { return (Get-Item -LiteralPath $where) }
    if (Test-Path -LiteralPath $where -PathType Container) {
        return (Get-ChildItem -LiteralPath $where -Filter '*.sanbak' -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
    }
    return $null
}

# /restore [file or folder]. Returns $true if San should restart to load the restored data.
function Invoke-SanRestore($cfg, [string]$where) {
    $f = Get-SanBackupFile $where
    if (-not $f) { Write-Dim ('No backup found in {0}. Use /restore <file or folder>.' -f $(if ($where) { $where } else { Get-SanBackupDir })); return $false }
    try { $doc = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $doc = $null }
    if (-not $doc -or $doc.kind -ne 'san-backup') { Write-Dim "That file isn't a San backup."; return $false }
    $made = ConvertFrom-SanStamp $doc.made
    Write-Dim ('backup: {0}' -f $f.FullName)
    Write-Dim ('made {0} on {1}, {2} files' -f $(if ($made) { $made.ToString('MMM d yyyy, h:mm tt') } else { '?' }), $doc.pc, $doc.files)
    $pass = Read-SanSecretLine 'Backup passphrase'
    if (-not $pass) { Write-Dim 'Cancelled.'; return $false }
    Write-Host -NoNewline '  decrypting...' -ForegroundColor DarkGray
    $bytes = Unprotect-SanBytes $doc $pass
    Write-Host "`r              `r" -NoNewline
    if ($null -eq $bytes) { Write-Host '  Wrong passphrase (or the file was changed).' -ForegroundColor Red; return $false }
    $entries = Read-SanZipBytes $bytes
    # only ever write San's data files, inside SanChat: never app files, never anything outside
    $ok = [ordered]@{}
    foreach ($rel in $entries.Keys) {
        if ($rel -match '(^|\\)\.\.(\\|$)' -or [IO.Path]::IsPathRooted($rel)) { continue }
        if (Test-SanUserData ('SanChat\' + $rel)) { $ok[$rel] = $entries[$rel] }
    }
    if ($ok.Count -eq 0) { Write-Dim 'The backup has nothing San can restore.'; return $false }
    if (-not (Confirm-San ('Replace San''s settings, memory, notes and chats on this drive with the {0} files from this backup?' -f $ok.Count))) { Write-Dim 'Kept everything as it was.'; return $false }

    # keep what's here now, in case you change your mind
    $undo = Join-Path $MemDir ('restore-undo\' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    foreach ($kv in (Get-SanDataFiles).GetEnumerator()) {
        $dst = Join-Path $undo $kv.Key
        New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
        Copy-Item -LiteralPath $kv.Value $dst -Force
    }
    foreach ($rel in $ok.Keys) {
        $dst = Join-Path $Here $rel
        New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
        [IO.File]::WriteAllBytes($dst, $ok[$rel])
    }
    Write-Host ('  Restored {0} files.' -f $ok.Count) -ForegroundColor Green
    Write-Dim ('what was here before is kept in {0}' -f $undo)
    return $true
}

# ---------- automatic backups (own PCs; the passphrase is remembered with DPAPI, like the key) ----------
$script:BackupPassEntropy = [Text.Encoding]::ASCII.GetBytes('san-backup-pass')
function Get-SanBackupPassPath { return (Join-Path (Join-Path $env:LOCALAPPDATA 'SanChat') 'backup-pass.dat') }

function Save-SanBackupPass([string]$pass) {
    Add-Type -AssemblyName System.Security
    $p = Get-SanBackupPassPath
    New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null
    [IO.File]::WriteAllBytes($p, [System.Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($pass), $BackupPassEntropy, 'CurrentUser'))
}

function Read-SanBackupPass {
    try {
        Add-Type -AssemblyName System.Security
        $p = Get-SanBackupPassPath
        if (-not (Test-Path $p)) { return $null }
        return [Text.Encoding]::UTF8.GetString([System.Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($p), $BackupPassEntropy, 'CurrentUser'))
    } catch { return $null }
}

function Remove-SanBackupPass {
    $p = Get-SanBackupPassPath
    if (Test-Path $p) { Remove-Item $p -Force; return $true }
    return $false
}

function Get-SanBackupDays($cfg) { if ($cfg.backup_auto -eq 'daily') { return 1 } elseif ($cfg.backup_auto -eq 'weekly') { return 7 } else { return 0 } }

# /backup auto [daily|weekly|off]
function Set-SanBackupAuto($cfg, [string]$mode) {
    $mode = ([string]$mode).Trim().ToLower()
    if (-not $mode) {
        if (-not $cfg.backup_auto) { Write-Dim 'auto-backup is off. /backup auto weekly (or daily) turns it on.' }
        else {
            $known = if (Read-SanBackupPass) { 'this PC knows the passphrase' } else { 'this PC does not know the passphrase yet: /backup auto ' + $cfg.backup_auto }
            Write-Dim ('auto-backup: {0}, to {1} ({2}).' -f $cfg.backup_auto, (Get-SanBackupDir), $known)
        }
        return
    }
    if ($mode -eq 'off') {
        $cfg.backup_auto = ''; Save-SanConfig $cfg
        [void](Remove-SanBackupPass)
        Write-Dim 'auto-backup off (and this PC forgot the backup passphrase).'
        return
    }
    if ($mode -notin 'daily', 'weekly') { Write-Dim 'usage: /backup auto [daily|weekly|off]'; return }
    if (Test-SanBorrowedPc) { Write-Dim 'Not on a borrowed PC: auto-backup would leave copies and a passphrase here.'; return }
    Write-Dim ('Backups go to {0}, encrypted. This PC remembers the passphrase (only for your Windows account).' -f (Get-SanBackupDir))
    $pass = Read-SanNewPassphrase
    if (-not $pass) { return }
    Save-SanBackupPass $pass
    $cfg.backup_auto = $mode; Save-SanConfig $cfg
    Write-Host ('  Auto-backup on: {0}.' -f $mode) -ForegroundColor Green
    Invoke-SanAutoBackup $cfg
}

# At startup: back up quietly when one is due. Own PCs that know the passphrase only.
function Invoke-SanAutoBackup($cfg) {
    $days = Get-SanBackupDays $cfg
    if (-not $days -or (Test-SanBorrowedPc)) { return }
    $pass = Read-SanBackupPass
    if (-not $pass) { return }   # the greeting nudge tells you
    $last = ConvertFrom-SanStamp (Read-JsonObject $BackupInfoPath).last
    if ($last -and ((Get-Date) - $last).TotalDays -lt $days) { return }
    $files = Get-SanDataFiles
    if ($files.Count -eq 0) { return }
    try {
        $r = New-SanBackupFile $files (Get-SanBackupDir) $pass
        Write-Dim ('auto-backup saved ({0})' -f (Split-Path $r.file -Leaf))
    } catch { Write-Dim ('auto-backup failed: ' + $_.Exception.Message) }
}

# Daily-greeting nudge on your own PCs: no backup yet, or none in two weeks.
function Get-SanBackupNudge {
    if (Test-SanBorrowedPc) { return $null }
    if ($cfg.backup_auto) {
        if (Read-SanBackupPass) { return $null }
        return ('tip: auto-backup is on, but this PC doesn''t know the passphrase. /backup auto {0} sets it here.' -f $cfg.backup_auto)
    }
    $info = Read-JsonObject $BackupInfoPath
    $last = ConvertFrom-SanStamp $info.last
    if (-not $last) {
        if ((Get-MemoryFacts).Count -eq 0 -and -not (Test-Path (Join-Path $Here 'notes.txt'))) { return $null }
        return 'tip: nothing is backed up yet. /backup saves an encrypted copy in case you lose the drive.'
    }
    $days = ((Get-Date) - $last).Days
    if ($days -ge 14) { return ('tip: last backup was {0} days ago. /backup makes a fresh one.' -f $days) }
    return $null
}
