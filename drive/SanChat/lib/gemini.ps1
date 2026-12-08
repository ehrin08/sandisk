# San Chat - Gemini client: streaming replies + function-call (tool) loop. ASCII only.

Add-Type -AssemblyName System.Net.Http
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$script:Client = New-Object System.Net.Http.HttpClient
$script:Client.Timeout = [TimeSpan]::FromSeconds(120)
$script:SpinFrame = 0

function Show-Spinner([string]$label) {
    $frames = '|', '/', '-', '\'
    Write-Host -NoNewline ("`r" + $label + $frames[$script:SpinFrame % 4]) -ForegroundColor DarkGray
    $script:SpinFrame++
}
function Clear-Spinner([string]$label) { Write-Host -NoNewline ("`r" + (' ' * ($label.Length + 2)) + "`r") }

# Model order, resting and usage counting live in usage.ps1 (Get-SanModelOrder, Register-SanRateLimit).
$script:ActiveModel = $null

function Get-GeminiMessage($resp, [string]$raw) {
    $json = $null
    try { $json = $raw | ConvertFrom-Json } catch {}
    if ($json -and $json.error) { return [string]$json.error.message } else { return [string]$resp.ReasonPhrase }
}

function Get-GeminiErrorText($resp, [string]$raw, $cfg, [string]$model) {
    $code = [int]$resp.StatusCode
    $msg = Get-GeminiMessage $resp $raw
    if ($code -eq 429) {
        $info = Read-GeminiLimitInfo $msg
        $until = Get-SanRestUntil $model
        $wait = if ($until) { Format-Wait ($until - (Get-Date)) } else { 'a minute' }
        if ($info.daily) {
            $lim = if ($info.limit) { " ($($info.limit) requests a day)" } else { '' }
            return "Daily free limit reached for $model$lim. It resets in $wait. Add fallback_models in config.json, or try /fast."
        }
        return "Too many requests to $model right now (free tier). Try again in $wait."
    }
    $hint = switch ($code) {
        400 { if ($msg -match 'API key') { 'Your API key looks wrong. Type /key to change it.' } else { '' } }
        403 { 'That API key is not allowed to use Gemini. Type /key to change it.' }
        404 { "Model '$model' wasn't found. Pick another with /model." }
        503 { 'Google says the model is busy. Try again in a bit, or add more fallback_models in config.json.' }
        default { '' }
    }
    return ("Gemini error {0}: {1} {2}" -f $code, $msg, $hint).Trim()
}

