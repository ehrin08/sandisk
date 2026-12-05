# San Chat v3 - a terminal AI chat that lives on a flash drive.
# Brain: Google Gemini API. Runs on stock Windows PowerShell 5.1 (no installs).
# Keep every .ps1 here ASCII-only: PS 5.1 reads BOM-less scripts as ANSI.
param([switch]$Resume)   # -Resume: restarted after the drive came back at a new letter (no intro, no visit counted)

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

# Send one user turn (text, image or voice) and handle the reply. Shared by typing, /retry, /snip, /talk.
function Send-SanMessage($cfg, $history, $turn) {
    if (@($turn.parts | Where-Object { $_.inlineData }).Count -gt 0) { Remove-SanOldMedia $history }   # keep only the newest image/clip
    $mark = $history.Count
    [void]$history.Add($turn)
    Write-Host ''
    try { $r = Invoke-SanTurn $cfg $history }
    catch {
        if (Test-SanDriveHere) { throw }
        $r = @{ ok = $false; error = 'The flash drive was unplugged mid-reply.' }
    }
    if ($r.ok) {
        try { Save-RecentTurns $cfg $history; $script:SanUnsaved = $false }
        catch { if (Test-SanDriveHere) { throw }; $script:SanUnsaved = $true }   # saved once the drive is back
        Invoke-SanSpeech $cfg $r.text
    } else {
        # drop the unanswered turn (and any half-done tool steps) so you can retry
        $history.RemoveRange($mark, $history.Count - $mark)
        Write-Wrapped $r.error ([ConsoleColor]::Red)
    }
}

function New-SanImageTurn($shot, [string]$question) {
    if (-not $question) { $question = 'What do you see here? Explain anything that looks important or wrong.' }
    return @{ role = 'user'; parts = @(@{ text = $question }, @{ inlineData = @{ mimeType = $shot.mime; data = $shot.data } }) }
}

# ---------- start ----------
# Another San window is waiting for this drive to come back: it picks up from here, so this one steps aside.
if (-not $Resume -and (Test-SanOtherWindowPaused)) { exit }
try { $Host.UI.RawUI.WindowTitle = 'San Chat' } catch {}
if (-not $Resume -and (Test-SanGreetingDue $cfg)) { Start-SanWeather $cfg }   # fetch while the intro plays
Initialize-SanPresence
Enter-SanOpen   # while San is open it shows reminders itself, so the watcher stays quiet

$factCount = if ($cfg.memory) { (Get-MemoryFacts).Count } else { 0 }
if (-not $Resume) { Show-Intro $cfg $factCount }
Show-Banner $cfg $factCount

# Count this visit and, on a new PC, ask its name and whether it's yours (before the key: borrowed PCs never remember it).
$pc = if ($Resume) { Get-SanPcInfo } else { Write-SanWhereabouts }
Request-SanPcIdentity $cfg $pc

if (Test-SanKeyLocked $cfg) {
    if (-not (Unlock-SanApiKey $cfg)) { Write-Host '  Still locked. Bye!' -ForegroundColor Yellow; Start-Sleep 2; exit }
    Show-Banner $cfg $factCount
} elseif (-not $cfg.api_key) {
    $cfg.api_key = Read-ApiKey
    if (-not $cfg.api_key) { Write-Host '  No key entered. Bye!' -ForegroundColor Yellow; Start-Sleep 2; exit }
    Save-SanConfig $cfg
    Show-Banner $cfg $factCount
    Write-Dim 'tip: type /lock to protect the key with a passphrase, in case you lose the drive.'
}

$history = New-Object System.Collections.ArrayList
foreach ($t in (Get-RecentTurns $cfg)) { [void]$history.Add($t) }

Update-SanWatcher   # an older auto-pop watcher on this PC gets the new one (reminders)
$spaceWarn = Get-SanSpaceWarning
if ($spaceWarn) { Write-Host ('  ' + $spaceWarn) -ForegroundColor Yellow }

