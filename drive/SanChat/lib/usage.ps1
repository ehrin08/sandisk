# San Chat - daily usage, learned free-tier limits, model resting and fast/main routing. ASCII only.
# Google's free quota resets at midnight Pacific time, so "today" is the Pacific date.

$script:UsagePath = Join-Path $MemDir 'usage.json'
$script:Usage = $null
$script:ModelMode = $null       # auto | fast | smart (set from config on first use)

function Get-PacificNow {
    try { return [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, 'Pacific Standard Time') }
    catch { return [DateTime]::UtcNow.AddHours(-8) }
}

# Local time of the next Pacific midnight (when daily limits reset).
function Get-QuotaResetTime {
    $pt = Get-PacificNow
    return (Get-Date).Add($pt.Date.AddDays(1) - $pt)
}

function Format-Wait([TimeSpan]$t) {
    if ($t.TotalMinutes -lt 1) { return ('{0}s' -f [Math]::Max(1, [int]$t.TotalSeconds)) }
    if ($t.TotalHours -lt 1) { return ('{0}m' -f [int][Math]::Ceiling($t.TotalMinutes)) }
    return ('{0}h {1}m' -f [int][Math]::Floor($t.TotalHours), $t.Minutes)
}

function Get-SanUsage {
    if (-not $script:Usage) {
        $u = Read-JsonObject $UsagePath
        foreach ($k in 'models', 'limits', 'rest') { if (-not ($u[$k] -is [hashtable])) { $u[$k] = @{} } }
        $script:Usage = $u
    }
    $u = $script:Usage
    $today = (Get-PacificNow).ToString('yyyy-MM-dd')
    if ($u.day -ne $today) { $u.day = $today; $u.models = @{} }   # new quota day: counters restart
    return $u
}

function Save-SanUsage { if ($script:Usage) { Write-JsonObject $UsagePath $script:Usage } }

function Add-SanUsage([string]$model, [int]$tokens) {
    $u = Get-SanUsage
    if (-not $u.models.ContainsKey($model)) { $u.models[$model] = @{ requests = 0; tokens = 0 } }
    $u.models[$model].requests = [int]$u.models[$model].requests + 1
    $u.models[$model].tokens = [int]$u.models[$model].tokens + $tokens
    Save-SanUsage
}

function Get-SanRequestsToday([string]$model) {
    $u = Get-SanUsage
    if ($u.models.ContainsKey($model)) { return [int]$u.models[$model].requests } else { return 0 }
}

function Get-SanLimit([string]$model) {
    $u = Get-SanUsage
    if ($u.limits.ContainsKey($model)) { return [int]$u.limits[$model] } else { return $null }
}

# Requests left today, or $null when the limit isn't known yet.
function Get-SanLeft([string]$model) {
    $lim = Get-SanLimit $model
    if ($null -eq $lim) { return $null }
    return [Math]::Max(0, $lim - (Get-SanRequestsToday $model))
}

function Set-SanModelRest([string]$model, [datetime]$until) {
    $u = Get-SanUsage
    $u.rest[$model] = $until.ToString('o')
    Save-SanUsage
}

function Clear-SanModelRest([string]$model) {
    $u = Get-SanUsage
    if ($u.rest.ContainsKey($model)) { $u.rest.Remove($model); Save-SanUsage }
}

