# Copies drive\ onto the EJ flash drive. Never overwrites the drive's config.json (your API key).
param([string]$Drive)

$ErrorActionPreference = 'Stop'
$Src = Join-Path $PSScriptRoot 'drive'

if (-not $Drive) {
    $Drive = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' |
        Where-Object VolumeName -eq 'EJ' | Select-Object -First 1 -ExpandProperty DeviceID
    if (-not $Drive) { throw "No removable drive labeled 'EJ' found. Pass -Drive E: to pick one." }
}
$Drive = $Drive.TrimEnd('\').TrimEnd(':') + ':'
$Root = "$Drive\"

# autorun.inf may already exist with hidden/system attributes; clear them so Copy-Item can overwrite
$ai = Join-Path $Root 'autorun.inf'
if (Test-Path $ai) { attrib -h -s -r $ai }

Copy-Item (Join-Path $Src '*') $Root -Recurse -Force

$cfg = Join-Path $Root 'EJChat\config.json'
if (-not (Test-Path $cfg)) { Copy-Item (Join-Path $Root 'EJChat\config.example.json') $cfg }

attrib +h $ai
Write-Host "Deployed EJ Chat to $Root" -ForegroundColor Green
