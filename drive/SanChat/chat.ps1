# San Chat v2 - a terminal AI chat that lives on a flash drive.
# Brain: Google Gemini API. Runs on stock Windows PowerShell 5.1 (no installs).
# Keep every .ps1 here ASCII-only: PS 5.1 reads BOM-less scripts as ANSI.

. (Join-Path $PSScriptRoot 'lib\core.ps1')   # paths, config ($cfg), colors, all libs

function Save-Transcript($cfg, $history) {
    $lines = New-Object System.Collections.ArrayList
    foreach ($m in $history) {
        $t = (@($m.parts) | Where-Object { $_.text -and -not $_.thought } | ForEach-Object { [string]$_.text }) -join ''
        if (-not $t) { continue }
        $who = if ($m.role -eq 'user') { $cfg.user_name } else { $cfg.bot_name }
        [void]$lines.Add("${who}: $t"); [void]$lines.Add('')
    }
    if ($lines.Count -eq 0) { return $null }
    New-Item -ItemType Directory -Force $HistoryDir | Out-Null
    $file = Join-Path $HistoryDir ('chat-{0}.txt' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    [IO.File]::WriteAllLines($file, [string[]]$lines, $Utf8NoBom)
    return $file
}

# ---------- start ----------
try { $Host.UI.RawUI.WindowTitle = 'San Chat' } catch {}

$factCount = if ($cfg.memory) { (Get-MemoryFacts).Count } else { 0 }
Show-Intro $cfg $factCount
Show-Banner $cfg $factCount

if (-not $cfg.api_key) {
    $cfg.api_key = Read-ApiKey
    if (-not $cfg.api_key) { Write-Host '  No key entered. Bye!' -ForegroundColor Yellow; Start-Sleep 2; exit }
    Save-SanConfig $cfg
    Show-Banner $cfg $factCount
}

$history = New-Object System.Collections.ArrayList
foreach ($t in (Get-RecentTurns $cfg)) { [void]$history.Add($t) }

Write-SanWhereabouts
$spaceWarn = Get-SanSpaceWarning
if ($spaceWarn) { Write-Host ('  ' + $spaceWarn) -ForegroundColor Yellow }

if (Show-SanGreeting $cfg) {
    # first start today: the greeting replaces the welcome line
} elseif ($history.Count -gt 0 -or $factCount -gt 0) {
    Write-Wrapped ("Welcome back! {0} here, I remember where we left off." -f $cfg.bot_name) $BotColor
} else {
    Write-Wrapped ("Hey! I'm {0}. What's up?" -f $cfg.bot_name) $BotColor
}
Write-Host ''

# ---------- chat loop ----------
while ($true) {
    $msg = Read-SanInput ('{0} > ' -f $cfg.user_name) $UserColor
    if ($null -eq $msg) { break }   # input closed
    $msg = $msg.Trim()
    if ($msg -eq '') { continue }

    # (if/elseif, not switch: inside a switch, break/continue act on the switch, not this loop)
    if ($msg -match '^/(exit|quit|bye)$') { break }
    if ($msg -eq '/help') { Show-Help; continue }
    if ($msg -eq '/clear') {
        $history.Clear(); Save-RecentTurns $cfg $history
        Show-Banner $cfg (Get-MemoryFacts).Count
        Write-Wrapped 'Fresh start. What now?' $BotColor; Write-Host ''; continue
    }
    if ($msg -eq '/memory') {
        $facts = Get-MemoryFacts
        if ($facts.Count -eq 0) { Write-Dim "I don't remember anything about you yet." }
        else { Write-Dim 'What I remember about you:'; foreach ($f in $facts) { Write-Dim ('- ' + $f) } }
        Write-Host ''; continue
    }
    if ($msg -eq '/forget') {
        if (Confirm-San 'Wipe everything San remembers about you?') {
            Clear-Memory; $history.Clear(); Write-Dim 'Memory wiped.'
        } else { Write-Dim 'Kept.' }
        Write-Host ''; continue
    }
    if ($msg -eq '/save') {
        $f = Save-Transcript $cfg $history
        if ($f) { Write-Dim "saved: $f" } else { Write-Dim 'nothing to save yet' }
        Write-Host ''; continue
    }
    if ($msg -eq '/key') {
        $k = Read-ApiKey
        if ($k) { $cfg.api_key = $k; Save-SanConfig $cfg; Write-Dim 'key saved.' }
        Write-Host ''; continue
    }
    if ($msg -match '^/(auto|fast|smart)$') { Set-SanMode $cfg $Matches[1]; Write-Host ''; continue }
    if ($msg -eq '/usage') { Show-SanUsage $cfg; Write-Host ''; continue }
    if ($msg -match '^/city(\s+(.*))?$') { Set-SanCity $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -eq '/today') { [void](Show-SanGreeting $cfg -Force); Write-Host ''; continue }
    if ($msg -eq '/health') { Show-SanHealth; Write-Host ''; continue }
    if ($msg -eq '/whereabouts') { Show-SanWhereabouts; Write-Host ''; continue }
    if ($msg -eq '/owner') { Set-SanOwner $cfg; Write-Host ''; continue }
    if ($msg -match '^/model(\s+(\S+))?$') { Invoke-SanModelSwitch $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/cmd(\s+(.*))?$') {
        $task = $Matches[2]
        if (-not $task) { Write-Dim 'usage: /cmd <what you want to do>' } else { Invoke-SanCommandHelper $cfg $task }
        Write-Host ''; continue
    }
    if ($msg.StartsWith('/')) { Write-Dim 'unknown command, try /help'; Write-Host ''; continue }

    $mark = $history.Count
    [void]$history.Add(@{ role = 'user'; parts = @(@{ text = $msg }) })
    Write-Host ''
    $r = Invoke-SanTurn $cfg $history
    if ($r.ok) {
        Save-RecentTurns $cfg $history
    } else {
        # drop the unanswered turn (and any half-done tool steps) so you can retry
        $history.RemoveRange($mark, $history.Count - $mark)
        Write-Wrapped $r.error ([ConsoleColor]::Red)
    }
    Write-Host ''
}

if ($cfg.save_history) { $f = Save-Transcript $cfg $history; if ($f) { Write-Dim "saved: $f" } }
Write-Host ('  {0}: later!' -f $cfg.bot_name) -ForegroundColor $BotColor
Start-Sleep -Milliseconds 800