# When the model can be used again, or $null if it's fine now.
function Get-SanRestUntil([string]$model) {
    $u = Get-SanUsage
    $now = Get-Date
    if ($u.rest.ContainsKey($model)) {
        $t = [datetime]::Parse([string]$u.rest[$model], $null, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
        if ($t -gt $now) { return $t }
    }
    $left = Get-SanLeft $model
    if ($null -ne $left -and $left -le 0) { return (Get-QuotaResetTime) }   # used up: skip without asking Google
    return $null
}

# Pull the useful bits out of Google's 429 text.
function Read-GeminiLimitInfo([string]$msg) {
    $info = @{ limit = $null; daily = $false; retry = $null }
    if ($msg -match 'limit:\s*(\d+)') { $info.limit = [int]$Matches[1] }
    if ($msg -match '(?i)per\s*day|PerDay') { $info.daily = $true }
    if ($msg -match '(?i)retry in\s+(?:(\d+)h)?(?:(\d+)m(?!s))?(?:([\d.]+)s)?') {
        $h = [int]('0' + $Matches[1]); $m = [int]('0' + $Matches[2])
        $s = if ($Matches[3]) { [double]::Parse($Matches[3], [Globalization.CultureInfo]::InvariantCulture) } else { 0 }
        $t = New-TimeSpan -Hours $h -Minutes $m -Seconds ([int][Math]::Ceiling($s))
        if ($t.TotalSeconds -gt 0) { $info.retry = $t }
    }
    return $info
}

# A 429 came back: remember the limit and rest the model for as long as Google says.
function Register-SanRateLimit([string]$model, [string]$msg) {
    $info = Read-GeminiLimitInfo $msg
    if ($info.daily -and $info.limit) {
        $u = Get-SanUsage
        $u.limits[$model] = $info.limit
        # Google says it's used up, whatever this drive counted (other PCs or apps share the key)
        if (-not $u.models.ContainsKey($model)) { $u.models[$model] = @{ requests = 0; tokens = 0 } }
        $u.models[$model].requests = [Math]::Max([int]$u.models[$model].requests, $info.limit)
    }
    $until = if ($info.retry) { (Get-Date).Add($info.retry) }
             elseif ($info.daily) { Get-QuotaResetTime }
             else { (Get-Date).AddMinutes(1) }
    Set-SanModelRest $model $until
    return $info
}

# ---------- routing ----------
function Get-SanMode($cfg) {
    if (-not $script:ModelMode) { $script:ModelMode = if ($cfg.auto_model) { 'auto' } else { 'smart' } }
    return $script:ModelMode
}

function Test-SanFastModel($cfg) {
    return ([string]$cfg.fast_model -and [string]$cfg.fast_model -ne [string]$cfg.model)
}

$script:SmartWords = '(?i)\b(explain|why|how (do|does|can|to|would)|write|code|script|fix|debug|error|bug|screen|screenshot|run|open|launch|start|file|folder|drive|compare|plan|analy[sz]e|summari[sz]e|translate|calculate|solve|math|command|install|search|list|read|look|check|remember|note|essay|story|step)\b'

# 'fast' or 'main' for the newest user message. Local check, no API call.
function Get-SanRoute($cfg, $history) {
    if (-not (Test-SanFastModel $cfg)) { return 'main' }
    switch (Get-SanMode $cfg) { 'fast' { return 'fast' } 'smart' { return 'main' } }
    $msg = ''
    $prevTools = $false
    for ($i = $history.Count - 1; $i -ge 0; $i--) {
        $parts = @($history[$i].parts)
        if (-not $msg -and $history[$i].role -eq 'user') {
            if (@($parts | Where-Object { $_.inlineData }).Count -gt 0) { return 'main' }   # images and voice need the full model
            $msg = (@($parts | Where-Object { $_.text } | ForEach-Object { [string]$_.text }) -join ' ')
            continue
        }
        if ($msg -and $history[$i].role -eq 'model') {
            $prevTools = @($parts | Where-Object { $_.functionCall }).Count -gt 0
            break
        }
    }
    if ($prevTools) { return 'main' }                       # follow-ups to tool work stay smart
    if ($msg.Length -gt 200) { return 'main' }
    if ($msg -match '```|[{};]|=>|\r|\n|\w\(\)') { return 'main' }
    if ($msg -match $SmartWords) { return 'main' }
    return 'fast'
}

# Models to try in order: the route's choice first, then the rest; resting ones go last.
function Get-SanModelOrder($cfg, [string]$route = 'main') {
    $all = New-Object System.Collections.ArrayList
    # @(if ...) keeps these arrays (a bare `if` would hand back a plain string, and string + array concatenates)
    $first = @(if ($route -eq 'fast' -and (Test-SanFastModel $cfg)) { [string]$cfg.fast_model })
    $tail  = @(if ($route -ne 'fast' -and (Test-SanFastModel $cfg)) { [string]$cfg.fast_model })
    foreach ($m in $first + @($cfg.model) + @($cfg.fallback_models) + $tail) {
        $m = [string]$m
        if ($m -and -not ($all -contains $m)) { [void]$all.Add($m) }
    }
    $ready   = @($all | Where-Object { -not (Get-SanRestUntil $_) })
    $resting = @($all | Where-Object { $ready -notcontains $_ })
    return @($ready + $resting)
}

function Show-SanUsage($cfg) {
    $u = Get-SanUsage
    $reset = Get-QuotaResetTime
    Write-Dim ('Today''s Gemini use (resets at {0}, in {1}):' -f $reset.ToString('h:mm tt'), (Format-Wait ($reset - (Get-Date))))
    $names = New-Object System.Collections.ArrayList
    foreach ($m in @($cfg.model, $cfg.fast_model) + @($cfg.fallback_models) + @($u.models.Keys)) {
        if ($m -and -not ($names -contains [string]$m)) { [void]$names.Add([string]$m) }
    }
    $w = [Math]::Max(12, ($names | Measure-Object -Property Length -Maximum).Maximum)
    foreach ($m in $names) {
        $req = Get-SanRequestsToday $m
        $tok = if ($u.models.ContainsKey($m)) { [int]$u.models[$m].tokens } else { 0 }
        $lim = Get-SanLimit $m
        $limText = if ($null -ne $lim) { '{0} left of {1}' -f (Get-SanLeft $m), $lim } else { 'limit not known yet' }
        $role = if ($m -eq $cfg.model) { 'main' } elseif ($m -eq $cfg.fast_model) { 'fast' } else { 'backup' }
        Write-Dim ('  {0} {1,-6} {2,3} req  {3,7:N0} tokens  {4}' -f $m.PadRight($w), $role, $req, $tok, $limText)
        $until = Get-SanRestUntil $m
        if ($until) {
            $when = if ($until.Date -gt (Get-Date).Date) { $until.ToString('ddd h:mm tt') } else { $until.ToString('h:mm tt') }
            Write-Host ('      resting until {0} (in {1})' -f $when, (Format-Wait ($until - (Get-Date)))) -ForegroundColor DarkYellow
        }
    }
    Write-Dim ('mode: {0}   (/auto, /fast, /smart)' -f (Get-SanMode $cfg))
}

function Set-SanMode($cfg, [string]$mode) {
    if ($mode -ne 'smart' -and -not (Test-SanFastModel $cfg)) {
        Write-Dim 'No fast model set. Add "fast_model" to config.json first.'
        return
    }
    $script:ModelMode = $mode
    switch ($mode) {
        'auto'  { Write-Dim ('auto: quick chat goes to {0}, real work to {1}' -f $cfg.fast_model, $cfg.model) }
        'fast'  { Write-Dim ('fast: every message goes to {0} until /auto' -f $cfg.fast_model) }
        'smart' { Write-Dim ('smart: every message goes to {0} until /auto' -f $cfg.model) }
    }
}
