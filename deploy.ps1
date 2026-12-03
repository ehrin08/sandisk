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

# Copy the app (lib\sync.ps1 is the one place that decides what's app and what's your data:
# config.json, memory, history, notes and README-IF-FOUND are never copied or overwritten).
. (Join-Path $Src 'SanChat\lib\sync.ps1')
$diff = Compare-SanApp $Src $Root
Copy-SanApp $Src $Root $diff -Prune
if ($diff.removed.Count) { Write-Host ("Removed old app files: " + ($diff.removed -join ', ')) -ForegroundColor DarkGray }

# ---- one-time move from the old EJChat folder ----
# Never deletes anything it couldn't move: leftovers are renamed, not removed.
if (Test-Path $Old) {
    $movedCfg = $false
    foreach ($item in 'config.json', 'notes.txt') {
        $from = Join-Path $Old $item; $to = Join-Path $App $item
        if ((Test-Path $from) -and -not (Test-Path $to)) { Move-Item $from $to; if ($item -eq 'config.json') { $movedCfg = $true } }
    }
    foreach ($dir in 'memory', 'history') {          # merge file by file; a file that exists on both sides stays put
        $from = Join-Path $Old $dir
        if (-not (Test-Path $from)) { continue }
        foreach ($f in Get-ChildItem $from -File -Force) {
            $to = Join-Path (Join-Path $App $dir) $f.Name
            if (-not (Test-Path $to)) { New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null; Move-Item $f.FullName $to }
        }
    }
    if ($movedCfg) {
        $oldCfg = Join-Path $App 'config.json'
        $c = Get-Content $oldCfg -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($c.bot_name -eq 'EJ') { $c.bot_name = 'San' }
        if ($c.system_prompt) { $c.system_prompt = ([string]$c.system_prompt).Replace('You are EJ,', 'You are San,') }
        [IO.File]::WriteAllText($oldCfg, ($c | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
    }
    # whatever is left: old app code can go, your data can't
    $data = @(Get-ChildItem $Old -Recurse -File -Force | Where-Object { $_.FullName -match '\\(memory|history)\\|\\config\.json$|\\notes\.txt$' })
    if ($data.Count -eq 0) {
        Remove-Item $Old -Recurse -Force
        Write-Host "Moved your settings and memory from EJChat to SanChat." -ForegroundColor Cyan
    } else {
        $keep = Join-Path $Root ('EJChat-leftover-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Rename-Item $Old (Split-Path $keep -Leaf)
        Write-Host ("Some old EJ data clashed with San's and was kept in {0} ({1} files). Nothing was deleted." -f $keep, $data.Count) -ForegroundColor Yellow
    }
}

$cfg = Join-Path $App 'config.json'
if (-not (Test-Path $cfg)) { Copy-Item (Join-Path $App 'config.example.json') $cfg }

Write-Host "Deployed San Chat to $Root" -ForegroundColor Green
