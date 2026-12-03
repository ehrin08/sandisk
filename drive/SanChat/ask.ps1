# San one-shot mode, used by the `san` command (install it with "Install san command.bat").
#   san                     open the full chat in this window
#   san <question>          quick answer (San can still use tools, with your y/N)
#   san cmd <task>          just give me the command for <task>, copied to the clipboard
#   san model [name]        switch San's Gemini model (arrow-key picker without a name)
#   san usage               requests used today and what's left
# ASCII only.

$words = @($args | ForEach-Object { [string]$_ })
if ($words.Count -eq 0) { & (Join-Path $PSScriptRoot 'chat.ps1'); exit }

. (Join-Path $PSScriptRoot 'lib\core.ps1')

if (-not $cfg.api_key) {
    Write-Host '  San has no Gemini API key yet. Double-click START.bat on the drive once to set it up.' -ForegroundColor Yellow
    exit 1
}

if ($words[0] -ieq 'model' -or $words[0] -ieq '/model') {
    Invoke-SanModelSwitch $cfg ([string]($words | Select-Object -Skip 1 -First 1))
    Write-Host ''
    exit
}

if ($words[0] -ieq 'usage' -or $words[0] -ieq '/usage') { Show-SanUsage $cfg; exit }

if ($words[0] -ieq 'cmd' -or $words[0] -ieq '/cmd') {
    $task = ($words | Select-Object -Skip 1) -join ' '
    if (-not $task) { Write-Dim 'usage: san cmd <what you want to do>'; exit 1 }
    Invoke-SanCommandHelper $cfg $task
    Write-Host ''
    exit
}

$prompt = $words -join ' '
$history = New-Object System.Collections.ArrayList
[void]$history.Add(@{ role = 'user'; parts = @(@{ text = $prompt }) })
$r = Invoke-SanTurn $cfg $history
if (-not $r.ok) { Write-Wrapped $r.error ([ConsoleColor]::Red); exit 1 }
Write-Host ''
