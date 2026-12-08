# San Chat - UI: banner, boot intro, streaming word-wrap writer. ASCII only.

$script:SanLogo = @(
    '    ____    _    _   _ ',
    '   / ___|  / \  | \ | |',
    '   \___ \ / _ \ |  \| |',
    '    ___) / ___ \| |\  |',
    '   |____/_/   \_\_| \_|'
)
$script:SanLogoColors = 'Magenta', 'Magenta', 'Cyan', 'Cyan', 'Blue'

# Color presets for /theme. user/bot are saved to config as user_color/bot_color, so editing
# those by hand still works; the logo colors come from the theme name.
$script:SanThemes = [ordered]@{
    default = @{ user = 'Cyan';    bot = 'Green';    logo = @('Magenta', 'Magenta', 'Cyan', 'Cyan', 'Blue');         note = 'cyan and green, the classic' }
    neon    = @{ user = 'Magenta'; bot = 'Cyan';     logo = @('Magenta', 'Magenta', 'Cyan', 'Cyan', 'Yellow');       note = 'magenta and cyan, loud' }
    sandisk = @{ user = 'White';   bot = 'Red';      logo = @('Red', 'Red', 'Red', 'White', 'White');                note = 'SanDisk red and white' }
    ocean   = @{ user = 'Cyan';    bot = 'DarkCyan'; logo = @('Cyan', 'Cyan', 'DarkCyan', 'Blue', 'Blue');           note = 'cool blues' }
    matrix  = @{ user = 'Green';   bot = 'DarkGreen'; logo = @('Green', 'Green', 'DarkGreen', 'DarkGreen', 'Green'); note = 'green on black' }
    mono    = @{ user = 'White';   bot = 'Gray';     logo = @('White', 'White', 'Gray', 'Gray', 'DarkGray');         note = 'no colors, easy on the eyes' }
}

# Apply $cfg.theme (logo) and $cfg.user_color / bot_color (text) to the session.
function Use-SanTheme($cfg) {
    $t = $SanThemes[[string]$cfg.theme]
    if (-not $t) { $t = $SanThemes['default'] }
    $script:SanLogoColors = $t.logo
    $script:UserColor = Get-Color $cfg.user_color ([ConsoleColor]$t.user)
    $script:BotColor  = Get-Color $cfg.bot_color  ([ConsoleColor]$t.bot)
}

function Select-SanTheme($cfg, $factCount) {
    $names = @($SanThemes.Keys)
    $items = foreach ($n in $names) { @{ label = $n; note = $SanThemes[$n].note } }
    $cur = [Math]::Max(0, [array]::IndexOf([string[]]$names, [string]$cfg.theme))
    $i = Select-SanOption 'Pick a theme' $items $cur
    if ($i -lt 0) { Write-Dim 'kept your colors'; return }
    $t = $SanThemes[$names[$i]]
    foreach ($k in 'theme', 'user_color', 'bot_color') {
        if (-not ($cfg.PSObject.Properties.Name -contains $k)) { $cfg | Add-Member -NotePropertyName $k -NotePropertyValue '' }
    }
    $cfg.theme = $names[$i]; $cfg.user_color = $t.user; $cfg.bot_color = $t.bot
    Save-SanConfig $cfg
    Use-SanTheme $cfg
    Show-Banner $cfg $factCount
    Write-Wrapped ('Theme set to {0}. Looking good.' -f $names[$i]) $BotColor
}

function Get-ConsoleWidth {
    try { return [Math]::Max(40, $Host.UI.RawUI.WindowSize.Width - 2) } catch { return 80 }
}

function Get-Color($name, $fallback) {
    try { return [ConsoleColor]([string]$name) } catch { return $fallback }
}

# True if a key was pressed (consumes it). Also true when input is redirected,
# so animations auto-skip in scripted runs.
function Test-KeySkip {
    try {
        if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); return $true }
        return $false
    } catch { return $true }
}

function Wait-Skippable([int]$ms) {
    Start-Sleep -Milliseconds $ms
    return (Test-KeySkip)
}

