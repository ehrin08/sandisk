# San Chat - daily greeting: hello, date, weather (wttr.in, free, no key), requests left, last note. ASCII only.

$script:GreetPath = Join-Path $MemDir 'greeting.json'

$script:WeatherTask = $null

# Fire the weather request early (before the intro) so it's ready by the time the greeting shows.
function Start-SanWeather($cfg) {
    try {
        $city = [Uri]::EscapeDataString(([string]$cfg.weather_city).Trim())
        $uri = 'https://wttr.in/{0}?format=%25l:+%25C+%25t' -f $city
        $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Get), $uri
        $req.Headers.Add('User-Agent', 'curl/8')
        $script:WeatherTask = $script:Client.SendAsync($req)
    } catch { $script:WeatherTask = $null }
}

function Test-SanGreetingDue($cfg) {
    if (-not $cfg.greeting) { return $false }
    return ((Read-JsonObject $GreetPath).last -ne (Get-Date).ToString('yyyy-MM-dd'))
}

# One line like "Manila: Partly cloudy +31C", or $null if offline / slow (3 s max from now).
function Get-SanWeather($cfg) {
    try {
        if (-not $script:WeatherTask) { Start-SanWeather $cfg }
        $task = $script:WeatherTask
        $script:WeatherTask = $null
        if (-not $task) { return $null }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        if (-not $task.IsCompleted) {
            while (-not $task.IsCompleted -and $sw.ElapsedMilliseconds -lt 3000) { Show-Spinner '  checking the weather '; Start-Sleep -Milliseconds 80 }
            Clear-Spinner '  checking the weather '
        }
        if (-not $task.IsCompleted -or $task.IsFaulted -or -not $task.Result.IsSuccessStatusCode) { return $null }
        $t = $Utf8NoBom.GetString($task.Result.Content.ReadAsByteArrayAsync().Result).Trim()
        if (-not $t -or $t.Length -gt 120 -or $t -match '(?i)unknown location|<html|error') { return $null }
        return $t
    } catch { return $null }
}

function Get-SanLastNote {
    $p = Join-Path $Here 'notes.txt'
    if (-not (Test-Path $p)) { return $null }
    $last = Get-Content $p -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } | Select-Object -Last 1
    if (-not $last) { return $null }
    return ($last -replace '^\[[^\]]+\]\s*', '')
}

# Shows the greeting on the first start of the day (or always with -Force). Returns $true if shown.
function Show-SanGreeting($cfg, [switch]$Force) {
    if (-not $Force) {
        if (-not $cfg.greeting) { return $false }
        $g = Read-JsonObject $GreetPath
        $today = (Get-Date).ToString('yyyy-MM-dd')
        if ($g.last -eq $today) { return $false }
        Write-JsonObject $GreetPath @{ last = $today }
    }
    $now = Get-Date
    $hello = if ($now.Hour -lt 12) { 'Good morning' } elseif ($now.Hour -lt 18) { 'Good afternoon' } else { 'Good evening' }
    $who = if ($cfg.user_name -and $cfg.user_name -ne 'You') { ', ' + $cfg.user_name } else { '' }
    Write-Wrapped ('{0}{1}! It''s {2}.' -f $hello, $who, $now.ToString('dddd, MMMM d')) $BotColor

    $weather = Get-SanWeather $cfg
    if ($weather) { Write-Dim ('weather: ' + $weather) }
    elseif (-not ([string]$cfg.weather_city).Trim()) { Write-Dim 'tip: set your city with /city <name> to get the weather here' }
    $left = Get-SanLeft ([string]$cfg.model)
    if ($null -ne $left) { Write-Dim ('{0}: {1} of {2} free requests left today' -f $cfg.model, $left, (Get-SanLimit $cfg.model)) }
    $note = Get-SanLastNote
    if ($note) {
        if ($note.Length -gt 90) { $note = $note.Substring(0, 87) + '...' }
        Write-Dim ('last note: ' + $note)
    }
    $next = Get-SanPendingReminders; $next = @($next | Select-Object -First 1)
    if ($next.Count) { Write-Dim ('next reminder: {0} - {1}' -f (Format-SanDue $next[0].due), $next[0].text) }
    $nudge = Get-SanBackupNudge
    if ($nudge) { Write-Dim $nudge }
    return $true
}

