# Panic.bat: remove everything San put on this PC without opening the chat. ASCII only.
. (Join-Path $PSScriptRoot 'lib\panic.ps1')
Write-Host ''
Write-Host '  San panic button' -ForegroundColor Cyan
Write-Host ''
[void](Invoke-SanPanic)
Write-Host ''
