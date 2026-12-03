# EJ one-shot mode, used by the `ej` command (install it with "Install ej command.bat").
#   ej                     open the full chat in this window
#   ej <question>          quick answer (EJ can still use tools, with your y/N)
#   ej cmd <task>          just give me the command for <task>, copied to the clipboard
#   ej model [name]        switch EJ's Gemini model (arrow-key picker without a name)
# ASCII only.

$words = @($args | ForEach-Object { [string]$_ })
if ($words.Count -eq 0) { & (Join-Path $PSScriptRoot 'chat.ps1'); exit }

. (Join-Path $PSScriptRoot 'lib\core.ps1')

if (-not $cfg.api_key) {
    Write-Host '  EJ has no Gemini API key yet. Double-click START.bat on the drive once to set it up.' -ForegroundColor Yellow
    exit 1
}

if ($words[0] -ieq 'model' -or $words[0] -ieq '/model') {
    Invoke-EJModelSwitch $cfg ([string]($words | Select-Object -Skip 1 -First 1))
    Write-Host ''
    exit
}

if ($words[0] -ieq 'cmd' -or $words[0] -ieq '/cmd') {
    $task = ($words | Select-Object -Skip 1) -join ' '
    if (-not $task) { Write-Dim 'usage: ej cmd <what you want to do>'; exit 1 }
    Invoke-EJCommandHelper $cfg $task
    Write-Host ''
    exit
}

$prompt = $words -join ' '
$history = New-Object System.Collections.ArrayList
[void]$history.Add(@{ role = 'user'; parts = @(@{ text = $prompt }) })
$r = Invoke-EJTurn $cfg $history
if (-not $r.ok) { Write-Wrapped $r.error ([ConsoleColor]::Red); exit 1 }
Write-Host ''
