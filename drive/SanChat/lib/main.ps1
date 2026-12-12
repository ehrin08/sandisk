# San Chat - the chat itself. Started (and re-started after new code lands) by ..\chat.ps1. ASCII only.
param(
    [switch]$Resume,    # restarted after the drive came back at a new letter (no intro, no visit counted)
    [switch]$Reloaded,  # new code was loaded: carry on with the same conversation
    [switch]$Gui        # run in the San window instead of the console (chat.ps1 decides)
)

. (Join-Path $PSScriptRoot 'core.ps1')   # paths, config ($cfg), colors, all libs
if ($Gui) { . (Join-Path $PSScriptRoot 'gui.ps1') }   # the window: redefines the console functions
$carry = if ($Reloaded) { Restore-SanCarry $cfg } else { $null }

# Send one user turn (text, image or voice) and handle the reply. Shared by typing, /retry, /snip, /talk.
function Send-SanMessage($cfg, $history, $turn, [switch]$NoQueue) {
    $script:SanLastSendOk = $false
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
        $script:SanLastSendOk = $true
        Add-SanDatasetEntry $cfg $history $mark
        try { Save-RecentTurns $cfg $history; $script:SanUnsaved = $false }
        catch { if (Test-SanDriveHere) { throw }; $script:SanUnsaved = $true }   # saved once the drive is back
        Invoke-SanSound $cfg 'reply'
        Invoke-SanSpeech $cfg $r.text
    } else {
        # drop the unanswered turn (and any half-done tool steps) so you can retry
        $history.RemoveRange($mark, $history.Count - $mark)
        if ($r.offline -and -not $NoQueue) {
            Add-SanOutbox $turn
            Invoke-SanSound $cfg 'error'
            Write-Wrapped 'No internet right now. I''ll send it by myself as soon as you''re back online (/outbox to see or drop it).' ([ConsoleColor]::Yellow)
            return
        }
        Invoke-SanSound $cfg 'error'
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
if (-not $Reloaded) { Show-Banner $cfg $factCount }   # a reload keeps the chat on screen
if (-not $Resume) { Invoke-SanSound $cfg 'boot' }

# Count this visit and, on a new PC, ask its name and whether it's yours (before the key: borrowed PCs never remember it).
$pc = if ($Resume) { Get-SanPcInfo } else { Write-SanWhereabouts }   # (a reload already put the PC back)
Request-SanPcIdentity $cfg $pc

if ((Test-SanKeyLocked $cfg) -and -not $cfg.api_key) {   # (after a reload the key is still unlocked)
    if (-not (Unlock-SanApiKey $cfg)) { Write-Host '  Still locked. Bye!' -ForegroundColor Yellow; Start-Sleep 2; exit }
    Show-Banner $cfg $factCount
} elseif (-not $cfg.api_key) {
    $cfg.api_key = Read-ApiKey
    if (-not $cfg.api_key) { Write-Host '  No key entered. Bye!' -ForegroundColor Yellow; Start-Sleep 2; exit }
    Save-SanConfig $cfg
    Show-Banner $cfg $factCount
    Write-Dim 'tip: type /lock to protect the key with a passphrase, in case you lose the drive.'
}

if (-not $Reloaded -and -not $Resume) { [void](Invoke-SanAutoSync $cfg) }   # memory, notes, reminders and chat from the phone
$history = New-Object System.Collections.ArrayList
$past = if ($carry -and $carry.history) { $carry.history } else { Get-RecentTurns $cfg }
foreach ($t in $past) { [void]$history.Add($t) }

if (-not $Reloaded) { Update-SanWatcher }   # an older auto-pop watcher on this PC gets the new one (reminders)
$spaceWarn = if ($Reloaded) { $null } else { Get-SanSpaceWarning }
if ($spaceWarn) { Write-Host ('  ' + $spaceWarn) -ForegroundColor Yellow }

if ($Reloaded) {
    Write-Wrapped ('Reloaded with the newest code (v{0}). Same chat, carry on.' -f (Get-SanVersion)) $BotColor
    Write-Host ''
} elseif ($Resume) {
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
if (-not $Reloaded -and (Show-SanDueReminders -Missed) -gt 0) { Write-Host '' }   # ones that came due while San was closed
if (-not $Reloaded -and -not $Resume) { Show-SanPracticeNudge $cfg }
if (-not $Reloaded -and -not $Resume) { Invoke-SanAutoBackup $cfg }
if ($Reloaded) { Import-SanOutbox } else { Show-SanOutboxAtStart $cfg $history }   # messages that never went out

Initialize-SanCodeWatch
# while waiting for input: notice the drive being pulled out, reminders coming due, and new San code
$script:IdleCheckFn = {
    $s = Update-SanPresence
    if (-not $s) { $s = Test-SanCodeChanged }
    if (-not $s) { $s = Test-SanBackOnline }
    $s
}

# ---------- chat loop ----------
while ($true) {
    $msg = Read-SanInput ('{0} > ' -f $cfg.user_name) $UserColor
    if ($null -eq $msg) { break }   # input closed
    if ($msg -eq $SanReminderSignal) { [void](Show-SanDueReminders); Write-Host ''; continue }
    if ($msg -eq $SanOnlineSignal) { Write-Dim 'back online - sending what was waiting...'; Send-SanOutbox $cfg $history; Write-Host ''; continue }
    if ($msg -eq $SanReloadSignal) { Request-SanReload $cfg $history; break }
    if ($msg -eq $SanReloadBad) {
        Write-Host ('  New San code on the drive has an error in {0}. Staying on this version; fix it and I reload by myself.' -f $CodeBadReason) -ForegroundColor Yellow
        Write-Host ''; continue
    }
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
    if ($msg -match '^/export(\s+(.*))?$') { Export-SanChat $cfg $history $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/history(\s+(.*))?$') { Invoke-SanHistoryCommand $cfg $history $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/(good|bad)$') { Set-SanDatasetRating $cfg $Matches[1] ''; Write-Host ''; continue }
    if ($msg -match '^/fix(\s+([\s\S]*))?$') { Set-SanDatasetRating $cfg 'fix' $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/dataset(\s+(.*))?$') { Invoke-SanDatasetCommand $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/practice(\s+(.*))?$') { Invoke-SanPractice $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/outbox(\s+(.*))?$') { Invoke-SanOutboxCommand $cfg $history $Matches[2]; Write-Host ''; continue }
    if ($msg -eq '/key') { Set-SanApiKey $cfg; Write-Host ''; continue }
    if ($msg -eq '/lock') { Lock-SanApiKey $cfg; Write-Host ''; continue }
    if ($msg -eq '/lock off') { Unlock-SanApiKeyForGood $cfg; Write-Host ''; continue }
    if ($msg -eq '/forgetpc') { Remove-SanPcTrust $cfg; Write-Host ''; continue }
    if ($msg -eq '/undo') {
        $gone = Remove-LastExchange $history
        if ($gone) { Remove-SanDatasetLast $cfg }
        if ($gone) { Save-RecentTurns $cfg $history; $t = Get-SanPartText $gone; if ($t.Length -gt 60) { $t = $t.Substring(0, 57) + '...' }; Write-Dim "removed: $t" }
        else { Write-Dim 'nothing to undo' }
        Write-Host ''; continue
    }
    if ($msg -eq '/retry') {
        $gone = Remove-LastExchange $history
        if (-not $gone) { Write-Dim 'nothing to retry yet'; Write-Host ''; continue }
        Remove-SanDatasetLast $cfg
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
    if ($msg -match '^/clip(\s+(.*))?$') {
        $r = New-SanClipTurn $Matches[2]
        if ($r.error) { Write-Dim $r.error } else { Write-Dim $r.note; Send-SanMessage $cfg $history $r.turn }
        Write-Host ''; continue
    }
    if ($msg -match '^/grab\s+save(\s+(.*))?$') { Save-SanGrab $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/grab(\s+(.*))?$') {
        $a = Split-SanPathArg $Matches[2]
        $r = if ($a) { New-SanFileTurn $a.path $a.rest } else { New-SanFileTurn '' '' }
        if ($r.error) { Write-Dim $r.error } else { Write-Dim $r.note; Send-SanMessage $cfg $history $r.turn }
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
    if ($msg -match '^/sounds(\s+(.*))?$') { Set-SanSounds $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -eq '/theme') { Select-SanTheme $cfg (Get-MemoryFacts).Count; Write-Host ''; continue }
    if ($msg -eq '/update') { Invoke-SanUpdate $cfg; Write-Host ''; continue }
    if ($msg -eq '/reload') {
        $bad = Test-SanCodeHealthy
        if ($bad) { Write-Host ('  Can''t reload: {0}' -f $bad) -ForegroundColor Yellow; Write-Host ''; continue }
        Request-SanReload $cfg $history; break
    }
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
    if ($msg -match '^/sync(\s+(.*))?$') { Invoke-SanSyncCommand $cfg $Matches[2] $history; Write-Host ''; continue }
    if ($msg -match '^/borrowed(\s+(.*))?$') { Set-SanBorrowedCommand $cfg $Matches[2]; Write-Host ''; continue }
    if ($msg -match '^/pcname(\s+(.*))?$') { Set-SanPcNameCommand $Matches[2]; Write-Host ''; continue }
    if ($msg -eq '/panic') {
        if (Invoke-SanPanic) { $script:SanPanicked = $true; break }
        Write-Host ''; continue
    }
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

if ($global:SanNext -eq 'reload') { exit }   # chat.ps1 runs San again with the new code
if ($script:SanRestarted) { exit }   # the restarted San (from the drive's new letter) already said goodbye
[void](Clear-SanClipboard)          # borrowed PC: don't leave what San copied
Close-SanToast
if ($script:SanPanicked) { Start-Sleep -Milliseconds 1500; if ($Gui) { Close-SanGui }; exit }
if (-not $script:SanDriveGone -and -not $script:SanRestored) { try { [void](Invoke-SanAutoSync $cfg -Closing) } catch {} }   # hand the latest to the phone
if ($cfg.save_history -and -not $script:SanDriveGone -and -not $script:SanRestored) { try { $f = Save-Transcript $cfg $history; if ($f) { Write-Dim "saved: $f" } } catch {} }
Write-Host ('  {0}: later!' -f $cfg.bot_name) -ForegroundColor $BotColor
Invoke-SanSpeech $cfg 'Later!'
Start-Sleep -Milliseconds 800
if ($Gui) { Close-SanGui }
