# San Chat v3 - a terminal AI chat that lives on a flash drive.
# Brain: Google Gemini API. Runs on stock Windows PowerShell 5.1 (no installs).
# Keep every .ps1 here ASCII-only: PS 5.1 reads BOM-less scripts as ANSI.
#
# This file stays tiny on purpose: San itself is lib\main.ps1. When new code lands on the drive
# (deploy.ps1, /update) main.ps1 asks to be reloaded, and this loop runs it again from disk,
# in the same window, with the conversation carried over. No replug, no new terminal.
param([switch]$Resume)   # -Resume: restarted after the drive came back at a new letter (no intro, no visit counted)

$reloaded = $false
while ($true) {
    $global:SanNext = $null
    & (Join-Path $PSScriptRoot 'lib\main.ps1') -Resume:$Resume -Reloaded:$reloaded
    if ($global:SanNext -ne 'reload') { break }
    $Resume = $true; $reloaded = $true
}
$global:SanCarry = $null
