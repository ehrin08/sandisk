# San Chat - shared startup for main.ps1 (the chat) and ask.ps1. Dot-source this. ASCII only.

$ErrorActionPreference = 'Stop'
$Here        = Split-Path -Parent $PSScriptRoot
$ConfigPath  = if ($env:SANCHAT_CONFIG) { $env:SANCHAT_CONFIG } else { Join-Path $Here 'config.json' }
$ExamplePath = Join-Path $Here 'config.example.json'
$HistoryDir  = Join-Path $Here 'history'
$DriveRoot   = if ($env:SANCHAT_ROOT) { $env:SANCHAT_ROOT.TrimEnd('\') + '\' } else { (Split-Path -Qualifier $Here) + '\' }
$Utf8NoBom   = New-Object System.Text.UTF8Encoding $false
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

. (Join-Path $PSScriptRoot 'ui.ps1')
. (Join-Path $PSScriptRoot 'gemini.ps1')
. (Join-Path $PSScriptRoot 'memory.ps1')
. (Join-Path $PSScriptRoot 'usage.ps1')
. (Join-Path $PSScriptRoot 'tools.ps1')
. (Join-Path $PSScriptRoot 'input.ps1')
. (Join-Path $PSScriptRoot 'models.ps1')
. (Join-Path $PSScriptRoot 'drive.ps1')
. (Join-Path $PSScriptRoot 'greeting.ps1')
. (Join-Path $PSScriptRoot 'session.ps1')
. (Join-Path $PSScriptRoot 'secure.ps1')
. (Join-Path $PSScriptRoot 'update.ps1')      # also loads sync.ps1
. (Join-Path $PSScriptRoot 'capture.ps1')
. (Join-Path $PSScriptRoot 'voice.ps1')
. (Join-Path $PSScriptRoot 'pchelp.ps1')
. (Join-Path $PSScriptRoot 'unplug.ps1')
. (Join-Path $PSScriptRoot 'remind.ps1')
. (Join-Path $PSScriptRoot 'backup.ps1')
. (Join-Path $PSScriptRoot 'reload.ps1')
. (Join-Path $PSScriptRoot 'panic.ps1')
. (Join-Path $PSScriptRoot 'grab.ps1')
. (Join-Path $PSScriptRoot 'archive.ps1')
. (Join-Path $PSScriptRoot 'offline.ps1')
. (Join-Path $PSScriptRoot 'phonesync.ps1')
. (Join-Path $PSScriptRoot 'dataset.ps1')
. (Join-Path $PSScriptRoot 'practice.ps1')

function Get-SanConfig {
    $path = if (Test-Path $ConfigPath) { $ConfigPath } else { $ExamplePath }
    $cfg = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $defaults = [ordered]@{
        api_key = ''; model = 'gemini-2.5-flash'; bot_name = 'San'; user_name = 'You'
        system_prompt = 'You are a helpful assistant.'; user_color = 'Cyan'; bot_color = 'Green'
        save_history = $false; intro = $true; typing_ms = 6; memory = $true; recent_turns = 10; tools = $true
        cmd_timeout = 60; fallback_models = @('gemini-3-flash-preview', 'gemini-2.5-flash')
        fast_model = 'gemini-flash-lite-latest'; auto_model = $true; greeting = $true; weather_city = ''; owner = $null
        theme = 'default'; voice = $false; voice_name = ''; show_model = $true; update_repo = 'ehrin08/sandisk'; update_branch = 'master'
        auto_reload = $true; sounds = $false; backup_auto = ''; window = $true; dataset = $true; practice_nudge = $true
    }
    foreach ($k in $defaults.Keys) {
        if (-not ($cfg.PSObject.Properties.Name -contains $k)) {
            $cfg | Add-Member -NotePropertyName $k -NotePropertyValue $defaults[$k]
        }
    }
    return $cfg
}

function Save-SanConfig($cfg) {
    $out = $cfg | Select-Object *                      # a copy, so the key stays usable in memory
    if (Test-SanKeyLocked $cfg) { $out.api_key = '' }  # locked: the plain key never goes back to disk
    [IO.File]::WriteAllText($ConfigPath, ($out | ConvertTo-Json -Depth 5), $Utf8NoBom)
}

$cfg = Get-SanConfig
Use-SanTheme $cfg   # sets $UserColor, $BotColor and the logo colors