function Show-Intro($cfg, [int]$factCount) {
    if (-not $cfg.intro) { return }
    Clear-Host
    if (Test-KeySkip) { return }

    $toolsState = if ($cfg.tools) { 'online' } else { 'off' }
    $steps = @(
        "mounting drive $DriveRoot",
        'verifying volume SANDISK',
        "linking neural core ($($cfg.model))",
        "loading memory ($factCount facts)",
        "tools $toolsState"
    )
    Write-Host ''
    Write-Host ('  SAN-OS v{0}  //  press any key to skip' -f (Get-SanVersion)) -ForegroundColor DarkGray
    Write-Host ''
    foreach ($s in $steps) {
        Write-Host -NoNewline '  [' -ForegroundColor DarkGray
        Write-Host -NoNewline ' OK ' -ForegroundColor Green
        Write-Host ("] " + $s) -ForegroundColor DarkGray
        if (Wait-Skippable 170) { return }
    }
    Write-Host ''
    $w = 32
    for ($i = 0; $i -le $w; $i++) {
        $bar = ('#' * $i) + ('-' * ($w - $i))
        Write-Host -NoNewline ("`r  booting [" + $bar + '] ' + [int]($i * 100 / $w) + '%') -ForegroundColor Cyan
        if (Wait-Skippable 22) { Write-Host ''; return }
    }
    Write-Host ''
    Start-Sleep -Milliseconds 150

    # glitch the logo in
    $glyphs = '#@%&$*+=?!/\<>01'.ToCharArray()
    $rand = New-Object Random
    foreach ($noise in 0.55, 0.35, 0.18, 0.06) {
        Clear-Host
        Write-Host ''
        for ($r = 0; $r -lt $SanLogo.Count; $r++) {
            $chars = $SanLogo[$r].ToCharArray()
            for ($c = 0; $c -lt $chars.Length; $c++) {
                if ($chars[$c] -ne ' ' -and $rand.NextDouble() -lt $noise) { $chars[$c] = $glyphs[$rand.Next($glyphs.Length)] }
            }
            $color = if ($rand.NextDouble() -lt $noise) { 'Green' } else { $SanLogoColors[$r] }
            Write-Host (-join $chars) -ForegroundColor $color
        }
        if (Wait-Skippable 110) { return }
    }
}

function Show-Banner($cfg, [int]$factCount) {
    Clear-Host
    Write-Host ''
    for ($i = 0; $i -lt $SanLogo.Count; $i++) { Write-Host $SanLogo[$i] -ForegroundColor $SanLogoColors[$i] }
    Write-Host ''
    $mem   = if ($cfg.memory) { "memory: $factCount facts" } else { 'memory: off' }
    $tools = if ($cfg.tools) { 'tools: on' } else { 'tools: off' }
    $backups = @($cfg.fallback_models | Where-Object { $_ -and $_ -ne $cfg.model }).Count
    $extra = @()
    if (Test-SanFastModel $cfg) { $extra += ('{0} mode' -f (Get-SanMode $cfg)) }
    if ($backups) { $extra += "+$backups backup" }
    $left = Get-SanLeft ([string]$cfg.model)
    if ($null -ne $left) { $extra += "$left left today" }
    $brain = if ($extra.Count) { '{0} ({1})' -f $cfg.model, ($extra -join ', ') } else { [string]$cfg.model }
    Write-Host ("   {0} online  |  {1}  |  {2}  |  {3}" -f $cfg.bot_name, $brain, $mem, $tools) -ForegroundColor DarkGray
    Write-Host '   type /help for commands' -ForegroundColor DarkGray
    Write-Host ''
}

function Show-Help {
    foreach ($c in $SanCommands) { Write-Host ('  ' + $c.usage.PadRight(27) + $c.desc) -ForegroundColor DarkGray }
    Write-Host '  tip: type / to get a live menu of these' -ForegroundColor DarkGray
    Write-Host ''
}

function Get-SanVersion {
    try { return ([IO.File]::ReadAllText((Join-Path $Here 'VERSION'))).Trim() } catch { return '?' }
}

function Write-Dim([string]$text) { Write-Host ('  ' + $text) -ForegroundColor DarkGray }

# Wrap a finished block of text (used for errors and fixed messages).
function Write-Wrapped([string]$text, [ConsoleColor]$color, [string]$indent = '  ') {
    $max = (Get-ConsoleWidth) - $indent.Length
    foreach ($para in ($text -split "`r?`n")) {
        if ($para.Trim() -eq '') { Write-Host ''; continue }
        $line = ''
        foreach ($word in ($para -split ' ')) {
            if ($line.Length -gt 0 -and ($line.Length + 1 + $word.Length) -gt $max) {
                Write-Host ($indent + $line) -ForegroundColor $color
                $line = $word
            } elseif ($line.Length -eq 0) { $line = $word } else { $line += ' ' + $word }
        }
        Write-Host ($indent + $line) -ForegroundColor $color
    }
}

