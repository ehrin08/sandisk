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
        [void]$list.Add((New-ToolDecl 'screenshot' ('Take a screenshot of the PC screen and look at it. The chat window is hidden while it captures. ' +
            'Use it when the user asks about something on their screen (an error, a window, a page, "what am I looking at"). The user must approve it first.') `
            @{ screen = @{ type = 'string'; enum = @('all', 'primary'); description = 'all = every monitor (default), primary = main monitor only' } } $null))
    }
    if ($cfg.memory) {
        [void]$list.Add((New-ToolDecl 'remember' 'Save a short lasting fact about the user so you remember it in future chats.' @{ fact = (& $str 'e.g. "Name is San" or "Likes architecture"') } @('fact')))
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

# Capture the screen with the chat window minimized. Returns @{ mime; data (base64); width; height }.
# Big screens are scaled so the long side is at most $MaxSide pixels (keeps uploads small).
function Get-SanScreenshot([string]$screen, [int]$MaxSide = 2560) {
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    if (-not ('San.Win32' -as [type])) {
        Add-Type -Namespace San -Name Win32 -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
    }
    [void][San.Win32]::SetProcessDPIAware()   # real pixels on scaled (125%, 150%) displays
    $b = if ($screen -eq 'primary') { [Windows.Forms.Screen]::PrimaryScreen.Bounds } else { [Windows.Forms.SystemInformation]::VirtualScreen }

    # the window you typed in (console or Windows Terminal) is in front right now: tuck it away
    $win = [San.Win32]::GetForegroundWindow()
    $hid = ($win -ne [IntPtr]::Zero) -and [San.Win32]::ShowWindow($win, 6)   # 6 = minimize
    if ($hid) { Start-Sleep -Milliseconds 450 }                               # let the animation finish
    $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
    try {
        $g = [Drawing.Graphics]::FromImage($bmp)
        try { $g.CopyFromScreen($b.X, $b.Y, 0, 0, $b.Size) } finally { $g.Dispose() }
    } finally {
        if ($hid) { [void][San.Win32]::ShowWindow($win, 9); [void][San.Win32]::SetForegroundWindow($win) }   # 9 = restore
    }

    $img = $bmp
    $scale = [Math]::Min(1.0, $MaxSide / [double][Math]::Max($b.Width, $b.Height))
    if ($scale -lt 1.0) {
        $img = New-Object Drawing.Bitmap ([int]($b.Width * $scale)), ([int]($b.Height * $scale))
        $g = [Drawing.Graphics]::FromImage($img)
        $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($bmp, 0, 0, $img.Width, $img.Height)
        $g.Dispose(); $bmp.Dispose()
    }
    $ms = New-Object IO.MemoryStream
    try {
        $jpeg = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
        $ep = New-Object Drawing.Imaging.EncoderParameters 1
        $ep.Param[0] = New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality), ([long]85)
        $img.Save($ms, $jpeg, $ep)
        return @{ mime = 'image/jpeg'; data = [Convert]::ToBase64String($ms.ToArray()); width = $img.Width; height = $img.Height }
    } finally { $ms.Dispose(); $img.Dispose() }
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
                if (-not (Confirm-San 'Take a screenshot and send it to Gemini?')) { return @{ result = 'user declined' } }
                $shot = Get-SanScreenshot ([string]$a.screen)
                Write-Dim ('[captured {0}x{1}]' -f $shot.width, $shot.height)
                # _image is pulled out by Invoke-SanTurn and sent to Gemini as an image part
                return @{ result = ('screenshot taken ({0}x{1}), image attached' -f $shot.width, $shot.height); _image = $shot }
            }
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
            default { return @{ error = "unknown tool $name" } }
        }
    } catch {
        return @{ error = $_.Exception.Message }
    }
}