# One streamed request. Prints text live. Returns @{ ok; parts; text } or @{ ok=$false; error }.
function Invoke-GeminiStream($cfg, $history, [string]$systemText, $toolDecls, [switch]$Quiet, [string]$Route = 'main') {
    $body = @{
        systemInstruction = @{ parts = @(@{ text = $systemText }) }
        contents          = @($history)
    }
    if ($toolDecls) { $body.tools = @(@{ functionDeclarations = @($toolDecls) }) }
    $json = $body | ConvertTo-Json -Depth 30

    $bytes = $Utf8NoBom.GetBytes($json)
    $label = '  {0} is thinking ' -f $cfg.bot_name
    $resp = $null

    # Try the route's model, then the others; resting ones (limited or busy) are tried last.
    $models = @(Get-SanModelOrder $cfg $Route)
    $preferred = if ($Route -eq 'fast' -and (Test-SanFastModel $cfg)) { [string]$cfg.fast_model } else { [string]$cfg.model }
    for ($i = 0; $i -lt $models.Count; $i++) {
        $model = $models[$i]
        $uri = 'https://generativelanguage.googleapis.com/v1beta/models/{0}:streamGenerateContent?alt=sse' -f $model
        $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Post), $uri
        $req.Headers.Add('x-goog-api-key', [string]$cfg.api_key)
        $req.Content = New-Object System.Net.Http.ByteArrayContent (,$bytes)
        $req.Content.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue 'application/json'

        $send = $script:Client.SendAsync($req, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead)
        while (-not $send.IsCompleted) { Show-Spinner $label; Start-Sleep -Milliseconds 100 }
        if ($send.IsFaulted -or $send.IsCanceled) {
            Clear-Spinner $label
            return @{ ok = $false; offline = $true; error = "Couldn't reach Gemini. Check your internet connection." }
        }
        $resp = $send.Result
        if ($resp.IsSuccessStatusCode) {
            # only mention it when a backup answers instead of the model this message was meant for
            if ($model -ne $preferred -and $model -ne $script:ActiveModel -and -not $Quiet) {
                Clear-Spinner $label
                $why = if (Get-SanRestUntil $preferred) { 'is resting' } else { 'is unavailable' }
                Write-Dim ('[{0} {1}, {2} is answering]' -f $preferred, $why, $model)
            }
            $script:ActiveModel = $model
            break
        }

        $code = [int]$resp.StatusCode
        $raw = $Utf8NoBom.GetString($resp.Content.ReadAsByteArrayAsync().Result)
        # out of quota / busy / gone: rest this model (saved to disk) and try the next one
        if ($code -eq 429) {
            [void](Register-SanRateLimit $model (Get-GeminiMessage $resp $raw))
        } elseif ($code -eq 404) { Set-SanModelRest $model (Get-Date).AddDays(1) }
        elseif ($code -in 500, 503, 504) { Set-SanModelRest $model (Get-Date).AddMinutes(2) }
        $canFallBack = ($code -in 404, 429, 500, 503, 504) -and ($i -lt $models.Count - 1)
        if (-not $canFallBack) {
            Clear-Spinner $label
            return @{ ok = $false; error = (Get-GeminiErrorText $resp $raw $cfg $model) }
        }
    }

    $reader = New-Object System.IO.StreamReader ($resp.Content.ReadAsStreamAsync().Result), $Utf8NoBom
    $parts = New-Object System.Collections.ArrayList
    $text = ''
    $started = $false
    $blocked = $null
    $finish = $null
    $tokens = 0
    try {
        while ($true) {
            $lt = $reader.ReadLineAsync()
            while (-not $lt.IsCompleted) {
                if (-not $started) { Show-Spinner $label }
                Start-Sleep -Milliseconds 60
            }
            if ($lt.IsFaulted) { break }
            $line = $lt.Result
            if ($null -eq $line) { break }
            if (-not $line.StartsWith('data:')) { continue }
            $chunk = $null
            try { $chunk = $line.Substring(5).Trim() | ConvertFrom-Json } catch { continue }
            if ($chunk.promptFeedback -and $chunk.promptFeedback.blockReason) { $blocked = $chunk.promptFeedback.blockReason }
            if ($chunk.usageMetadata -and $chunk.usageMetadata.totalTokenCount) { $tokens = [int]$chunk.usageMetadata.totalTokenCount }
            if (-not $chunk.candidates) { continue }
            $cand = $chunk.candidates[0]
            if ($cand.finishReason) { $finish = $cand.finishReason }
            foreach ($p in @($cand.content.parts)) {
                if ($null -eq $p) { continue }
                [void]$parts.Add($p)
                if ($p.text -and -not $p.thought -and $Quiet) { $text += $p.text; continue }
                if ($p.text -and -not $p.thought) {
                    if (-not $started) {
                        Clear-Spinner $label
                        if (-not $script:HeaderShown) {
                            $isFast = ($model -eq $cfg.fast_model -and $model -ne $cfg.model)
                            if ($cfg.show_model) {
                                # name the model that actually answered (after any fallback)
                                $tag = if ($isFast) { ', fast' } elseif ($model -ne $cfg.model) { ', backup' } else { '' }
                                Write-Host -NoNewline ('{0}:' -f $cfg.bot_name) -ForegroundColor $BotColor
                                Write-Host (' [{0}{1}]' -f $model, $tag) -ForegroundColor DarkGray
                            } else {
                                $tag = if ($isFast) { ' (fast)' } else { '' }
                                Write-Host ('{0}{1}:' -f $cfg.bot_name, $tag) -ForegroundColor $BotColor
                            }
                            $script:HeaderShown = $true
                        }
                        Start-Stream $BotColor ([int]$cfg.typing_ms)
                        $started = $true
                    }
                    Write-StreamText $p.text
                    $text += $p.text
                }
            }
        }
    } finally {
        $reader.Dispose()
        if ($started) { Stop-Stream } else { Clear-Spinner $label }
        Add-SanUsage $model $tokens
    }

    if ($parts.Count -eq 0) {
        $why = if ($blocked) { $blocked } elseif ($finish) { $finish } else { 'empty reply' }
        return @{ ok = $false; error = "Gemini didn't answer ($why)." }
    }
    return @{ ok = $true; parts = $parts; text = $text }
}

