# San Chat - tools Gemini can call. Anything that opens something asks y/N first.
# File tools are locked to the San drive. ASCII only.

function New-ToolDecl([string]$name, [string]$desc, [hashtable]$params, [string[]]$required) {
    $d = @{ name = $name; description = $desc }
    if ($params -and $params.Count -gt 0) {
        $d.parameters = @{ type = 'object'; properties = $params }
        if ($required) { $d.parameters.required = @($required) }
    }
    return $d
}

function Get-ToolDeclarations($cfg) {
    $list = New-Object System.Collections.ArrayList
    $str = { param($desc) @{ type = 'string'; description = $desc } }
    if ($cfg.tools) {
        [void]$list.Add((New-ToolDecl 'open_website' 'Open a website in the default browser.' @{ url = (& $str 'Full http or https URL') } @('url')))
        [void]$list.Add((New-ToolDecl 'open_app' 'Launch an app on this PC by name, e.g. notepad, calculator, paint, explorer, chrome, edge, spotify, vscode, word, excel.' @{ name = (& $str 'App name') } @('name')))
        [void]$list.Add((New-ToolDecl 'open_file' 'Open a file or folder on the San flash drive with its default app.' @{ path = (& $str 'Path relative to the drive root, e.g. "Enzo" or "RENDER1.png"') } @('path')))
        [void]$list.Add((New-ToolDecl 'list_files' 'List files and folders on the San flash drive.' @{ path = (& $str 'Folder path relative to the drive root. Empty string for the root.') } $null))
        [void]$list.Add((New-ToolDecl 'read_text_file' 'Read a text file (up to 20 KB) on the San flash drive.' @{ path = (& $str 'Path relative to the drive root') } @('path')))
        [void]$list.Add((New-ToolDecl 'system_info' 'Get the current date and time, PC name, Windows version, battery level and free space on the flash drive.' $null $null))
        [void]$list.Add((New-ToolDecl 'save_note' 'Save a note for the user to notes.txt on the drive.' @{ text = (& $str 'The note') } @('text')))
        [void]$list.Add((New-ToolDecl 'run_command' ('Run a shell command on this Windows PC and get its output. The user sees the command and must approve it first. ' +
            'Use it when the user asks for something a command does best (network info, processes, disk usage, creating folders, git, ping...). ' +
            'Prefer read-only commands, keep it to one command, never chain destructive steps, and never run interactive programs. Starts in the user''s home folder.') `
            @{ command = (& $str 'The command to run'); shell = @{ type = 'string'; enum = @('powershell', 'cmd'); description = 'Which shell. Default powershell.' }; purpose = (& $str 'Short plain-English description of what this does, shown to the user') } `
            @('command', 'purpose')))
        [void]$list.Add((New-ToolDecl 'screenshot' ('Look at the PC screen. The chat window is hidden while it captures. ' +
            'Use it when the user asks about something on their screen (an error, a window, a page, "what am I looking at"). The user must approve it first. ' +
            'area=window captures one app window by title (e.g. "chrome", "excel"); area=region lets the user drag a box around the part they mean.') `
            @{ area = @{ type = 'string'; enum = @('screen', 'window', 'region'); description = 'screen (default), window, or region' }
               window = (& $str 'For area=window: part of the window title or app name')
               screen = @{ type = 'string'; enum = @('all', 'primary'); description = 'For area=screen: all monitors (default) or primary only' } } $null))
    }
    if ($cfg.tools) {
        [void]$list.Add((New-ToolDecl 'cleanup_scan' 'See how much space can be freed on this PC (temp files, browser caches, recycle bin...). Report only: tell the user to type /cleanup to actually free it, item by item.' $null $null))
        [void]$list.Add((New-ToolDecl 'wifi_info' 'Wi-Fi network, signal, link speed and ping times. Set speed_test=true to also measure download speed (takes ~10 s).' @{ speed_test = @{ type = 'boolean'; description = 'Also run a ~10 s download speed test' } } $null))
        [void]$list.Add((New-ToolDecl 'wifi_password' 'Show the saved password of a Wi-Fi network on this PC (the current one if no name). The user must approve it.' @{ name = (& $str 'Wi-Fi network name; empty for the current one') } $null))
        [void]$list.Add((New-ToolDecl 'top_processes' 'Which apps are using the most CPU and memory right now.' $null $null))
        [void]$list.Add((New-ToolDecl 'set_reminder' ('Set a reminder for the user. Work out the exact local date and time from the current time in your instructions. ' +
            'It pops up in San when due (or as a Windows notification while San is closed and the drive is plugged in).') `
            @{ when = (& $str 'Local date and time, ISO 8601, e.g. 2026-12-05T17:00'); text = (& $str 'What to remind them about, short') } @('when', 'text')))
        [void]$list.Add((New-ToolDecl 'list_reminders' 'List the reminders that are set, numbered.' $null $null))
        [void]$list.Add((New-ToolDecl 'cancel_reminder' 'Cancel a reminder by its number from list_reminders, or by words from its text.' @{ which = (& $str 'Number or part of the text') } @('which')))
        [void]$list.Add((New-ToolDecl 'close_app' 'Close an app by name (e.g. chrome, spotify). Windows system processes are refused. The user must approve it.' @{ name = (& $str 'App or process name') } @('name')))
    }
    if ($cfg.memory) {
        [void]$list.Add((New-ToolDecl 'remember' 'Save a short lasting fact about the user so you remember it in future chats.' @{ fact = (& $str 'e.g. "Name is Alex" or "Likes architecture"') } @('fact')))
        [void]$list.Add((New-ToolDecl 'pc_note' ('Save a short note about THIS PC only (not about the user), shown when San is back on this PC. ' +
            'e.g. "printer is the HP on the 2nd floor", "Wi-Fi here drops often", "use the Guest account".') @{ note = (& $str 'The note') } @('note')))
    }
    if ($list.Count -eq 0) { return $null }
    return ,$list.ToArray()
}

