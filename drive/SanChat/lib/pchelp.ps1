# San Chat - PC helpers: cleanup, Wi-Fi, processes. ASCII only.
# Anything that deletes, reveals a password or closes an app asks y/N first.

function Format-SanSize([double]$bytes) {
    if ($bytes -ge 1GB) { return '{0:N1} GB' -f ($bytes / 1GB) }
    if ($bytes -ge 1MB) { return '{0:N0} MB' -f ($bytes / 1MB) }
    return '{0:N0} KB' -f ($bytes / 1KB)
}

# ---------- cleanup ----------
function Get-SanFolderFiles([string[]]$paths, [int]$olderThanDays = 0) {
    $cut = (Get-Date).AddDays(-$olderThanDays)
    foreach ($p in $paths) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $olderThanDays -le 0 -or $_.LastWriteTime -lt $cut }
    }
}

function Get-SanBrowserCacheDirs([string]$userData) {
    if (-not (Test-Path -LiteralPath $userData)) { return @() }
    $dirs = foreach ($prof in Get-ChildItem -LiteralPath $userData -Directory -ErrorAction SilentlyContinue) {
        foreach ($sub in 'Cache\Cache_Data', 'Code Cache', 'GPUCache') {
            $d = Join-Path $prof.FullName $sub
            if (Test-Path -LiteralPath $d) { $d }
        }
    }
    return @($dirs)
}

function Get-SanRecycleBin {
    try {
        $shell = New-Object -ComObject Shell.Application
        $items = @($shell.Namespace(10).Items())
        $bytes = 0.0
        foreach ($i in $items) { try { $bytes += [double]$i.ExtendedProperty('Size') } catch {} }
        return @{ count = $items.Count; bytes = $bytes }
    } catch { return @{ count = 0; bytes = 0 } }
}

# What can be freed. Each item: @{ id; name; bytes; files; deletable; note }
function Get-SanCleanupScan {
    $out = New-Object System.Collections.ArrayList
    $add = { param($id, $name, $files, $deletable, $note)
        $f = @($files)
        [void]$out.Add([pscustomobject]@{ id = $id; name = $name; files = $f; bytes = [double](($f | Measure-Object Length -Sum).Sum); deletable = $deletable; note = $note }) }

    & $add 'temp' 'Your temp files (older than a day)' (Get-SanFolderFiles @($env:TEMP) 1) $true ''
    $chromeOpen = [bool](Get-Process chrome -ErrorAction SilentlyContinue)
    $edgeOpen = [bool](Get-Process msedge -ErrorAction SilentlyContinue)
    & $add 'chrome' 'Chrome cache' (Get-SanFolderFiles (Get-SanBrowserCacheDirs "$env:LOCALAPPDATA\Google\Chrome\User Data")) $true $(if ($chromeOpen) { 'close Chrome first for a full clean' } else { '' })
    & $add 'edge' 'Edge cache' (Get-SanFolderFiles (Get-SanBrowserCacheDirs "$env:LOCALAPPDATA\Microsoft\Edge\User Data")) $true $(if ($edgeOpen) { 'close Edge first for a full clean' } else { '' })
    $thumbs = @(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" -Filter 'thumbcache_*.db' -File -Force -ErrorAction SilentlyContinue)
    & $add 'thumbs' 'Windows thumbnail cache' $thumbs $true 'rebuilt automatically; files in use are skipped'
    & $add 'wu' 'Windows Update downloads' (Get-SanFolderFiles @("$env:WINDIR\SoftwareDistribution\Download")) $false 'needs admin: Settings > System > Storage > Temporary files'
    $rb = Get-SanRecycleBin
    [void]$out.Add([pscustomobject]@{ id = 'recycle'; name = ('Recycle Bin ({0} items)' -f $rb.count); files = @(); bytes = $rb.bytes; deletable = ($rb.count -gt 0); note = 'emptying it is permanent' })
    return $out
}

# The biggest folders in your user profile (report only). Stops counting after $budgetSec.
function Get-SanBigFolders([int]$top = 8, [int]$budgetSec = 20) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $rows = foreach ($d in Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force -ErrorAction SilentlyContinue) {
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }   # skip junctions like "Application Data"
        if ($sw.Elapsed.TotalSeconds -gt $budgetSec) { break }
        Show-Spinner '  measuring folders '
        $sum = (Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        [pscustomobject]@{ name = $d.Name; bytes = [double]$sum }
    }
    Clear-Spinner '  measuring folders '
    return @($rows | Sort-Object bytes -Descending | Select-Object -First $top)
}

