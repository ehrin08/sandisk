# San Chat - live reload. Notices new app code on the drive (deploy.ps1, /update) while San is open
# and asks chat.ps1 to run San again from disk, in the same window, keeping the conversation. ASCII only.

$script:SanReloadSignal  = ([string][char]1) + 'reload'      # Read-SanInput returns this: new code, reload now
$script:SanReloadBad     = ([string][char]1) + 'reload-bad'  # ... or this: new code has a syntax error, stay put
$script:CodeStampStart   = $null    # fingerprint of the code San is running
$script:CodeStampSeen    = $null    # last fingerprint seen, to wait until a copy has finished
$script:CodeStampBad     = $null    # a fingerprint whose code didn't parse (warned once)
$script:CodeBadReason    = ''
$script:CodeCheckNext    = [datetime]::MinValue
$script:SanVersionStart  = $null

# San's own code: the .ps1 files in SanChat\ and SanChat\lib\, plus VERSION. Never your data.
function Get-SanCodeFiles {
    $files = @(Get-ChildItem -LiteralPath $Here -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -eq '.ps1' -or $_.Name -eq 'VERSION' })
    $files += @(Get-ChildItem -LiteralPath (Join-Path $Here 'lib') -File -Filter '*.ps1' -Force -ErrorAction SilentlyContinue)
    return $files
}

# Cheap fingerprint (names, sizes, times; no file reads), so it can run every couple of seconds.
function Get-SanCodeStamp {
    try {
        $parts = Get-SanCodeFiles | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.Name, $_.Length, $_.LastWriteTimeUtc.Ticks }
        return (@($parts) -join ';')
    } catch { return $null }
}

function Initialize-SanCodeWatch {
    $script:CodeStampStart = Get-SanCodeStamp
    $script:CodeStampSeen = $script:CodeStampStart
    $script:SanVersionStart = Get-SanVersion
}

# $null when every .ps1 parses, else "file (line n: message)" for the first one that doesn't.
function Test-SanCodeHealthy {
    foreach ($f in (Get-SanCodeFiles | Where-Object { $_.Extension -eq '.ps1' })) {
        $tokens = $null; $errs = $null
        try { [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs) }
        catch { return ('{0} ({1})' -f $f.Name, $_.Exception.Message) }
        if ($errs -and @($errs).Count -gt 0) { return ('{0} (line {1}: {2})' -f $f.Name, $errs[0].Extent.StartLineNumber, $errs[0].Message) }
    }
    return $null
}

# Run from the idle check while San waits for input. Returns $SanReloadSignal, $SanReloadBad or $null.
function Test-SanCodeChanged {
    if (-not $cfg.auto_reload -or -not $script:CodeStampStart) { return $null }
    if ((Get-Date) -lt $script:CodeCheckNext) { return $null }
    $script:CodeCheckNext = (Get-Date).AddSeconds(2)
    $now = Get-SanCodeStamp
    if (-not $now -or $now -eq $script:CodeStampStart -or $now -eq $script:CodeStampBad) { $script:CodeStampSeen = $now; return $null }
    if ($now -ne $script:CodeStampSeen) { $script:CodeStampSeen = $now; return $null }   # still changing: wait for the copy to finish
    $bad = Test-SanCodeHealthy
    if ($bad) { $script:CodeStampBad = $now; $script:CodeBadReason = $bad; return $script:SanReloadBad }
    return $script:SanReloadSignal
}

# Hands what should survive the reload to the next run of main.ps1 (same process), then asks chat.ps1 to reload.
function Request-SanReload($cfg, $history) {
    try { Save-RecentTurns $cfg $history; $script:SanUnsaved = $false } catch {}
    $global:SanCarry = @{
        history  = $history
        api_key  = $cfg.api_key            # a /lock'ed key stays unlocked
        pc       = $script:SanPc
        clip     = $script:SanClipText     # so leaving a borrowed PC still clears it
        inputs   = $script:InputHistory    # up-arrow history
        unsaved  = $script:SanUnsaved
    }
    if ($script:PausedHandle) { try { $script:PausedHandle.Dispose() } catch {}; $script:PausedHandle = $null }
    Close-SanToast
    $new = Get-SanVersion
    if ($new -ne $script:SanVersionStart) { Write-Dim ('San got updated (v{0} -> v{1}), reloading...' -f $script:SanVersionStart, $new) }
    else { Write-Dim 'new San code on the drive, reloading...' }
    $global:SanNext = 'reload'
}

# Start of a reloaded run: put back what Request-SanReload kept. Returns the carried state, or $null.
function Restore-SanCarry($cfg) {
    $c = $global:SanCarry
    $global:SanCarry = $null
    if (-not $c) { return $null }
    if ($c.api_key) { $cfg.api_key = $c.api_key }
    if ($c.pc) { $pc = $c.pc.Clone(); $pc.isNew = $false; $script:SanPc = $pc }
    if ($c.clip) { $script:SanClipText = $c.clip }
    if ($c.inputs) { foreach ($i in $c.inputs) { [void]$script:InputHistory.Add($i) } }
    $script:SanUnsaved = [bool]$c.unsaved
    return $c
}
