# San Chat - swap the Gemini model (/model in chat, `san model` in a terminal). ASCII only.
# The model list is cached on the drive for a day, and switching sends nothing to Google,
# so it's instant and doesn't use up any of the free daily requests.

$script:ModelCachePath = Join-Path $MemDir 'models-cache.json'
$script:ModelListCache = $null

function Wait-Task($task, [string]$label) {
    while (-not $task.IsCompleted) { Show-Spinner $label; Start-Sleep -Milliseconds 100 }
    Clear-Spinner $label
}

# Chat models this API key can use, newest version first. -Refresh skips the cache.
function Get-GeminiModels($cfg, [switch]$Refresh) {
    if ($script:ModelListCache -and -not $Refresh) { return ,$script:ModelListCache }
    if (-not $Refresh) {
        $c = Read-JsonObject $ModelCachePath
        if ($c.saved -and $c.models) {
            $age = (Get-Date) - [datetime]::Parse([string]$c.saved, $null, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
            if ($age.TotalHours -lt 24) {
                $script:ModelListCache = @($c.models | ForEach-Object { [pscustomobject]$_ })
                return ,$script:ModelListCache
            }
        }
    }
    # listing models is free: it doesn't count toward the daily request limit
    $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Get), 'https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000'
    $req.Headers.Add('x-goog-api-key', [string]$cfg.api_key)
    $task = $script:Client.SendAsync($req)
    Wait-Task $task '  loading models '
    if ($task.IsFaulted -or $task.IsCanceled -or -not $task.Result.IsSuccessStatusCode) { return $null }
    $json = $Utf8NoBom.GetString($task.Result.Content.ReadAsByteArrayAsync().Result) | ConvertFrom-Json
    $list = foreach ($m in @($json.models)) {
        $id = ([string]$m.name) -replace '^models/', ''
        if (@($m.supportedGenerationMethods) -notcontains 'generateContent') { continue }
        if ($id -notmatch '^gemini' -or $id -match 'tts|image|embedding|audio|live|robotics|computer|transcribe|banana|customtools') { continue }
        $ver = 0.0
        if ($id -match '^gemini-(\d+(\.\d+)?)') { $ver = [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture) }
        [pscustomobject]@{ id = $id; name = [string]$m.displayName; ver = $ver }
    }
    $script:ModelListCache = @($list | Sort-Object @{ Expression = 'ver'; Descending = $true }, id)
    Write-JsonObject $ModelCachePath @{ saved = (Get-Date).ToString('o'); models = @($script:ModelListCache | ForEach-Object { @{ id = $_.id; name = $_.name; ver = $_.ver } }) }
    return ,$script:ModelListCache
}

function Invoke-SanModelSwitch($cfg, [string]$name) {
    $name = ([string]$name).Trim()
    if ($name -eq 'refresh') {
        $models = Get-GeminiModels $cfg -Refresh
        if ($models) { Write-Dim ('model list refreshed: {0} models' -f $models.Count) }
        else { Write-Wrapped "Couldn't load the model list. Check your internet." ([ConsoleColor]::Red) }
        return
    }
    $models = Get-GeminiModels $cfg
    $backups = @($cfg.fallback_models | Where-Object { $_ })

    if ($name) {
        $target = $name
        if ($models -and -not ($models | Where-Object { $_.id -eq $target })) {
            Write-Wrapped "Your key doesn't have a model called '$target'. Type /model to pick from the list, or /model refresh." ([ConsoleColor]::Yellow)
            return
        }
    } else {
        if (-not $models) {
            Write-Wrapped "Couldn't load the model list. Check your internet, or use /model <name>." ([ConsoleColor]::Red)
            return
        }
        $items = foreach ($m in $models) {
            $tags = @()
            if ($m.id -eq $cfg.model) { $tags += 'current' }
            elseif ($m.id -eq $cfg.fast_model) { $tags += 'fast' }
            elseif ($backups -contains $m.id) { $tags += 'backup' }
            $until = Get-SanRestUntil $m.id
            if ($until) { $tags += ('limited until ' + $until.ToString('h:mm tt')) }
            else {
                $left = Get-SanLeft $m.id
                if ($null -ne $left) { $tags += "$left left today" }
            }
            $note = $m.name
            if ($tags.Count) { $note += '   [' + ($tags -join ', ') + ']' }
            @{ label = $m.id; note = $note }
        }
        $cur = [Math]::Max(0, [array]::IndexOf([string[]]@($models | ForEach-Object { $_.id }), [string]$cfg.model))
        $i = Select-SanOption 'Pick a brain' $items $cur
        if ($i -lt 0) { Write-Dim ('kept ' + $cfg.model); return }
        $target = $models[$i].id
    }

    if ($target -eq $cfg.model) { Write-Dim "Already using $target."; return }
    $cfg.model = $target
    Save-SanConfig $cfg
    $script:ActiveModel = $null
    Write-Host "  brain switched to $target" -ForegroundColor Green
    $until = Get-SanRestUntil $target
    if ($until) {
        $others = @($backups | Where-Object { $_ -ne $target }) -join ', '
        Write-Wrapped ("It's at its free limit until {0}, so your backups ({1}) answer until then." -f $until.ToString('h:mm tt'), $others) ([ConsoleColor]::DarkGray)
    }
}