# New PC: ask its name and whether it's yours. Runs before the key unlock, so a borrowed PC is never offered "remember".
function Request-SanPcIdentity($cfg, $pc) {
    if (-not $pc -or -not $pc.isNew -or -not (Test-InteractiveConsole)) { return }
    Write-Wrapped ('First time on this PC ({0}). What should I call it? (Enter to skip)' -f $pc.pc) $BotColor
    $name = ''
    try { $name = ([string](Read-Host '  name')).Trim() } catch { $name = '' }
    if ($name) { [void](Set-SanPcName $name) }
    $mine = Confirm-San 'Is this your own PC? (no = borrowed, school or shared: I leave nothing behind)'
    [void](Set-SanPcOwner $cfg $(if ($mine) { 'mine' } else { 'borrowed' }))
}

# One line about the PC, shown just above the greeting.
function Show-SanPcWelcome($cfg, $pc) {
    if (-not $pc) { return }
    $label = Get-SanPcLabel $pc
    $borrowed = ($pc.owner -eq 'borrowed')
    if ($pc.isNew) {
        if ($pc.name) { Write-Wrapped ('Nice to meet you, {0}.' -f $label) $BotColor }
        else { Write-Dim 'new PC. /pcname <name> names it.' }
    } else {
        $your = if ($pc.name -and -not $borrowed) { 'your ' } else { '' }
        Write-Wrapped ('Back on {0}{1}: visit #{2}, last here {3}.' -f $your, $label, $pc.visits, (Format-SanAgo $pc.prevLast)) $BotColor
    }
    $notes = @($pc.notes | Where-Object { $_ })
    if (-not $pc.isNew -and $notes.Count -gt 0) {
        Write-Dim 'notes for this PC:'
        foreach ($n in ($notes | Select-Object -Last 3)) { Write-Dim ('- ' + $n) }
        if ($notes.Count -gt 3) { Write-Dim ('({0} more: /pcnote)' -f ($notes.Count - 3)) }
    }
    if ($borrowed) {
        Write-Dim 'borrowed PC: no remembered key, and I clear what I copy when you leave. /borrowed off if it''s yours.'
        Write-SanBorrowedWarnings
    }
}

function Set-SanBorrowedCommand($cfg, [string]$arg) {
    $arg = ([string]$arg).Trim().ToLower()
    if (-not $arg) {
        $state = if (Test-SanBorrowedPc) { 'borrowed' } else { 'yours' }
        Write-Dim ('this PC counts as {0}. /borrowed on or /borrowed off to change it.' -f $state); return
    }
    if ($arg -notin 'on', 'off') { Write-Dim 'usage: /borrowed [on|off]'; return }
    $owner = if ($arg -eq 'on') { 'borrowed' } else { 'mine' }
    if (-not (Set-SanPcOwner $cfg $owner)) { Write-Dim "couldn't save that."; return }
    if ($owner -eq 'borrowed') {
        Write-Dim 'ok, borrowed PC: I won''t remember the key here and I clear what I copy when you leave.'
        Write-SanBorrowedWarnings
    } else { Write-Dim 'ok, this PC is yours.' }
}

function Set-SanPcNameCommand([string]$name) {
    $name = ([string]$name).Trim()
    if (-not $name) { Write-Dim ('usage: /pcname <name>   (now: {0})' -f (Get-SanPcLabel (Get-SanPcInfo))); return }
    if (Set-SanPcName $name) { Write-Dim ('ok, this PC is "{0}" now.' -f (Get-SanPcLabel (Get-SanPcInfo))) }
    else { Write-Dim "couldn't save the name." }
}

function Set-SanCity($cfg, [string]$city) {
    $city = ([string]$city).Trim()
    if (-not $city) { Write-Dim ('usage: /city <name>   (now: {0})' -f $(if ($cfg.weather_city) { $cfg.weather_city } else { 'not set' })); return }
    $cfg.weather_city = $city
    Save-SanConfig $cfg
    $w = Get-SanWeather $cfg
    if ($w) { Write-Dim ('saved. weather: ' + $w) } else { Write-Dim "saved, but the weather service didn't answer just now." }
}
