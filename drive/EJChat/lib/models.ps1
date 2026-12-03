# EJ Chat - swap the Gemini model (/model in chat, `ej model` in a terminal). ASCII only.

$script:ModelListCache = $null

function Wait-Task($task, [string]$label) {
    while (-not $task.IsCompleted) { Show-Spinner $label; Start-Sleep -Milliseconds 100 }
    Clear-Spinner $label
}

# Chat models this API key can use, newest version first.
function Get-GeminiModels($cfg) {
    if ($script:ModelListCache) { return ,$script:ModelListCache }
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
        if ($id -match '^gemini-(\d+(\.\d+)?)') { $ver = [double]$Matches[1] }
        [pscustomobject]@{ id = $id; name = [string]$m.displayName; ver = $ver }
    }
    $script:ModelListCache = @($list | Sort-Object @{ Expression = 'ver'; Descending = $true }, id)
    return ,$script:ModelListCache
}

# Tiny request to see if a model answers. Returns the HTTP status (0 = no connection).
function Test-GeminiModel($cfg, [string]$model) {
    $uri = 'https://generativelanguage.googleapis.com/v1beta/models/{0}:generateContent' -f $model
    $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Post), $uri
    $req.Headers.Add('x-goog-api-key', [string]$cfg.api_key)
    $req.Content = New-Object System.Net.Http.StringContent '{"contents":[{"role":"user","parts":[{"text":"hi"}]}]}', ([Text.Encoding]::UTF8), 'application/json'
    $task = $script:Client.SendAsync($req)
    Wait-Task $task ('  testing {0} ' -f $model)
    if ($task.IsFaulted -or $task.IsCanceled) { return 0 }
    return [int]$task.Result.StatusCode
}

function Invoke-EJModelSwitch($cfg, [string]$name) {
    $models = Get-GeminiModels $cfg
    $backups = @($cfg.fallback_models | Where-Object { $_ })

    if ($name) {
        $target = $name.Trim()
        if ($models -and -not ($models | Where-Object { $_.id -eq $target })) {
            Write-Wrapped "Your key doesn't have a model called '$target'. Type /model to pick from the list." ([ConsoleColor]::Yellow)
            return
        }
    } else {
        if (-not $models) {
            Write-Wrapped "Couldn't load the model list. Check your internet, or use /model <name>." ([ConsoleColor]::Red)
            return
        }
        $now = Get-Date
        $items = foreach ($m in $models) {
            $tags = @()
            if ($m.id -eq $cfg.model) { $tags += 'current' }
            elseif ($backups -contains $m.id) { $tags += 'backup' }
            if ($m.id -eq $script:ActiveModel -and $m.id -ne $cfg.model) { $tags += 'answering now' }
            if ($script:ModelRestUntil.ContainsKey($m.id) -and $script:ModelRestUntil[$m.id] -gt $now) { $tags += 'busy or limited' }
            $note = $m.name
            if ($tags.Count) { $note += '   [' + ($tags -join ', ') + ']' }
            @{ label = $m.id; note = $note }
        }
        $cur = [Math]::Max(0, [array]::IndexOf([string[]]@($models | ForEach-Object { $_.id }), [string]$cfg.model))
        $i = Select-EJOption 'Pick a brain' $items $cur
        if ($i -lt 0) { Write-Dim ('kept ' + $cfg.model); return }
        $target = $models[$i].id
    }

    if ($target -eq $cfg.model) { Write-Dim "Already using $target."; return }

    $code = Test-GeminiModel $cfg $target
    if ($code -in 400, 403, 404) {
        Write-Wrapped "$target isn't available to your key (error $code). Kept $($cfg.model)." ([ConsoleColor]::Red)
        return
    }
    $cfg.model = $target
    Save-EJConfig $cfg
    $script:ActiveModel = $null
    [void]$script:ModelRestUntil.Remove($target)

    $others = @($backups | Where-Object { $_ -ne $target }) -join ', '
    if ($code -eq 200) {
        Write-Host "  brain switched to $target" -ForegroundColor Green
    } elseif ($code -eq 429) {
        Write-Host "  brain set to $target" -ForegroundColor Yellow
        Write-Wrapped "but it hit a limit on your free plan, so EJ will answer with your backups ($others) until it frees up." ([ConsoleColor]::DarkGray)
        $script:ModelRestUntil[$target] = (Get-Date).AddMinutes(10)
    } elseif ($code -in 500, 503, 504) {
        Write-Host "  brain set to $target" -ForegroundColor Yellow
        Write-Wrapped "but Google says it's busy right now, so EJ will use your backups ($others) until it's free." ([ConsoleColor]::DarkGray)
        $script:ModelRestUntil[$target] = (Get-Date).AddMinutes(2)
    } else {
        Write-Host "  brain set to $target (couldn't test it, check your internet)" -ForegroundColor Yellow
    }
}
