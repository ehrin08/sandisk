# Removes the `san` command from this PC. ASCII only.
$Bin = Join-Path $env:LOCALAPPDATA 'SanChat\bin'
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($userPath -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ine $Bin })
[Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
Remove-Item $Bin -Recurse -Force -ErrorAction SilentlyContinue
Write-Host '  The san command was removed. (Already-open windows may still know it until closed.)' -ForegroundColor Green
