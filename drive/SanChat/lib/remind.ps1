# San Chat - reminders. Kept on the drive (memory\reminders.json), so they follow the stick from PC to PC.
# Shown in the chat when San is open; the auto-pop watcher shows them when it isn't. ASCII only.

$script:RemindPath  = Join-Path $MemDir 'reminders.json'
$script:SanTray     = $null      # the tray icon used for notifications; kept alive until San closes
$script:RemindCheck = [datetime]::MinValue
$script:SanOpenMutex = $null     # tells the watcher "San is open, it shows the reminders"

function Get-SanReminders {
    $raw = Read-JsonArray $RemindPath   # assign first: piping its ,@() would pass the empty array as one item
    $out = New-Object System.Collections.ArrayList
    foreach ($x in $raw) { if ($x) { [void]$out.Add((ConvertTo-SanHashtable $x)) } }
    return ,$out.ToArray()
}
function Save-SanReminders($list) { Write-JsonArray $RemindPath @($list) }

function ConvertTo-SanDue([string]$when) {
    $when = ([string]$when).Trim()
    if (-not $when) { return $null }
    try {
        $styles = [Globalization.DateTimeStyles]::AssumeLocal
        $d = [datetime]::Parse($when, [Globalization.CultureInfo]::InvariantCulture, $styles)
        return $d.ToLocalTime()
    } catch {}
    try { return ([datetime]::Parse($when)).ToLocalTime() } catch { return $null }
}

function Format-SanDue($d) {
    $today = (Get-Date).Date
    $day = if ($d.Date -eq $today) { 'today' } elseif ($d.Date -eq $today.AddDays(1)) { 'tomorrow' } else { $d.ToString('ddd MMM d') }
    return ('{0} {1}' -f $day, $d.ToString('h:mm tt').ToLower())
}

# Upcoming reminders, soonest first: @{ n; due; text; id }
function Get-SanPendingReminders {
    $i = 0
    $all = Get-SanReminders
    $out = foreach ($r in ($all | Where-Object { -not $_.done } | Sort-Object { ConvertTo-SanDue $_.due })) {
        $i++
        @{ n = $i; id = [string]$r.id; due = (ConvertTo-SanDue $r.due); text = [string]$r.text }
    }
    if ($null -eq $out) { return ,@() }
    return ,@($out)
}

function Add-SanReminder([string]$when, [string]$text) {
    $text = ($text -replace '\s+', ' ').Trim()
    if (-not $text) { return @{ error = 'what should I remind you about?' } }
    if ($text.Length -gt 200) { $text = $text.Substring(0, 200) }
    $due = ConvertTo-SanDue $when
    if (-not $due) { return @{ error = "couldn't read the time '$when'; use e.g. 2026-12-05T17:00" } }
    if ($due -lt (Get-Date).AddSeconds(-30)) { return @{ error = ('that time has already passed ({0})' -f (Format-SanDue $due)) } }
    $list = New-Object System.Collections.ArrayList
    foreach ($r in (Get-SanReminders)) { if (-not $r.done) { [void]$list.Add($r) } }   # finished ones are dropped
    if ($list.Count -ge 50) { return @{ error = 'too many reminders (50); cancel some first' } }
    [void]$list.Add(@{ id = [guid]::NewGuid().ToString('N').Substring(0, 8); due = $due.ToString('o'); text = $text; made = (Get-Date).ToString('o'); done = $false })
    Save-SanReminders $list
    $note = if (Get-SanWatcherInstalled) { '' } else { ' (I can only show it while San is open: run "Install auto-pop.bat" so the watcher shows it when I am closed)' }
    return @{ result = ('reminder set for {0}: {1}{2}' -f (Format-SanDue $due), $text, $note) }
}

# n = the number from /reminders, or text to match.
function Remove-SanReminder([string]$which) {
    $which = ([string]$which).Trim()
    $pending = Get-SanPendingReminders
    $hit = $null
    $n = 0
    if ([int]::TryParse($which, [ref]$n)) { $hit = $pending | Where-Object { $_.n -eq $n } | Select-Object -First 1 }
    elseif ($which) { $hit = $pending | Where-Object { $_.text -like "*$which*" } | Select-Object -First 1 }
    if (-not $hit) { return @{ error = 'no such reminder' } }
    $all = Get-SanReminders
    $list = @($all | Where-Object { $_.id -ne $hit.id -and -not $_.done })
    Save-SanReminders $list
    return @{ result = ('cancelled: {0} ({1})' -f $hit.text, (Format-SanDue $hit.due)) }
}

function Get-SanRemindersText {
    $p = Get-SanPendingReminders
    if ($p.Count -eq 0) { return 'no reminders set' }
    return (($p | ForEach-Object { '{0}. {1} - {2}' -f $_.n, (Format-SanDue $_.due), $_.text }) -join "`n")
}