# Resolve a path the model gave us; $null if it points outside the drive.
function Resolve-DrivePath([string]$p) {
    if ($null -eq $p) { $p = '' }
    $p = $p.Trim().Trim('"').Replace('/', '\')
    $root = [IO.Path]::GetFullPath($DriveRoot)
    if ($p -match '^[A-Za-z]:') { $full = $p } else { $full = [IO.Path]::Combine($root, $p.TrimStart('\')) }
    try { $full = [IO.Path]::GetFullPath($full) } catch { return $null }
    if (-not $full.EndsWith('\') -and (Test-Path -LiteralPath $full -PathType Container)) { $cmp = $full + '\' } else { $cmp = $full }
    if (-not $cmp.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $null }
    return $full
}

$script:AppAliases = @{
    'calculator' = 'calc'; 'paint' = 'mspaint'; 'file explorer' = 'explorer'; 'files' = 'explorer'
    'vscode' = 'code'; 'vs code' = 'code'; 'visual studio code' = 'code'; 'word' = 'winword'
    'powerpoint' = 'powerpnt'; 'edge' = 'msedge'; 'microsoft edge' = 'msedge'; 'google chrome' = 'chrome'
    'command prompt' = 'cmd'; 'terminal' = 'wt'; 'task manager' = 'taskmgr'; 'settings' = 'ms-settings:'
}

function Start-SanApp([string]$name) {
    $key = $name.Trim().ToLower()
    $target = if ($AppAliases.ContainsKey($key)) { $AppAliases[$key] } else { $key }
    try { Start-Process $target -ErrorAction Stop; return "opened $name" } catch {}
    # Store apps (Spotify, WhatsApp, ...) live in the Start menu app list
    try {
        $app = Get-StartApps -ErrorAction Stop | Where-Object { $_.Name -like "*$name*" } | Select-Object -First 1
        if ($app) { Start-Process ("shell:AppsFolder\" + $app.AppID); return "opened $($app.Name)" }
    } catch {}
    return $null
}

function Get-SystemInfoText {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $lines = @(
        ('time: ' + (Get-Date -Format 'dddd, MMMM d yyyy, h:mm tt')),
        ('pc: ' + $env:COMPUTERNAME),
        ('windows: ' + $(if ($os) { $os.Caption } else { 'unknown' }))
    )
    $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bat) {
        $plug = if ($bat.BatteryStatus -eq 2) { 'plugged in' } else { 'on battery' }
        $lines += "battery: $($bat.EstimatedChargeRemaining)% ($plug)"
    } else { $lines += 'battery: none (desktop PC)' }
    try {
        $d = New-Object System.IO.DriveInfo ($DriveRoot.Substring(0, 1))
        $lines += ('flash drive: {0:N1} GB free of {1:N1} GB' -f ($d.AvailableFreeSpace / 1GB), ($d.TotalSize / 1GB))
    } catch {}
    return ($lines -join "`n")
}

$script:RiskyCommand ='(?i)(\bdel\b.*\s/s|\berase\b|\brd\b|\brmdir\b|\bremove-item\b.*-r|\brm\b\s+-r|(^|[;&|(]\s*)format(\.com)?\s+[a-z]:|format-volume|\bdiskpart\b|\breg\s+(delete|add)\b|\bshutdown\b|stop-computer|restart-computer|set-executionpolicy|\bbcdedit\b|cipher\s+/w|clear-disk|remove-partition|\btakeown\b|\bicacls\b)'

function Invoke-SanCommand($cfg, [string]$command, [string]$shell, [string]$purpose) {
    if (-not $command.Trim()) { return @{ error = 'empty command' } }
    if ($shell -ne 'cmd') { $shell = 'powershell' }

    Write-Host ''
    Write-Host ('  +-- ' + $(if ($purpose) { $purpose } else { 'run a command' })) -ForegroundColor DarkGray
    Write-Host ('  |  ' + $shell + '> ') -NoNewline -ForegroundColor DarkGray
    Write-Host $command -ForegroundColor Yellow
    if ($command -match $RiskyCommand) {
        Write-Host '  |  !! this can delete or change things on your PC' -ForegroundColor Red
    }
    Write-Host '  +--' -ForegroundColor DarkGray
    if (-not (Confirm-San 'Run it?')) { return @{ result = 'user declined' } }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($shell -eq 'cmd') {
        $psi.FileName = "$env:WINDIR\System32\cmd.exe"
        $psi.Arguments = '/d /c ' + $command
        $oem = [Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
        $psi.StandardOutputEncoding = [Text.Encoding]::GetEncoding($oem)
        $psi.StandardErrorEncoding  = [Text.Encoding]::GetEncoding($oem)
    } else {
        # errors go to stdout as plain text (otherwise PowerShell sends them as CLIXML)
        $full = '[Console]::OutputEncoding=[Text.Encoding]::UTF8; $ProgressPreference=''SilentlyContinue''; $global:SanErr=$false' + "`n" +
                "& {`n" + $command + "`n} 2>&1 | ForEach-Object { if (`$_ -is [Management.Automation.ErrorRecord]) { `$global:SanErr=`$true; 'ERROR: ' + `$_.Exception.Message } else { `$_ } } | Out-String -Stream -Width 200`n" +
                'if ($global:SanErr) { exit 1 } elseif ($LASTEXITCODE) { exit $LASTEXITCODE }'
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($full))
        $psi.FileName = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ' + $enc
        $psi.StandardOutputEncoding = $Utf8NoBom
        $psi.StandardErrorEncoding  = $Utf8NoBom
    }
    $psi.WorkingDirectory = $env:USERPROFILE
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true

    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()                      # interactive prompts get EOF instead of hanging
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()

    $timeout = [Math]::Max(5, [int]$cfg.cmd_timeout)
    $label = '  running '
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $timedOut = $false
    while (-not $p.HasExited) {
        Show-Spinner $label
        Start-Sleep -Milliseconds 100
        if ($sw.Elapsed.TotalSeconds -gt $timeout) {
            $timedOut = $true
            & "$env:WINDIR\System32\taskkill.exe" /PID $p.Id /T /F 2>&1 | Out-Null
            break
        }
    }
    Clear-Spinner $label
    [void]$p.WaitForExit(3000)
    $out = ''
    if ($outTask.Wait(2000)) { $out = $outTask.Result }
    if ($errTask.Wait(2000) -and $errTask.Result) { $out += "`n" + $errTask.Result }
    $out = $out.Trim()
    $code = if ($timedOut) { 'timeout' } else { $p.ExitCode }

    # show the user a preview
    $lines = @($out -split "`r?`n")
    if ($out) {
        $show = [Math]::Min(25, $lines.Count)
        for ($i = 0; $i -lt $show; $i++) { Write-Dim ('| ' + $lines[$i]) }
        if ($lines.Count -gt $show) { Write-Dim ('| ... {0} more lines' -f ($lines.Count - $show)) }
    } else { Write-Dim '| (no output)' }
    if ($timedOut) { Write-Host "  stopped after $timeout s" -ForegroundColor Red }
    Write-Host ''

    if ($out.Length -gt 8000) { $out = $out.Substring(0, 8000) + "`n...[output trimmed]" }
    return @{ exit_code = [string]$code; output = $out }
}

# Runs one tool call. Always returns a hashtable for functionResponse.response.
function Invoke-SanTool($cfg, [string]$name, $a) {
    $argText = ''
    if ($a) { $argText = (@($a.PSObject.Properties) | ForEach-Object { [string]$_.Value }) -join ', ' }
    if ($argText.Length -gt 60) { $argText = $argText.Substring(0, 57) + '...' }
    Write-Dim ('[{0} -> {1}({2})]' -f $cfg.bot_name, $name, $argText)

    try {
        switch ($name) {
            'open_website' {
                $url = [string]$a.url
                if ($url -notmatch '^https?://') { $url = 'https://' + $url }
                if (-not [Uri]::IsWellFormedUriString($url, 'Absolute')) { return @{ error = 'not a valid URL' } }
                if (-not (Confirm-San "Open $url ?")) { return @{ result = 'user declined' } }
                Start-Process $url
                return @{ result = "opened $url" }
            }
            'open_app' {
                $app = [string]$a.name
                if ($app -notmatch '^[\w .\-+]{1,40}$') { return @{ error = 'app name not allowed' } }
                if (-not (Confirm-San "Open the app '$app' ?")) { return @{ result = 'user declined' } }
                $r = Start-SanApp $app
                if ($r) { return @{ result = $r } } else { return @{ error = "couldn't find an app called $app" } }
            }
            'open_file' {
                $full = Resolve-DrivePath $a.path
                if (-not $full) { return @{ error = 'only files on the San drive can be opened' } }
                if (-not (Test-Path -LiteralPath $full)) { return @{ error = 'not found' } }
                if (-not (Confirm-San "Open $full ?")) { return @{ result = 'user declined' } }
                Invoke-Item -LiteralPath $full
                return @{ result = "opened $full" }
            }
            'list_files' {
                $full = Resolve-DrivePath $a.path
                if (-not $full) { return @{ error = 'only folders on the San drive can be listed' } }
                if (-not (Test-Path -LiteralPath $full -PathType Container)) { return @{ error = 'folder not found' } }
                $items = Get-ChildItem -LiteralPath $full -ErrorAction SilentlyContinue | Select-Object -First 200
                $out = foreach ($i in $items) {
                    if ($i.PSIsContainer) { "[folder] $($i.Name)" } else { '{0} ({1:N1} MB)' -f $i.Name, ($i.Length / 1MB) }
                }
                return @{ folder = $full; items = (@($out) -join "`n") }
            }
            'read_text_file' {
                $full = Resolve-DrivePath $a.path
                if (-not $full) { return @{ error = 'only files on the San drive can be read' } }
                if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return @{ error = 'file not found' } }
                if ((Get-Item -LiteralPath $full).Length -gt 20KB) { return @{ error = 'file is bigger than 20 KB' } }
                $t = Get-Content -LiteralPath $full -Raw -Encoding UTF8
                if ($t -match "`0") { return @{ error = 'that is not a text file' } }
                return @{ content = [string]$t }
            }
            'system_info' { return @{ result = (Get-SystemInfoText) } }
            'screenshot' {
                $area = if ($a.area) { [string]$a.area } else { 'screen' }
                $what = switch ($area) { 'window' { "the '$($a.window)' window" } 'region' { 'a part of the screen you pick' } default { 'the screen' } }
                if (-not (Confirm-San "Capture $what and send it to Gemini?")) { return @{ result = 'user declined' } }
                $shot = Get-SanScreenshot ([string]$a.screen) -area $area -window ([string]$a.window)
                if ($shot.error) { return @{ error = $shot.error } }
                Write-Dim ('[captured {0}, {1}x{2}]' -f $shot.what, $shot.width, $shot.height)
                # _image is pulled out by Invoke-SanTurn and sent to Gemini as an image part
                return @{ result = ('captured {0} ({1}x{2}), image attached' -f $shot.what, $shot.width, $shot.height); _image = $shot }
            }
            'cleanup_scan' { return @{ result = (Get-SanCleanupText) } }
            'wifi_info' { return @{ result = (Get-SanWifiText -SpeedTest:([bool]$a.speed_test)) } }
            'wifi_password' { return (Get-SanWifiPassword ([string]$a.name)) }
            'top_processes' { return @{ result = (Get-SanTopText) } }
            'close_app' { return (Stop-SanApp ([string]$a.name)) }
            'run_command' { return (Invoke-SanCommand $cfg ([string]$a.command) ([string]$a.shell) ([string]$a.purpose)) }
            'save_note' {
                $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), ([string]$a.text).Trim()
                [IO.File]::AppendAllText((Join-Path $Here 'notes.txt'), $line + "`r`n", $Utf8NoBom)
                return @{ result = 'saved to SanChat\notes.txt' }
            }
            'remember' {
                $r = Add-MemoryFact ([string]$a.fact)
                return @{ result = $r }
            }
            'pc_note' { return @{ result = (Add-SanPcNote ([string]$a.note)) } }
            'set_reminder' { return (Add-SanReminder ([string]$a.when) ([string]$a.text)) }
            'list_reminders' { return @{ result = (Get-SanRemindersText) } }
            'cancel_reminder' { return (Remove-SanReminder ([string]$a.which)) }
            default { return @{ error = "unknown tool $name" } }
        }
    } catch {
        return @{ error = $_.Exception.Message }
    }
}
