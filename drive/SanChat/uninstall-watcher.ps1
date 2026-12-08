# Removes the San Chat auto-pop watcher from this PC. ASCII only.
. (Join-Path $PSScriptRoot 'lib\panic.ps1')
Remove-SanWatcher
Write-Host '  San Chat watcher removed. Plugging in the drive will no longer open the chat.' -ForegroundColor Green
