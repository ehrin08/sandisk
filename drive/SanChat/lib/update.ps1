# San Chat - self-update from GitHub (`san update`, /update). ASCII only.
# Downloads the repo zip, shows exactly which app files would change, and copies them only after y/N.
# Your config, key, memory, history and notes are never touched (see sync.ps1).

. (Join-Path $PSScriptRoot 'sync.ps1')

function Invoke-SanUpdate($cfg) {
    $repo = ([string]$cfg.update_repo).Trim()
    if ($repo -notmatch '^[\w.-]+/[\w.-]+$') { Write-Wrapped "update_repo in config.json should look like owner/name." ([ConsoleColor]::Red); return }
    $branch = if ($cfg.update_branch) { [string]$cfg.update_branch } else { 'master' }
    $work = Join-Path ([IO.Path]::GetTempPath()) ('san-update-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force $work | Out-Null
    try {
        # ---- download ----
        $url = 'https://codeload.github.com/{0}/zip/refs/heads/{1}' -f $repo, $branch
        $task = $script:Client.GetAsync($url)
        Wait-Task $task ('  downloading {0} ' -f $repo)
        if ($task.IsFaulted -or $task.IsCanceled) { Write-Wrapped "Couldn't reach GitHub. Check your internet." ([ConsoleColor]::Red); return }
        if (-not $task.Result.IsSuccessStatusCode) { Write-Wrapped ("GitHub said {0} for {1} ({2})." -f [int]$task.Result.StatusCode, $repo, $branch) ([ConsoleColor]::Red); return }
        $zip = Join-Path $work 'san.zip'
        [IO.File]::WriteAllBytes($zip, $task.Result.Content.ReadAsByteArrayAsync().Result)
        Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'x') -Force
        $top = Get-ChildItem (Join-Path $work 'x') -Directory | Select-Object -First 1
        $src = if ($top) { Join-Path $top.FullName 'drive' } else { $null }
        if (-not $src -or -not (Test-Path (Join-Path $src 'SanChat\chat.ps1'))) { Write-Wrapped "That download doesn't look like San Chat (no drive\SanChat\chat.ps1)." ([ConsoleColor]::Red); return }

        # ---- compare ----
        $diff = Compare-SanApp $src $DriveRoot
        $newVer = try { ([IO.File]::ReadAllText((Join-Path $src 'SanChat\VERSION'))).Trim() } catch { '?' }
        $curVer = Get-SanVersion
        $total = $diff.added.Count + $diff.changed.Count + $diff.removed.Count
        if ($total -eq 0) { Write-Dim "You're up to date (v$curVer)."; return }
        Write-Dim ("update available: v{0} -> v{1} from github.com/{2}" -f $curVer, $newVer, $repo)
        foreach ($p in $diff.changed) { Write-Dim ('  changed  ' + $p) }
        foreach ($p in $diff.added)   { Write-Dim ('  new      ' + $p) }
        foreach ($p in $diff.removed) { Write-Dim ('  removed  ' + $p) }
        Write-Dim 'your key, memory, history and notes are not touched.'
        # never go backwards by accident (e.g. the stick has changes that aren't on GitHub yet)
        $older = $false
        try { $older = ([version]$newVer -le [version]$curVer) } catch { $older = $true }
        $ask = "Install these {0} file changes?" -f $total
        if ($older) {
            Write-Host ("  careful: GitHub has v{0}, which is not newer than this drive's v{1}. Installing would go back." -f $newVer, $curVer) -ForegroundColor Yellow
            $ask = 'Install the GitHub version anyway?'
        }
        if (-not (Confirm-San $ask)) { Write-Dim 'Not updated.'; return }

        # ---- apply ----
        Copy-SanApp $src $DriveRoot $diff -Prune
        $cfgPath = Join-Path $Here 'config.json'
        if (-not (Test-Path $cfgPath)) { Copy-Item (Join-Path $Here 'config.example.json') $cfgPath }
        $how = if ($cfg.auto_reload) { 'San reloads itself in a moment.' } else { 'Type /reload to use it.' }
        Write-Host ("  updated to v{0}. {1}" -f $newVer, $how) -ForegroundColor Green
    } catch {
        Write-Wrapped ("Update failed: " + $_.Exception.Message) ([ConsoleColor]::Red)
    } finally {
        Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}