if ($Resume) {
    Show-SanRecap $cfg $history
    Write-Wrapped 'Back! The drive got a new letter, so I restarted from it. Carry on.' $BotColor
    Write-Host ''
} else {
Show-SanPcWelcome $cfg $pc

if (Show-SanGreeting $cfg) {
    # first start today: the greeting replaces the welcome line
} elseif ($history.Count -gt 0 -or $factCount -gt 0) {
    Write-Wrapped ("Welcome back! {0} here, I remember where we left off." -f $cfg.bot_name) $BotColor
} else {
    Write-Wrapped ("Hey! I'm {0}. What's up?" -f $cfg.bot_name) $BotColor
}
Write-Host ''
}
if ((Show-SanDueReminders -Missed) -gt 0) { Write-Host '' }   # ones that came due while San was closed

$script:IdleCheckFn = { Update-SanPresence }   # notice the drive being pulled out while waiting for input

# ---------- chat loop ----------
while ($true) {
    $msg = Read-SanInput ('{0} > ' -f $cfg.user_name) $UserColor
    if ($null -eq $msg) { break }   # input closed
    if ($msg -eq $SanReminderSignal) { [void](Show-SanDueReminders); Write-Host ''; continue }
    if ($msg -eq $SanUnplugged) {
        [void](Clear-SanClipboard)   # borrowed PC: don't leave what San copied
        $root = Wait-SanDriveBack
        if (-not $root) { $script:SanDriveGone = $true; break }
        if ($root -ne $DriveRoot) { Restart-SanFrom $root $cfg $history; $script:SanDriveGone = $true; $script:SanRestarted = $true; break }
        if ($script:SanUnsaved) { try { Save-RecentTurns $cfg $history; $script:SanUnsaved = $false } catch {} }
        Show-Banner $cfg (Get-MemoryFacts).Count
        Show-SanRecap $cfg $history
        Write-Wrapped 'Welcome back! The drive is in again. Carry on.' $BotColor
        Write-Host ''; continue
    }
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
    if ($msg -eq '/key') { Set-SanApiKey $cfg; Write-Host ''; continue }
    if ($msg -eq '/lock') { Lock-SanApiKey $cfg; Write-Host ''; continue }
    if ($msg -eq '/lock off') { Unlock-SanApiKeyForGood $cfg; Write-Host ''; continue }
    if ($msg -eq '/forgetpc') { Remove-SanPcTrust $cfg; Write-Host ''; continue }
    if ($msg -eq '/undo') {
        $gone = Remove-LastExchange $history
        if ($gone) { Save-RecentTurns $cfg $history; $t = Get-SanPartText $gone; if ($t.Length -gt 60) { $t = $t.Substring(0, 57) + '...' }; Write-Dim "removed: $t" }
        else { Write-Dim 'nothing to undo' }
        Write-Host ''; continue
    }
    if ($msg -eq '/retry') {
        $gone = Remove-LastExchange $history
        if (-not $gone) { Write-Dim 'nothing to retry yet'; Write-Host ''; continue }
        Write-Dim 'asking again...'
        Send-SanMessage $cfg $history $gone
        Write-Host ''; continue
    }
    if ($msg -match '^/copy(\s+(code))?$') { Copy-SanReply $history $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/(snip|screen)(\s+(.*))?$') {
        $area = if ($Matches[1] -eq 'snip') { 'region' } else { 'screen' }
        $q = $Matches[3]
        if ($area -eq 'region') { Write-Dim 'drag a box around what you mean (Esc cancels)' }
        $shot = Get-SanScreenshot 'all' -area $area
        if ($shot.error) { Write-Dim $shot.error; Write-Host ''; continue }
        Write-Dim ('[captured {0}, {1}x{2}]' -f $shot.what, $shot.width, $shot.height)
        Send-SanMessage $cfg $history (New-SanImageTurn $shot $q)
        Write-Host ''; continue
    }
    if ($msg -eq '/talk') {
        Stop-SanSpeech
        $rec = Read-SanVoice
        if ($rec) {
            Write-Dim ('[voice message, {0} s]' -f $rec.seconds)
            Send-SanMessage $cfg $history (New-SanVoiceTurn $rec)
        }
        Write-Host ''; continue
    }
    if ($msg -match '^/voice(\s+(.*))?$') { Set-SanVoice $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -eq '/theme') { Select-SanTheme $cfg (Get-MemoryFacts).Count; Write-Host ''; continue }
    if ($msg -eq '/update') { Invoke-SanUpdate $cfg; Write-Host ''; continue }
    if ($msg -eq '/cleanup') { Invoke-SanCleanup; Write-Host ''; continue }
    if ($msg -eq '/wifi') { foreach ($l in ((Get-SanWifiText -SpeedTest) -split "`n")) { Write-Dim $l }; Write-Host ''; continue }
    if ($msg -eq '/top') { Write-Dim 'measuring for a second...'; foreach ($l in ((Get-SanTopText) -split "`n")) { Write-Dim $l }; Write-Dim 'ask me to close one, e.g. "close spotify"'; Write-Host ''; continue }
    if ($msg -match '^/(auto|fast|smart)$') { Set-SanMode $cfg $Matches[1]; Write-Host ''; continue }
    if ($msg -eq '/usage') { Show-SanUsage $cfg; Write-Host ''; continue }
    if ($msg -match '^/city(\s+(.*))?$') { Set-SanCity $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -eq '/today') { [void](Show-SanGreeting $cfg -Force); Write-Host ''; continue }
    if ($msg -eq '/health') { Show-SanHealth; Write-Host ''; continue }
    if ($msg -eq '/whereabouts') { Show-SanWhereabouts; Write-Host ''; continue }
    if ($msg -match '^/pcnote(\s+(.*))?$') { Invoke-SanPcNoteCommand $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/reminders?(\s+(.*))?$') { Invoke-SanRemindersCommand $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/backup(\s+(.*))?$') { Invoke-SanBackup $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/restore(\s+(.*))?$') {
        if (Invoke-SanRestore $cfg $Matches[2]) {
            Write-Host '  Close and reopen San to load the restored memory and settings.' -ForegroundColor Yellow
            $script:SanRestored = $true; break
        }
        Write-Host ''; continue
    }
    if ($msg -match '^/borrowed(\s+(.*))?$') { Set-SanBorrowedCommand $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/pcname(\s+(.*))?$') { Set-SanPcNameCommand $Matches[2]; Write-Host ''; continue }
    if ($msg -eq '/owner') { Set-SanOwner $cfg; Write-Host ''; continue }
    if ($msg -match '^/model(\s+(\S+))?$') { Invoke-SanModelSwitch $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/cmd(\s+(.*))?$') {
        $task = $Matches[2]
        if (-not $task) { Write-Dim 'usage: /cmd <what you want to do>' } else { Invoke-SanCommandHelper $cfg $task }
        Write-Host ''; continue
    }
    if ($msg.StartsWith('/')) { Write-Dim 'unknown command, try /help'; Write-Host ''; continue }

    Send-SanMessage $cfg $history @{ role = 'user'; parts = @(@{ text = $msg }) }
    Write-Host ''
}

if ($script:SanRestarted) { exit }   # the restarted San (from the drive's new letter) already said goodbye
[void](Clear-SanClipboard)          # borrowed PC: don't leave what San copied
Close-SanToast
if ($cfg.save_history -and -not $script:SanDriveGone -and -not $script:SanRestored) { try { $f = Save-Transcript $cfg $history; if ($f) { Write-Dim "saved: $f" } } catch {} }
Write-Host ('  {0}: later!' -f $cfg.bot_name) -ForegroundColor $BotColor
Invoke-SanSpeech $cfg 'Later!'
Start-Sleep -Milliseconds 800