# ---------- streaming writer: prints text as it arrives, wrapping on words ----------
function Start-Stream([ConsoleColor]$color, [int]$typingMs) {
    $script:SW = @{
        color = $color; typing = $typingMs; width = (Get-ConsoleWidth); indent = '  '
        col = 0; pending = ''; space = $false; lineStart = $true
    }
}

function Write-StreamWord([string]$word) {
    $sw = $script:SW
    # light markdown cleanup for a plain terminal
    if ($sw.lineStart -and $word -match '^#{1,6}$') { return }
    if ($sw.lineStart -and $word -eq '*') { $word = '-' }
    $word = $word.Replace('**', '').Replace('`', '')
    if ($word -eq '') { return }

    if ($sw.col -eq 0) { Write-Host -NoNewline $sw.indent; $sw.col = $sw.indent.Length; $sw.space = $false }
    $need = $word.Length + $(if ($sw.space) { 1 } else { 0 })
    if (-not $sw.lineStart -and ($sw.col + $need) -gt $sw.width) {
        Write-Host ''
        Write-Host -NoNewline $sw.indent
        $sw.col = $sw.indent.Length
        $sw.space = $false
    }
    $out = $(if ($sw.space) { ' ' } else { '' }) + $word
    Write-Host -NoNewline $out -ForegroundColor $sw.color
    $sw.col += $out.Length
    $sw.space = $false
    $sw.lineStart = $false
    if ($sw.typing -gt 0) { Start-Sleep -Milliseconds ([Math]::Min(60, $sw.typing * $word.Length)) }
}

function Write-StreamText([string]$text) {
    $sw = $script:SW
    $sw.pending += $text
    while ($true) {
        $m = [regex]::Match($sw.pending, '[ \t\r\n]')
        if (-not $m.Success) { break }
        $word = $sw.pending.Substring(0, $m.Index)
        $sep = $m.Value
        $sw.pending = $sw.pending.Substring($m.Index + 1)
        if ($word) { Write-StreamWord $word }
        if ($sep -eq "`n") {
            Write-Host ''
            $sw.col = 0; $sw.space = $false; $sw.lineStart = $true
        } elseif ($sep -ne "`r" -and $sw.col -gt 0) {
            $sw.space = $true
        }
    }
}

function Stop-Stream {
    $sw = $script:SW
    if ($sw.pending) { Write-StreamWord $sw.pending; $sw.pending = '' }
    if ($sw.col -gt 0) { Write-Host '' }
}

function Read-ApiKey {
    Write-Host '  No Gemini API key yet.' -ForegroundColor Yellow
    Write-Host '  Get a free one at https://aistudio.google.com/apikey and paste it here.' -ForegroundColor Yellow
    Write-Host '  (It is saved only on this drive, in SanChat\config.json.)' -ForegroundColor DarkGray
    $secure = Read-Host '  API key' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return ([Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Confirm-San([string]$question) {
    Write-Host -NoNewline ("  " + $question + ' [y/N] ') -ForegroundColor Yellow
    $a = Read-SanLine
    return ($null -ne $a -and $a.Trim() -match '^(y|yes)$')
}

# ---------- input/output seams: the window (gui.ps1) redefines these ----------
# One typed line (after a prompt was written with -NoNewline).
function Read-SanLine { return [Console]::In.ReadLine() }

# A key pressed right now, without waiting: 'Enter', 'Escape', another key name, or $null.
function Read-SanKeyNow {
    try {
        if ([Console]::KeyAvailable) { return [string][Console]::ReadKey($true).Key }
    } catch {}
    return $null
}

# "San: [model, tag]" before a streamed reply.
function Write-SanReplyHeader($cfg, [string]$model, [bool]$isFast) {
    if ($cfg.show_model) {
        # name the model that actually answered (after any fallback)
        $tag = if ($isFast) { ', fast' } elseif ($model -ne $cfg.model) { ', backup' } else { '' }
        Write-Host -NoNewline ('{0}:' -f $cfg.bot_name) -ForegroundColor $BotColor
        Write-Host (' [{0}{1}]' -f $model, $tag) -ForegroundColor DarkGray
    } else {
        $tag = if ($isFast) { ' (fast)' } else { '' }
        Write-Host ('{0}{1}:' -f $cfg.bot_name, $tag) -ForegroundColor $BotColor
    }
}