function Get-SanCleanupText {
    $scan = Get-SanCleanupScan
    $lines = foreach ($i in $scan) {
        $tag = if ($i.deletable) { '' } else { ' [report only]' }
        $note = if ($i.note) { " - $($i.note)" } else { '' }
        '{0}: {1}{2}{3}' -f $i.name, (Format-SanSize $i.bytes), $tag, $note
    }
    $total = ($scan | Where-Object deletable | Measure-Object bytes -Sum).Sum
    return (@($lines) + ('can free about {0} with /cleanup (asks before each item)' -f (Format-SanSize $total))) -join "`n"
}

# /cleanup: show, then ask per item. Your own documents are never part of the list.
function Invoke-SanCleanup {
    Write-Host -NoNewline '  scanning...' -ForegroundColor DarkGray
    $scan = Get-SanCleanupScan
    Write-Host -NoNewline "`r              `r"
    foreach ($i in $scan) {
        $tag = if ($i.deletable) { '' } else { '  (report only)' }
        Write-Dim ('{0,-34} {1,9}{2}' -f $i.name, (Format-SanSize $i.bytes), $tag)
        if ($i.note) { Write-Dim ('    ' + $i.note) }
    }
    if (Confirm-San 'Also measure the biggest folders in your user profile (can take ~20 s)?') {
        foreach ($r in Get-SanBigFolders) { Write-Dim ('  {0,-32} {1,9}' -f $r.name, (Format-SanSize $r.bytes)) }
        Write-Dim '  (report only: San never deletes your own folders)'
    }
    $freed = 0.0
    foreach ($i in $scan) {
        if (-not $i.deletable -or $i.bytes -lt 1MB) { continue }
        if (-not (Confirm-San ('Delete {0} ({1})?' -f $i.name, (Format-SanSize $i.bytes)))) { continue }
        if ($i.id -eq 'recycle') {
            try { Clear-RecycleBin -Force -ErrorAction Stop; $freed += $i.bytes } catch { Write-Dim ("couldn't empty it: " + $_.Exception.Message) }
            continue
        }
        $ok = 0.0; $skipped = 0
        foreach ($f in $i.files) {
            try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $ok += $f.Length } catch { $skipped++ }
        }
        $freed += $ok
        $msg = '  freed {0}' -f (Format-SanSize $ok)
        if ($skipped) { $msg += " ($skipped files in use were skipped)" }
        Write-Dim $msg
    }
    Write-Host ('  done: freed {0} in total' -f (Format-SanSize $freed)) -ForegroundColor Green
}

# ---------- Wi-Fi ----------
function Get-SanNetshField([string[]]$lines, [string]$name) {
    $l = $lines | Where-Object { $_ -match ('^\s*' + [regex]::Escape($name) + '\s*:\s*(.+)$') } | Select-Object -First 1
    if ($l -and $l -match ':\s*(.+)$') { return $Matches[1].Trim() }
    return $null
}

function Test-SanPing([string]$target, [int]$count = 4) {
    $p = New-Object System.Net.NetworkInformation.Ping
    $times = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $count; $i++) {
        try { $r = $p.Send($target, 1500); if ($r.Status -eq 'Success') { [void]$times.Add([int]$r.RoundtripTime) } } catch {}
    }
    $p.Dispose()
    $loss = [int](100 * ($count - $times.Count) / $count)
    $avg = if ($times.Count) { [int](($times | Measure-Object -Average).Average) } else { $null }
    return @{ target = $target; avg = $avg; loss = $loss }
}

