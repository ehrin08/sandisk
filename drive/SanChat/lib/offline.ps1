# San Chat - offline queue: messages sent with no internet wait in memory\outbox.json and go out
# by themselves once Gemini is reachable again. ASCII only.

$script:SanOnlineSignal = ([string][char]1) + 'online'   # Read-SanInput returns this: back online, send the queue
$script:OutboxPath = Join-Path $MemDir 'outbox.json'
$script:SanOutbox = New-Object System.Collections.ArrayList
$script:SanOutboxHold = $false     # you said "not now" at startup: wait for /outbox send
$script:SanLastProbe = [datetime]::MinValue
$script:SanLastSendOk = $false

function Import-SanOutbox {
    $script:SanOutbox.Clear()
    foreach ($t in (Read-JsonArray $OutboxPath)) { [void]$script:SanOutbox.Add($t) }
}

function Save-SanOutbox {
    # images and voice clips stay in memory only (too big for the drive); their text is kept
    $keep = foreach ($t in $script:SanOutbox) {
        @{ role = 'user'; parts = @(@($t.parts) | ForEach-Object { if ($_.inlineData) { @{ text = '[an image or voice clip that could not be kept]' } } else { $_ } }) }
    }
    if ($script:SanOutbox.Count -eq 0) { Remove-Item $OutboxPath -Force -ErrorAction SilentlyContinue; return }
    Write-JsonArray $OutboxPath @($keep)
}

function Add-SanOutbox($turn) {
    [void]$script:SanOutbox.Add($turn)
    try { Save-SanOutbox } catch {}
}

function Get-SanOutboxPreview($turn) {
    $t = ((Get-SanPartText $turn) -replace '\s+', ' ').Trim()
    if (@($turn.parts | Where-Object { $_.inlineData }).Count) { $t = '[attachment] ' + $t }
    if ($t.Length -gt 70) { $t = $t.Substring(0, 67) + '...' }
    return $t
}

# Cheap check that Gemini's server answers (TCP connect, no request).
function Test-SanOnline([int]$timeoutMs = 1500) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $c.ConnectAsync('generativelanguage.googleapis.com', 443)
        return ($task.Wait($timeoutMs) -and $c.Connected)
    } catch { return $false } finally { $c.Dispose() }
}

# Idle check: every ~15 s while something is queued.
function Test-SanBackOnline {
    if ($script:SanOutbox.Count -eq 0 -or $script:SanOutboxHold) { return $null }
    if (((Get-Date) - $script:SanLastProbe).TotalSeconds -lt 15) { return $null }
    $script:SanLastProbe = Get-Date
    if (Test-SanOnline) { return $script:SanOnlineSignal }
    return $null
}

# Send the queue in order; stops at the first one that can't go out.
function Send-SanOutbox($cfg, $history) {
    $script:SanOutboxHold = $false
    while ($script:SanOutbox.Count -gt 0) {
        $turn = $script:SanOutbox[0]
        Write-Wrapped ('{0} > {1}' -f $cfg.user_name, (Get-SanPartText $turn)) $UserColor
        Send-SanMessage $cfg $history $turn -NoQueue
        if (-not $script:SanLastSendOk) { Write-Dim 'still not going through; I''ll keep trying.'; $script:SanLastProbe = Get-Date; break }
        $script:SanOutbox.RemoveAt(0)
        try { Save-SanOutbox } catch {}
        Write-Host ''
    }
}

# At startup: anything left from last time?
function Show-SanOutboxAtStart($cfg, $history) {
    Import-SanOutbox
    $n = $script:SanOutbox.Count
    if ($n -eq 0) { return }
    Write-Dim ('{0} message(s) didn''t send last time (no internet):' -f $n)
    foreach ($t in $script:SanOutbox) { Write-Dim ('- ' + (Get-SanOutboxPreview $t)) }
    if (Confirm-San 'Send them now?') { Send-SanOutbox $cfg $history }
    else { $script:SanOutboxHold = $true; Write-Dim 'kept. /outbox send when you want them, /outbox clear to drop them.' }
    Write-Host ''
}

# /outbox [send|clear]
function Invoke-SanOutboxCommand($cfg, $history, [string]$arg) {
    $arg = ([string]$arg).Trim().ToLower()
    if ($script:SanOutbox.Count -eq 0) { Write-Dim 'nothing waiting to be sent.'; return }
    switch ($arg) {
        'send' { Send-SanOutbox $cfg $history }
        'clear' {
            if (Confirm-San ('Drop the {0} unsent message(s)?' -f $script:SanOutbox.Count)) { $script:SanOutbox.Clear(); Save-SanOutbox; Write-Dim 'dropped.' }
            else { Write-Dim 'kept.' }
        }
        default {
            Write-Dim 'waiting for the internet:'
            $i = 1; foreach ($t in $script:SanOutbox) { Write-Dim ('{0}. {1}' -f $i, (Get-SanOutboxPreview $t)); $i++ }
            Write-Dim '/outbox send tries now, /outbox clear drops them.'
        }
    }
}
