# Copies drive\ onto the SanDisk flash drive. Never overwrites the drive's config.json (your API key).
# Also moves an old EJChat install (from before the rename to San) into SanChat, keeping your data.
param([string]$Drive)

$ErrorActionPreference = 'Stop'
$Src = Join-Path $PSScriptRoot 'drive'

if (-not $Drive) {
    $Drive = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' |
        Where-Object VolumeName -eq 'SANDISK' | Select-Object -First 1 -ExpandProperty DeviceID
    if (-not $Drive) { throw "No removable drive labeled 'SANDISK' found. Pass -Drive E: to pick one." }
}
$Drive = $Drive.TrimEnd('\').TrimEnd(':') + ':'
$Root = "$Drive\"
$App  = Join-Path $Root 'SanChat'
$Old  = Join-Path $Root 'EJChat'

# autorun.inf may already exist with hidden/system attributes; clear them so Copy-Item can overwrite
$ai = Join-Path $Root 'autorun.inf'
if (Test-Path $ai) { attrib -h -s -r $ai }

# copy the app, but never personal data that may exist in the local copy (tests, old runs)
$skip = '^SanChat\\(config\.json$|notes\.txt$|README-IF-FOUND\.txt$|memory\\|history\\|\.speedtest)'
Get-ChildItem $Src -Recurse -File -Force | ForEach-Object {
    $rel = $_.FullName.Substring($Src.Length).TrimStart('\')
    if ($rel -match $skip) { return }
    $to = Join-Path $Root $rel
    $dir = Split-Path $to
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    Copy-Item -LiteralPath $_.FullName $to -Force
}

# ---- one-time move from the old EJChat folder ----
if (Test-Path $Old) {
    foreach ($item in 'config.json', 'memory', 'history', 'notes.txt') {
        $from = Join-Path $Old $item
        $to   = Join-Path $App $item
        if ((Test-Path $from) -and -not (Test-Path $to)) { Move-Item $from $to }
    }
    $oldCfg = Join-Path $App 'config.json'
    if (Test-Path $oldCfg) {
        $c = Get-Content $oldCfg -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($c.bot_name -eq 'EJ') { $c.bot_name = 'San' }
        if ($c.system_prompt) { $c.system_prompt = ([string]$c.system_prompt).Replace('You are EJ,', 'You are San,') }
        [IO.File]::WriteAllText($oldCfg, ($c | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
    }
    Remove-Item $Old -Recurse -Force
    Write-Host "Moved your settings and memory from EJChat to SanChat." -ForegroundColor Cyan
}

$cfg = Join-Path $App 'config.json'
if (-not (Test-Path $cfg)) { Copy-Item (Join-Path $App 'config.example.json') $cfg }

attrib +h $ai
Write-Host "Deployed San Chat to $Root" -ForegroundColor Green