# Downloads up to ~10 MB from Cloudflare's speed test for at most $maxSec. Returns Mbit/s or $null.
function Test-SanDownload([int]$maxSec = 10) {
    try {
        $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Get), 'https://speed.cloudflare.com/__down?bytes=10000000'
        $t = $script:Client.SendAsync($req, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead)
        if (-not $t.Wait($maxSec * 1000) -or -not $t.Result.IsSuccessStatusCode) { return $null }
        $stream = $t.Result.Content.ReadAsStreamAsync().Result
        $buf = New-Object byte[] 65536
        $total = 0L
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt $maxSec) {
            $n = $stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $total += $n
        }
        $stream.Dispose()
        if ($sw.Elapsed.TotalSeconds -le 0 -or $total -lt 100KB) { return $null }
        return [Math]::Round(($total * 8 / 1MB) / $sw.Elapsed.TotalSeconds, 1)
    } catch { return $null }
}

function Get-SanWifiText([switch]$SpeedTest) {
    $lines = @(& "$env:WINDIR\System32\netsh.exe" wlan show interfaces 2>$null)
    $out = New-Object System.Collections.ArrayList
    $ssid = Get-SanNetshField $lines 'SSID'
    if ($ssid) {
        [void]$out.Add('wifi: ' + $ssid)
        foreach ($f in 'State', 'Signal', 'Radio type', 'Band', 'Receive rate (Mbps)', 'Transmit rate (Mbps)', 'Channel') {
            $v = Get-SanNetshField $lines $f
            if ($v) { [void]$out.Add(('{0}: {1}' -f $f.ToLower(), $v)) }
        }
    } else { [void]$out.Add('wifi: not connected to Wi-Fi (maybe on cable, or Wi-Fi is off)') }
    foreach ($t in '1.1.1.1', '8.8.8.8') {
        Show-Spinner '  pinging '
        $p = Test-SanPing $t
        Clear-Spinner '  pinging '
        [void]$out.Add($(if ($null -ne $p.avg) { 'ping {0}: {1} ms, {2}% loss' -f $t, $p.avg, $p.loss } else { "ping ${t}: no reply" }))
    }
    if ($SpeedTest) {
        Write-Host -NoNewline '  testing download speed (up to 10 s)...' -ForegroundColor DarkGray
        $mbps = Test-SanDownload
        Write-Host -NoNewline ("`r" + (' ' * 45) + "`r")
        [void]$out.Add($(if ($mbps) { "download: $mbps Mbit/s" } else { "download: couldn't test right now" }))
    }
    return ($out -join "`n")
}

function Get-SanWifiPassword([string]$name) {
    $profiles = @(& "$env:WINDIR\System32\netsh.exe" wlan show profiles 2>$null | ForEach-Object { if ($_ -match ':\s*(.+)$' -and $_ -match 'Profile') { $Matches[1].Trim() } })
    if (-not $name) {
        $cur = Get-SanNetshField @(& "$env:WINDIR\System32\netsh.exe" wlan show interfaces 2>$null) 'SSID'
        $name = $cur
    }
    if (-not $name) { return @{ error = 'not connected; say which saved network'; saved_networks = ($profiles -join ', ') } }
    $pick = $profiles | Where-Object { $_ -eq $name } | Select-Object -First 1
    if (-not $pick) { $pick = $profiles | Where-Object { $_ -like "*$name*" } | Select-Object -First 1 }
    if (-not $pick) { return @{ error = "no saved Wi-Fi called '$name'"; saved_networks = ($profiles -join ', ') } }
    if (-not (Confirm-San "Show the saved password for Wi-Fi '$pick'?")) { return @{ result = 'user declined' } }
    $info = @(& "$env:WINDIR\System32\netsh.exe" wlan show profile name="$pick" key=clear 2>$null)
    $key = Get-SanNetshField $info 'Key Content'
    if (-not $key) { return @{ network = $pick; result = 'no password saved (open network, or needs admin)' } }
    return @{ network = $pick; password = $key }
}

