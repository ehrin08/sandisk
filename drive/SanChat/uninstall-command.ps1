# Removes the `san` command from this PC. ASCII only.
. (Join-Path $PSScriptRoot 'lib\panic.ps1')
Remove-SanCommand
Write-Host '  The san command was removed. (Already-open windows may still know it until closed.)' -ForegroundColor Green
