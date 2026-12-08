# San Chat - /panic and Panic.bat: remove everything San put on this PC, in one go.
# Your data on the drive (memory, notes, chats, settings) is never touched. ASCII only, no other
# dependencies, so uninstall-*.ps1 and panic.ps1 can load it on their own.

$script:SanPcDir = Join-Path $env:LOCALAPPDATA 'SanChat'

function Get-SanStartupLink { return (Join-Path ([Environment]::GetFolderPath('Startup')) 'San Chat Watcher.lnk') }
function Get-SanCommandBin { return (Join-Path $SanPcDir 'bin') }

function Get-SanWatcherProcs {
    return @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*SanChat\watcher.ps1*' })
}

function Test-SanCommandOnPath {
    $bin = Get-SanCommandBin
    $userPath = [string][Environment]::GetEnvironmentVariable('Path', 'User')
    return [bool](@($userPath -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ieq $bin }).Count)
}

# ---------- the two installs (also used by "Remove auto-pop.bat" and "Remove san command.bat") ----------
function Remove-SanWatcher {
    foreach ($p in (Get-SanWatcherProcs)) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 500
    Remove-Item (Get-SanStartupLink) -Force -ErrorAction SilentlyContinue
    # only the watcher's own files (the `san` command lives in bin)
    foreach ($f in 'watcher.ps1', 'watcher.vbs', 'watcher.json') { Remove-Item (Join-Path $SanPcDir $f) -Force -ErrorAction SilentlyContinue }
    Remove-SanPcDirIfEmpty
}

function Remove-SanCommand {
    $bin = Get-SanCommandBin
    $userPath = [string][Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($userPath -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ine $bin })
    [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
    Remove-Item $bin -Recurse -Force -ErrorAction SilentlyContinue
    Remove-SanPcDirIfEmpty
}

function Remove-SanPcDirIfEmpty {
    if ((Test-Path $SanPcDir) -and -not (Get-ChildItem $SanPcDir -Force -ErrorAction SilentlyContinue)) { Remove-Item $SanPcDir -Force -ErrorAction SilentlyContinue }
}

# ---------- shell history ----------
function Get-SanShellHistoryPath {
    try { $p = (Get-PSReadLineOption -ErrorAction Stop).HistorySavePath; if ($p) { return $p } } catch {}
    return (Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt')
}

$script:SanHistoryPattern = '^\s*san(\s|$)|SanChat|START\.bat'

function Get-SanShellHistoryHits {
    $p = Get-SanShellHistoryPath
    if (-not (Test-Path -LiteralPath $p)) { return 0 }
    try { return @([IO.File]::ReadAllLines($p) | Where-Object { $_ -match $SanHistoryPattern }).Count } catch { return 0 }
}

function Remove-SanShellHistory {
    $p = Get-SanShellHistoryPath
    $keep = @([IO.File]::ReadAllLines($p) | Where-Object { $_ -notmatch $SanHistoryPattern })
    [IO.File]::WriteAllLines($p, [string[]]$keep, (New-Object System.Text.UTF8Encoding $false))
}

# ---------- what's here ----------
function Get-SanTempLeftovers {
    $t = [IO.Path]::GetTempPath()
    return @(@(Get-ChildItem $t -Filter 'san-voice-*.wav' -File -Force -ErrorAction SilentlyContinue) +
             @(Get-ChildItem $t -Filter 'san-update-*' -Directory -Force -ErrorAction SilentlyContinue))
}

# Only what is actually on this PC: @{ label; run = { ... } }
function Get-SanPcTraces {
    $list = New-Object System.Collections.ArrayList
    $keys = @(Get-ChildItem $SanPcDir -Filter '*.dat' -File -Force -ErrorAction SilentlyContinue)
    if ($keys.Count) {
        [void]$list.Add(@{ label = 'the remembered API key / backup passphrase'; run = { Get-ChildItem $SanPcDir -Filter '*.dat' -File -Force | Remove-Item -Force } })
    }
    if ((Test-Path (Get-SanStartupLink)) -or (Test-Path (Join-Path $SanPcDir 'watcher.ps1')) -or (Get-SanWatcherProcs).Count) {
        [void]$list.Add(@{ label = 'the auto-pop watcher (startup shortcut and files)'; run = { Remove-SanWatcher } })
    }
    if ((Test-Path (Get-SanCommandBin)) -or (Test-SanCommandOnPath)) {
        [void]$list.Add(@{ label = 'the san command (and its PATH entry)'; run = { Remove-SanCommand } })
    }
    $tmp = Get-SanTempLeftovers
    if ($tmp.Count) {
        [void]$list.Add(@{ label = ('{0} temp file(s) from voice and updates' -f $tmp.Count); run = { foreach ($i in (Get-SanTempLeftovers)) { Remove-Item -LiteralPath $i.FullName -Recurse -Force } } })
    }
    $hits = Get-SanShellHistoryHits
    if ($hits) {
        [void]$list.Add(@{ label = ('{0} San line(s) in PowerShell history' -f $hits); run = { Remove-SanShellHistory } })
    }
    if ($script:SanClipText -and (Get-Command Clear-SanClipboard -ErrorAction SilentlyContinue)) {
        [void]$list.Add(@{ label = 'what San copied to the clipboard'; run = { [void](Clear-SanClipboard -Always) } })
    }
    return ,$list
}

# Shows what it found, asks once, removes it. Returns $true if San should close now.
function Invoke-SanPanic {
    $traces = Get-SanPcTraces
    if ($traces.Count -eq 0) {
        Write-Host '  San left nothing on this PC. You''re clear.' -ForegroundColor Green
        return $false
    }
    Write-Host '  San will remove from this PC:' -ForegroundColor Yellow
    foreach ($t in $traces) { Write-Host ('   - ' + $t.label) -ForegroundColor Yellow }
    Write-Host '  (your memory, notes and chats on the drive stay)' -ForegroundColor DarkGray
    Write-Host -NoNewline '  Wipe it all and close? [y/N] ' -ForegroundColor Yellow
    $a = [Console]::In.ReadLine()
    if (-not ($null -ne $a -and $a.Trim() -match '^(y|yes)$')) { Write-Host '  Nothing removed.' -ForegroundColor DarkGray; return $false }
    $failed = 0
    foreach ($t in $traces) {
        try { & $t.run; Write-Host ('  removed: ' + $t.label) -ForegroundColor DarkGray }
        catch { $failed++; Write-Host ('  could not remove {0}: {1}' -f $t.label, $_.Exception.Message) -ForegroundColor Red }
    }
    Remove-SanPcDirIfEmpty
    if ($failed) { Write-Host '  Mostly clean; see above for what stayed.' -ForegroundColor Yellow }
    else { Write-Host '  Clean. San left no trace on this PC.' -ForegroundColor Green }
    Write-Host '  (terminal windows that are still open may remember the san command until closed)' -ForegroundColor DarkGray
    return $true
}
