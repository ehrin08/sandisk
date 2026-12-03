# Removes the EJ Chat auto-pop watcher from this PC.
$Target = Join-Path $env:LOCALAPPDATA 'EJChat'
$Link   = Join-Path ([Environment]::GetFolderPath('Startup')) 'EJ Chat Watcher.lnk'

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*EJChat\watcher.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Start-Sleep -Milliseconds 500
Remove-Item $Link -Force -ErrorAction SilentlyContinue
# only the watcher's own files (the `ej` command lives in $Target\bin)
foreach ($f in 'watcher.ps1', 'watcher.vbs', 'watcher.json') {
    Remove-Item (Join-Path $Target $f) -Force -ErrorAction SilentlyContinue
}
if ((Test-Path $Target) -and -not (Get-ChildItem $Target -Force)) { Remove-Item $Target -Force }
Write-Host '  EJ Chat watcher removed. Plugging in the drive will no longer open the chat.' -ForegroundColor Green