# ---------- processes ----------
$script:CriticalProcs = 'system', 'idle', 'csrss', 'wininit', 'winlogon', 'lsass', 'services', 'smss', 'svchost', 'dwm',
    'explorer', 'fontdrvhost', 'sihost', 'ctfmon', 'audiodg', 'spoolsv', 'registry', 'memory compression', 'msmpeng', 'securityhealthservice', 'powershell', 'conhost', 'windowsterminal', 'openconsole'

# CPU over ~1 s and memory, grouped by app name (Chrome's 20 processes count as one).
function Get-SanTopProcesses([int]$top = 8) {
    $snap = { $h = @{}; foreach ($p in Get-Process) { try { $h[$p.Id] = @{ name = $p.ProcessName; cpu = $p.TotalProcessorTime.TotalMilliseconds; mem = $p.WorkingSet64 } } catch { $h[$p.Id] = @{ name = $p.ProcessName; cpu = $null; mem = $p.WorkingSet64 } } }; $h }
    $a = & $snap
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Milliseconds 1000
    $b = & $snap
    $ms = $sw.Elapsed.TotalMilliseconds * [Environment]::ProcessorCount
    $byName = @{}
    foreach ($id in $b.Keys) {
        $n = $b[$id].name
        if (-not $byName.ContainsKey($n)) { $byName[$n] = @{ name = $n; cpu = 0.0; mem = 0.0; count = 0 } }
        $g = $byName[$n]
        $g.count++; $g.mem += $b[$id].mem
        if ($a.ContainsKey($id) -and $null -ne $a[$id].cpu -and $null -ne $b[$id].cpu) { $g.cpu += ($b[$id].cpu - $a[$id].cpu) / $ms * 100 }
    }
    return @($byName.Values | Where-Object { $_.name -ne 'Idle' } | ForEach-Object { [pscustomobject]$_ } | Sort-Object cpu, mem -Descending | Select-Object -First $top)
}

function Get-SanTopText {
    $rows = Get-SanTopProcesses
    $lines = foreach ($r in $rows) {
        $n = if ($r.count -gt 1) { '{0} (x{1})' -f $r.name, $r.count } else { $r.name }
        '{0,-28} cpu {1,5:N1}%   memory {2}' -f $n, $r.cpu, (Format-SanSize $r.mem)
    }
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($os) { $lines = @($lines) + ('memory in use: {0} of {1}' -f (Format-SanSize (($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) * 1KB)), (Format-SanSize ($os.TotalVisibleMemorySize * 1KB))) }
    return (@($lines) -join "`n")
}

# Close an app by name: polite close first, then force whatever is left. Always asks.
function Stop-SanApp([string]$name) {
    $name = ($name -replace '\.exe$', '').Trim()
    if (-not $name) { return @{ error = 'which app?' } }
    if ($CriticalProcs -contains $name.ToLower()) { return @{ error = "$name is part of Windows (or San itself); closing it could crash the PC, so San won't." } }
    $procs = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { $procs = @(Get-Process | Where-Object { $_.MainWindowTitle -like "*$name*" -and $CriticalProcs -notcontains $_.ProcessName.ToLower() }) }
    if ($procs.Count -eq 0) { return @{ error = "no running app called $name" } }
    $label = '{0} ({1} process{2})' -f $procs[0].ProcessName, $procs.Count, $(if ($procs.Count -gt 1) { 'es' } else { '' })
    if (-not (Confirm-San "Close ${label}? Unsaved work in it may be lost.")) { return @{ result = 'user declined' } }
    foreach ($p in $procs) { try { if ($p.MainWindowHandle -ne [IntPtr]::Zero) { [void]$p.CloseMainWindow() } } catch {} }
    Start-Sleep -Seconds 3
    $left = @($procs | Where-Object { try { -not $_.HasExited } catch { $false } })
    foreach ($p in $left) { try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch {} }
    return @{ result = ('closed {0}{1}' -f $label, $(if ($left.Count) { " ($($left.Count) had to be forced)" } else { '' })) }
}
