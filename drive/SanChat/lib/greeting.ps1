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
    return $true
}

# One line about the PC: asks a new PC's name, greets a familiar one by name.
function Show-SanPcWelcome($cfg, $pc) {
    if (-not $pc) { return }
    if ($pc.isNew) {
        Write-Wrapped ('First time on this PC ({0}). What should I call it? (Enter to skip)' -f $pc.pc) $BotColor
        $name = ''
        if (Test-InteractiveConsole) { try { $name = ([string](Read-Host '  name')).Trim() } catch { $name = '' } }
        if ($name -and (Set-SanPcName $name)) { Write-Dim ('Got it, I''ll remember "{0}".' -f $pc.name) }
        else { Write-Dim 'ok. /pcname <name> names it later.' }
        return
    }
    $label = Get-SanPcLabel $pc
    $your = if ($pc.name) { 'your ' } else { '' }
    Write-Wrapped ('Back on {0}{1}: visit #{2}, last here {3}.' -f $your, $label, $pc.visits, (Format-SanAgo $pc.prevLast)) $BotColor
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