function Invoke-SanRemindersCommand([string]$arg) {
    $arg = ([string]$arg).Trim()
    if ($arg -eq 'clear') {
        if ((Get-SanPendingReminders).Count -eq 0) { Write-Dim 'no reminders to clear.'; return }
        if (Confirm-San 'Cancel all reminders?') { Save-SanReminders @(); Write-Dim 'all reminders cancelled.' } else { Write-Dim 'kept.' }
        return
    }
    if ($arg -match '^(cancel|del|delete|remove)\s+(.+)$') {
        $r = Remove-SanReminder $Matches[2]
        if ($r.error) { Write-Dim $r.error } else { Write-Dim $r.result }
        return
    }
    foreach ($l in ((Get-SanRemindersText) -split "`n")) { Write-Dim $l }
    Write-Dim 'tell me "remind me at 5pm to ..." to add one. /reminders cancel <n> removes one.'
}

# Due reminders (not done), marked done as they are taken.
function Pop-SanDueReminders {
    $now = Get-Date
    $all = Get-SanReminders
    $due = @($all | Where-Object { -not $_.done -and (ConvertTo-SanDue $_.due) -le $now })
    if ($due.Count -eq 0) { return ,@() }
    foreach ($r in $all) { if ($due | Where-Object { $_.id -eq $r.id }) { $r.done = $true } }
    Save-SanReminders $all
    return ,@($due | ForEach-Object { @{ text = [string]$_.text; due = (ConvertTo-SanDue $_.due) } })
}

function Show-SanToast([string]$title, [string]$text) {
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        if (-not $script:SanTray) {
            $script:SanTray = New-Object System.Windows.Forms.NotifyIcon
            $ico = Join-Path $Here 'san.ico'
            $script:SanTray.Icon = if (Test-Path $ico) { New-Object System.Drawing.Icon $ico } else { [System.Drawing.SystemIcons]::Information }
            $script:SanTray.Text = 'San Chat'
        }
        $script:SanTray.Visible = $true
        $script:SanTray.ShowBalloonTip(10000, $title, $text, [System.Windows.Forms.ToolTipIcon]::Info)
    } catch {}
}

function Close-SanToast { if ($script:SanTray) { try { $script:SanTray.Visible = $false; $script:SanTray.Dispose() } catch {}; $script:SanTray = $null } }

# Prints reminders that came due (or were missed while San was closed). Returns how many.
function Show-SanDueReminders([switch]$Missed) {
    $due = Pop-SanDueReminders
    foreach ($r in $due) {
        $late = ((Get-Date) - $r.due).TotalMinutes -gt 5
        $when = if ($late) { ' (was due {0})' -f (Format-SanDue $r.due) } else { '' }
        Write-Host ('  Reminder: {0}{1}' -f $r.text, $when) -ForegroundColor Yellow
        if (-not $Missed) { Show-SanToast 'San reminder' $r.text; try { [Console]::Beep(880, 200) } catch {} }
    }
    return $due.Count
}

# Cheap check for the input loop: reads the file at most every 15 s.
function Test-SanReminderDue {
    if (((Get-Date) - $script:RemindCheck).TotalSeconds -lt 15) { return $false }
    $script:RemindCheck = Get-Date
    try {
        $now = Get-Date
        foreach ($r in (Get-SanReminders)) { if (-not $r.done -and (ConvertTo-SanDue $r.due) -le $now) { return $true } }
    } catch {}
    return $false
}

# ---------- the auto-pop watcher shows reminders while San is closed ----------
function Enter-SanOpen {
    try { $script:SanOpenMutex = New-Object System.Threading.Mutex ($false, 'Local\SanChatOpen') } catch {}
}

function Get-SanWatcherInstalled { return (Test-Path (Join-Path (Join-Path $env:LOCALAPPDATA 'SanChat') 'watcher.ps1')) }

# If this PC has an older watcher than the drive, swap in the new one and restart it. Own PCs only.
function Update-SanWatcher {
    try {
        $dir = Join-Path $env:LOCALAPPDATA 'SanChat'
        $installed = Join-Path $dir 'watcher.ps1'
        $mine = Join-Path $Here 'watcher.ps1'
        if (-not (Test-Path $installed) -or -not (Test-Path $mine) -or -not (Test-Path (Join-Path $dir 'watcher.vbs'))) { return }
        if ((Get-FileHash $installed).Hash -eq (Get-FileHash $mine).Hash) { return }
        if (Test-SanBorrowedPc) { return }
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like '*SanChat\watcher.ps1*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Copy-Item $mine $installed -Force
        Start-Process "$env:WINDIR\System32\wscript.exe" -ArgumentList ('"' + (Join-Path $dir 'watcher.vbs') + '"')
        Write-Dim 'updated the auto-pop watcher on this PC (it now shows reminders too).'
    } catch {}
}