# "Give me the command for X": one command + one line of explanation, copied to the clipboard.
function Invoke-SanCommandHelper($cfg, [string]$task) {
    $system = 'You are a Windows command-line expert. The user describes a task. Reply with EXACTLY two lines and nothing else. ' +
              'Line 1: a single command that does it (PowerShell 5.1 by default; use cmd syntax only if the user asks for cmd). No backticks, no code fences, no prompt symbol. ' +
              'Line 2: one short plain sentence saying what it does, mentioning anything risky.'
    $hist = @(@{ role = 'user'; parts = @(@{ text = $task }) })
    $r = Invoke-GeminiStream $cfg $hist $system $null -Quiet
    if (-not $r.ok) { Write-Wrapped $r.error ([ConsoleColor]::Red); return }
    $lines = @(($r.text -replace '```[a-zA-Z]*', '') -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($lines.Count -eq 0) { Write-Wrapped 'No command came back, try rewording.' ([ConsoleColor]::Red); return }
    $command = $lines[0] -replace '^(PS>|PS [A-Z]:\\[^>]*>|>|\$)\s*', ''
    $command = $command.Trim('`')
    Write-Host ''
    Write-Host ('  ' + $command) -ForegroundColor Yellow
    if ($lines.Count -gt 1) { Write-Wrapped (($lines | Select-Object -Skip 1) -join ' ') ([ConsoleColor]::DarkGray) }
    if ($command -match $RiskyCommand) { Write-Host '  !! careful: this can delete or change things' -ForegroundColor Red }
    try { Set-SanClipboard $command; Write-Dim 'copied to clipboard' } catch {}
}

# Images and voice clips are big: keep only the newest one in the conversation, swap older ones for a note.
function Remove-SanOldMedia($history) {
    foreach ($m in $history) {
        $parts = @($m.parts)
        $hasImage = @($parts | Where-Object { $_ -is [hashtable] -and $_.ContainsKey('inlineData') }).Count -gt 0
        if (-not $hasImage) { continue }
        $m.parts = @($parts | ForEach-Object {
            if ($_ -is [hashtable] -and $_.ContainsKey('inlineData')) { @{ text = '[earlier image or voice message removed]' } } else { $_ }
        })
    }
}

# One user message -> as many model/tool rounds as needed. Appends everything to $history.
function Invoke-SanTurn($cfg, $history) {
    $script:HeaderShown = $false
    $system = Get-SystemText $cfg
    $decls = Get-ToolDeclarations $cfg
    $allText = ''
    $route = Get-SanRoute $cfg $history     # fast or main, decided once for the whole turn
    for ($round = 0; $round -lt 6; $round++) {
        $r = Invoke-GeminiStream $cfg $history $system $decls -Route $route
        if (-not $r.ok) { return $r }
        [void]$history.Add(@{ role = 'model'; parts = @($r.parts) })
        $allText += $r.text
        $calls = @($r.parts | Where-Object { $_.functionCall })
        if ($calls.Count -eq 0) {
            if (-not $allText) { return @{ ok = $false; error = 'Gemini sent an empty reply.' } }
            return @{ ok = $true; text = $allText }
        }
        $responses = New-Object System.Collections.ArrayList
        $images = New-Object System.Collections.ArrayList
        foreach ($p in $calls) {
            $name = [string]$p.functionCall.name
            $result = Invoke-SanTool $cfg $name $p.functionCall.args
            if ($result -is [hashtable] -and $result.ContainsKey('_image')) {
                [void]$images.Add(@{ inlineData = @{ mimeType = $result._image.mime; data = $result._image.data } })
                $result.Remove('_image')
            }
            [void]$responses.Add(@{ functionResponse = @{ name = $name; response = $result } })
        }
        if ($images.Count -gt 0) { Remove-SanOldMedia $history }
        [void]$history.Add(@{ role = 'user'; parts = @($responses) + @($images) })
    }
    return @{ ok = $false; error = 'San got stuck in a loop of tool calls. Try asking differently.' }
}
