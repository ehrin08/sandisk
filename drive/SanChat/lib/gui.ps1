# San Chat - the window. Dot-sourced by main.ps1 AFTER core.ps1 when San runs as an app (chat.ps1 -Gui).
# San's logic stays the same: this file redefines the console functions everything already goes
# through (Write-Host, Read-Host, Start-Sleep, Read-SanInput, Confirm-San...), so output lands in the
# window and questions are answered in it. One thread: Start-Sleep pumps the window while San waits.
# The form lives in $global:SanGui, so it survives a reload (chat.ps1 runs main.ps1 again). ASCII only.

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$script:SanGuiMode = $true

# ---------- colors: light or dark, following Windows ----------
function Test-SanDarkMode {
    try {
        $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).AppsUseLightTheme
        return ($v -eq 0)
    } catch { return $false }
}

function New-SanGuiPalette([bool]$dark) {
    $hex = if ($dark) {
        @{ bg = '1E1F22'; panel = '2B2D31'; input = '383A40'; text = 'E3E3E3'; muted = '8B8F96'; accent = '4C8DF6'; accentText = 'FFFFFF'
           Black = 'E3E3E3'; DarkBlue = '6C8EEF'; DarkGreen = '4CAF7A'; DarkCyan = '3FB6C6'; DarkRed = 'E0605E'; DarkMagenta = 'C27BD8'
           DarkYellow = 'D9A441'; Gray = 'E3E3E3'; DarkGray = '8B8F96'; Blue = '7AA2F7'; Green = '5CCB8A'; Cyan = '56C8E0'; Red = 'F07178'
           Magenta = 'D68CF0'; Yellow = 'E8C15A'; White = 'E3E3E3' }
    } else {
        @{ bg = 'FFFFFF'; panel = 'F3F3F3'; input = 'FFFFFF'; text = '1F1F1F'; muted = '6B6F76'; accent = '2463EB'; accentText = 'FFFFFF'
           Black = '1F1F1F'; DarkBlue = '1F4FB8'; DarkGreen = '1E7B45'; DarkCyan = '0E7C86'; DarkRed = 'B3261E'; DarkMagenta = '8A3FA0'
           DarkYellow = '9A6A00'; Gray = '1F1F1F'; DarkGray = '6B6F76'; Blue = '2457C5'; Green = '1E8449'; Cyan = '0B7D99'; Red = 'C4302B'
           Magenta = '9C3FB0'; Yellow = 'A86E00'; White = '1F1F1F' }
    }
    $p = @{}
    foreach ($k in $hex.Keys) { $p[$k] = [Drawing.ColorTranslator]::FromHtml('#' + $hex[$k]) }
    return $p
}

function Get-SanGuiColor($c) {
    $p = $global:SanGui.pal
    if ($null -eq $c -or [string]$c -eq '') { return $p.text }
    $n = [string]$c
    if ($p.ContainsKey($n)) { return $p[$n] }
    return $p.text
}

# ---------- the window ----------
function Get-SanGuiGeometryPath { return (Join-Path (Join-Path $Here 'memory') 'window.json') }

function New-SanGui {
    try { [void][San.Native]::SetProcessDPIAware() } catch {}
    [Windows.Forms.Application]::EnableVisualStyles()
    $dark = Test-SanDarkMode
    $pal = New-SanGuiPalette $dark
    $g = @{
        pal = $pal; dark = $dark
        queue = New-Object System.Collections.Queue      # what you sent (messages, commands, answers)
        keyq = New-Object System.Collections.Queue       # Enter / Escape, for /talk and the unplug wait
        hist = New-Object System.Collections.ArrayList   # your earlier messages (Up/Down)
        histIdx = 0; lineStart = 0; closeAsked = $false; reallyClose = $false
        prompting = $false; secret = $false; lastKeyPoll = [datetime]::MinValue; cmds = @()
    }
    $global:SanGui = $g

    $form = New-Object Windows.Forms.Form
    $g.form = $form
    $form.Text = 'San Chat'
    $form.BackColor = $pal.bg
    $form.ForeColor = $pal.text
    $form.Font = New-Object Drawing.Font('Segoe UI', 10)
    $form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
    $form.KeyPreview = $true
    $form.AllowDrop = $true
    $form.StartPosition = 'Manual'
    $ico = Join-Path $Here 'san.ico'
    if (Test-Path $ico) { try { $form.Icon = New-Object Drawing.Icon $ico } catch {} }
    $scale = 1.0
    try { $gr = $form.CreateGraphics(); $scale = $gr.DpiX / 96.0; $gr.Dispose() } catch {}
    $g.scale = $scale
    $px = { param($n) [int]($n * $global:SanGui.scale) }

    # size and place: last time's, else a comfortable default in the middle of the screen
    $wa = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.MinimumSize = New-Object Drawing.Size((& $px 420), (& $px 360))
    $bounds = New-Object Drawing.Rectangle(0, 0, (& $px 760), (& $px 680))
    $bounds.X = $wa.X + [int](($wa.Width - $bounds.Width) / 2); $bounds.Y = $wa.Y + [int](($wa.Height - $bounds.Height) / 2)
    try {
        $saved = Get-Content (Get-SanGuiGeometryPath) -Raw -ErrorAction Stop | ConvertFrom-Json
        $r = New-Object Drawing.Rectangle([int]$saved.x, [int]$saved.y, [int]$saved.w, [int]$saved.h)
        $onScreen = $false
        foreach ($s in [Windows.Forms.Screen]::AllScreens) { if ($s.WorkingArea.IntersectsWith($r)) { $onScreen = $true } }
        if ($onScreen -and $r.Width -ge 300 -and $r.Height -ge 250) { $bounds = $r }
        if ($saved.max) { $g.startMax = $true }
    } catch {}
    $form.Bounds = $bounds

    # header: name + one status line
    $head = New-Object Windows.Forms.Panel
    $head.Dock = 'Top'; $head.Height = (& $px 54); $head.BackColor = $pal.panel
    $head.Padding = New-Object Windows.Forms.Padding((& $px 16), (& $px 6), (& $px 16), (& $px 6))
    $title = New-Object Windows.Forms.Label
    $title.Text = [string]$cfg.bot_name; $title.AutoSize = $true
    $title.Font = New-Object Drawing.Font('Segoe UI Semibold', 13)
    $title.ForeColor = $pal.text; $title.Location = New-Object Drawing.Point((& $px 14), (& $px 4))
    $sub = New-Object Windows.Forms.Label
    $sub.AutoSize = $true; $sub.Font = New-Object Drawing.Font('Segoe UI', 8.5)
    $sub.ForeColor = $pal.muted; $sub.Location = New-Object Drawing.Point((& $px 16), (& $px 31))
    $head.Controls.AddRange(@($title, $sub))
    $g.title = $title; $g.sub = $sub

    # transcript
    $log = New-Object Windows.Forms.RichTextBox
    $log.Dock = 'Fill'; $log.ReadOnly = $true; $log.BorderStyle = 'None'
    $log.BackColor = $pal.bg; $log.ForeColor = $pal.text
    $log.Font = New-Object Drawing.Font('Segoe UI', 10.5)
    $log.DetectUrls = $true; $log.HideSelection = $false; $log.TabStop = $false
    $log.ScrollBars = 'Vertical'
    $log.add_LinkClicked({ param($s, $e) try { Start-Process $e.LinkText } catch {} })
    $g.log = $log
    $g.fontText = $log.Font
    $g.fontBold = New-Object Drawing.Font('Segoe UI Semibold', 10.5)
    $g.fontSmall = New-Object Drawing.Font('Segoe UI', 8.5)
    $g.fontMono = New-Object Drawing.Font('Consolas', 10)
    $logWrap = New-Object Windows.Forms.Panel
    $logWrap.Dock = 'Fill'; $logWrap.BackColor = $pal.bg
    $logWrap.Padding = New-Object Windows.Forms.Padding((& $px 18), (& $px 10), (& $px 8), (& $px 6))
    $logWrap.Controls.Add($log)

    # bottom: input box, buttons, status line
    $bottom = New-Object Windows.Forms.Panel
    $bottom.Dock = 'Bottom'; $bottom.Height = (& $px 132); $bottom.BackColor = $pal.panel
    $bottom.Padding = New-Object Windows.Forms.Padding((& $px 14), (& $px 10), (& $px 14), (& $px 4))
    $g.bottom = $bottom

    $status = New-Object Windows.Forms.Label
    $status.Dock = 'Bottom'; $status.Height = (& $px 20); $status.ForeColor = $pal.muted
    $status.Font = New-Object Drawing.Font('Segoe UI', 8.5); $status.TextAlign = 'MiddleLeft'
    $g.status = $status

    $bar = New-Object Windows.Forms.Panel
    $bar.Dock = 'Bottom'; $bar.Height = (& $px 36)
    $bar.Padding = New-Object Windows.Forms.Padding(0, (& $px 4), 0, 0)

    $inBox = New-Object Windows.Forms.Panel
    $inBox.Dock = 'Fill'; $inBox.BackColor = $pal.input
    $inBox.Padding = New-Object Windows.Forms.Padding((& $px 8), (& $px 6), (& $px 8), (& $px 4))
    $input = New-Object Windows.Forms.TextBox
    $input.Dock = 'Fill'; $input.Multiline = $true; $input.BorderStyle = 'None'
    $input.BackColor = $pal.input; $input.ForeColor = $pal.text
    $input.Font = New-Object Drawing.Font('Segoe UI', 10.5); $input.AcceptsReturn = $true
    $input.ScrollBars = 'None'
    $inBox.Controls.Add($input)
    $g.input = $input

    $mkBtn = {
        param($text, $tip, [bool]$main)
        $p = $global:SanGui.pal
        $b = New-Object Windows.Forms.Button
        $b.Text = $text; $b.FlatStyle = 'Flat'; $b.AutoSize = $true
        $b.Height = [int](28 * $global:SanGui.scale)
        $b.Font = New-Object Drawing.Font('Segoe UI', 9)
        $b.Cursor = [Windows.Forms.Cursors]::Hand; $b.TabStop = $false
        if ($main) { $b.BackColor = $p.accent; $b.ForeColor = $p.accentText; $b.FlatAppearance.BorderSize = 0 }
        else { $b.BackColor = $p.panel; $b.ForeColor = $p.text; $b.FlatAppearance.BorderColor = $p.muted; $b.FlatAppearance.BorderSize = 1 }
        $b.Margin = New-Object Windows.Forms.Padding(0, 0, [int](6 * $global:SanGui.scale), 0)
        $global:SanGui.tips.SetToolTip($b, $tip)
        return $b
    }
    $g.tips = New-Object Windows.Forms.ToolTip
    $left = New-Object Windows.Forms.FlowLayoutPanel
    $left.Dock = 'Fill'; $left.WrapContents = $false
    $snip = & $mkBtn 'Snip' 'Drag a box on screen and ask about it (/snip)' $false
    $clip = & $mkBtn 'Clip' 'Ask about what you copied (/clip)' $false
    $talk = & $mkBtn 'Talk' 'Say your message out loud; click again or press Enter to send (/talk)' $false
    $att  = & $mkBtn 'Attach' 'Ask about a file (/grab). You can also drop a file on the window.' $false
    $left.Controls.AddRange(@($snip, $clip, $talk, $att))
    $send = & $mkBtn '  Send  ' 'Send (Enter). Shift+Enter makes a new line.' $true
    $send.Dock = 'Right'; $send.AutoSize = $false; $send.Width = (& $px 84)
    $bar.Controls.Add($left); $bar.Controls.Add($send)

    $bottom.Controls.Add($inBox); $bottom.Controls.Add($bar); $bottom.Controls.Add($status)

    # slash-command menu, floats above the input box
    $menu = New-Object Windows.Forms.ListBox
    $menu.Visible = $false; $menu.BorderStyle = 'FixedSingle'; $menu.IntegralHeight = $false
    $menu.BackColor = $pal.input; $menu.ForeColor = $pal.text; $menu.Font = New-Object Drawing.Font('Segoe UI', 9.5)
    $menu.TabStop = $false
    $g.menu = $menu
    $g.menuItems = @()

    $form.Controls.Add($logWrap); $form.Controls.Add($bottom); $form.Controls.Add($head); $form.Controls.Add($menu)
    $menu.BringToFront()

    # ---- behaviour (self-contained script blocks: they only touch $global:SanGui) ----
    $g.Submit = {
        $g = $global:SanGui
        $t = $g.input.Text
        $g.input.Clear()
        $g.menu.Visible = $false
        $g.keyq.Enqueue('Enter')
        if ($g.prompting -or $t.Trim()) {
            $g.queue.Enqueue($t)
            if (-not $g.prompting -and $t.Trim()) {
                if ($g.hist.Count -eq 0 -or $g.hist[$g.hist.Count - 1] -ne $t) { [void]$g.hist.Add($t) }
            }
        }
        $g.histIdx = $g.hist.Count
    }
    $g.QueueCmd = {
        param([string]$cmd)
        $g = $global:SanGui
        $q = $g.input.Text.Trim()
        if ($q -and -not $g.prompting) { $cmd = $cmd + ' ' + $q; $g.input.Clear() }
        $g.queue.Enqueue($cmd)
        [void]$g.input.Focus()
    }
    $g.UpdateMenu = {
        $g = $global:SanGui
        $t = $g.input.Text
        if ($g.prompting -or -not $t.StartsWith('/') -or $t.Contains(' ') -or $t.Contains("`n")) { $g.menu.Visible = $false; return }
        $hits = @($g.cmds | Where-Object { $_.name.StartsWith($t, [StringComparison]::OrdinalIgnoreCase) })
        if ($hits.Count -eq 0) { $g.menu.Visible = $false; return }
        $g.menuItems = $hits
        $g.menu.BeginUpdate(); $g.menu.Items.Clear()
        foreach ($c in $hits) { [void]$g.menu.Items.Add(('{0}   -   {1}' -f $c.usage, $c.desc)) }
        $g.menu.EndUpdate()
        $g.menu.SelectedIndex = 0
        $rows = [Math]::Min(8, $hits.Count)
        $h = $rows * $g.menu.ItemHeight + 4
        $w = $g.bottom.Width - [int](28 * $g.scale)
        $g.menu.SetBounds([int](14 * $g.scale), $g.bottom.Top - $h, $w, $h)
        $g.menu.Visible = $true; $g.menu.BringToFront()
    }
    $g.AcceptMenu = {
        param([bool]$send)
        $g = $global:SanGui
        $i = $g.menu.SelectedIndex
        if ($i -lt 0 -or $i -ge $g.menuItems.Count) { return }
        $c = $g.menuItems[$i]
        $g.menu.Visible = $false
        if ($send -and $c.args -eq '') { $g.input.Text = $c.name; & $g.Submit; return }
        $g.input.Text = $c.name + ' '
        $g.input.SelectionStart = $g.input.TextLength
    }

    $input.add_TextChanged({ & $global:SanGui.UpdateMenu })
    $input.add_KeyDown({
        param($s, $e)
        $g = $global:SanGui
        $k = $e.KeyCode
        if ($g.menu.Visible) {
            if ($k -eq 'Up')   { if ($g.menu.SelectedIndex -gt 0) { $g.menu.SelectedIndex-- }; $e.SuppressKeyPress = $true; return }
            if ($k -eq 'Down') { if ($g.menu.SelectedIndex -lt $g.menu.Items.Count - 1) { $g.menu.SelectedIndex++ }; $e.SuppressKeyPress = $true; return }
            if ($k -eq 'Tab')  { & $g.AcceptMenu $false; $e.SuppressKeyPress = $true; return }
            if ($k -eq 'Return' -and -not $e.Shift) { & $g.AcceptMenu $true; $e.SuppressKeyPress = $true; return }
            if ($k -eq 'Escape') { $g.menu.Visible = $false; $e.SuppressKeyPress = $true; return }
        }
        if ($k -eq 'Return' -and -not $e.Shift) { $e.SuppressKeyPress = $true; & $g.Submit; return }
        if ($k -eq 'Return' -and $e.Shift -and -not $g.input.Multiline) { $e.SuppressKeyPress = $true; return }
        if ($k -eq 'Escape') { $g.keyq.Enqueue('Escape'); $e.SuppressKeyPress = $true; return }
        if (($k -eq 'Up' -or $k -eq 'Down') -and -not $g.prompting -and -not $g.input.Text.Contains("`n") -and $g.hist.Count -gt 0) {
            if ($k -eq 'Up') { $g.histIdx = [Math]::Max(0, $g.histIdx - 1) } else { $g.histIdx = [Math]::Min($g.hist.Count, $g.histIdx + 1) }
            $g.input.Text = if ($g.histIdx -lt $g.hist.Count) { $g.hist[$g.histIdx] } else { '' }
            $g.input.SelectionStart = $g.input.TextLength
            $e.SuppressKeyPress = $true
        }
    })
    $menu.add_Click({ & $global:SanGui.AcceptMenu $true; $global:SanGui.input.Focus() })

    $send.add_Click({ & $global:SanGui.Submit; $global:SanGui.input.Focus() })
    $snip.add_Click({ & $global:SanGui.QueueCmd '/snip' })
    $clip.add_Click({ & $global:SanGui.QueueCmd '/clip' })
    $talk.add_Click({
        $g = $global:SanGui
        # recording right now (San is polling for keys): this click means "send it"
        if (([datetime]::UtcNow - $g.lastKeyPoll).TotalMilliseconds -lt 600) { $g.keyq.Enqueue('Enter') }
        else { & $g.QueueCmd '/talk' }
    })
    $att.add_Click({
        $d = New-Object Windows.Forms.OpenFileDialog
        $d.Title = 'Pick a file for San'
        if ($d.ShowDialog($global:SanGui.form) -eq 'OK') { & $global:SanGui.QueueCmd ('/grab "{0}"' -f $d.FileName) }
        $d.Dispose()
    })
    $form.add_DragEnter({ param($s, $e) if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = 'Copy' } })
    $form.add_DragDrop({
        param($s, $e)
        $files = @($e.Data.GetData([Windows.Forms.DataFormats]::FileDrop))
        if ($files.Count -gt 0) { & $global:SanGui.QueueCmd ('/grab "{0}"' -f $files[0]) }
    })
    $form.add_Resize({ $global:SanGui.menu.Visible = $false })
    $form.add_FormClosing({
        param($s, $e)
        $g = $global:SanGui
        if ($g.reallyClose) { return }
        # say goodbye properly (sync, save, clear the clipboard), then close for real
        $e.Cancel = $true
        $g.closeAsked = $true
        $g.keyq.Enqueue('Escape')
    })
    $form.add_Shown({ $global:SanGui.input.Focus() })

    if ($g.startMax) { $form.WindowState = 'Maximized' }
    $form.Show()
    if ($dark) {
        try { $one = 1; [void][San.Native]::DwmSetWindowAttribute($form.Handle, 20, [ref]$one, 4) } catch {}
    }
    $form.Activate()
    [Windows.Forms.Application]::DoEvents()
}

function Close-SanGui {
    $g = $global:SanGui
    if (-not $g -or -not $g.form) { return }
    try {
        $f = $g.form
        $max = ($f.WindowState -eq 'Maximized')
        $b = if ($f.WindowState -eq 'Normal') { $f.Bounds } else { $f.RestoreBounds }
        $json = @{ x = $b.X; y = $b.Y; w = $b.Width; h = $b.Height; max = $max } | ConvertTo-Json -Compress
        [IO.File]::WriteAllText((Get-SanGuiGeometryPath), $json, $Utf8NoBom)
    } catch {}
    $g.reallyClose = $true
    try { $g.form.Close(); $g.form.Dispose() } catch {}
    $global:SanGui = $null
}

function Set-SanGuiStatus([string]$text) {
    $g = $global:SanGui
    if (-not $text) { $text = 'Enter sends  |  Shift+Enter new line  |  / for commands  |  drop a file to ask about it' }
    if ($g.status.Text -ne $text) { $g.status.Text = $text }
}

function Update-SanGuiHeader {
    $g = $global:SanGui
    $facts = if ($cfg.memory) { (Get-MemoryFacts).Count } else { 0 }
    $parts = @([string]$cfg.model)
    if (Test-SanFastModel $cfg) { $parts += ('{0} mode' -f (Get-SanMode $cfg)) }
    $left = Get-SanLeft ([string]$cfg.model)
    if ($null -ne $left) { $parts += "$left left today" }
    $mem = if ($cfg.memory) { "remembers $facts facts" } else { 'memory off' }
    $tools = if ($cfg.tools) { 'tools on' } else { 'tools off' }
    $g.title.Text = [string]$cfg.bot_name
    $g.sub.Text = ('online  |  {0}  |  {1}  |  {2}  |  v{3}' -f ($parts -join ', '), $mem, $tools, (Get-SanVersion))
    $g.title.ForeColor = Get-SanGuiColor $BotColor
}

# ---------- writing into the transcript ----------
function Add-SanGuiText([string]$text, $color, $font) {
    if ($text.Length -eq 0) { return }
    $log = $global:SanGui.log
    $log.SelectionStart = $log.TextLength
    $log.SelectionLength = 0
    $log.SelectionColor = $color
    $log.SelectionFont = $font
    $log.AppendText($text)
}

function Write-Host {
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments = $true)] $Object,
        [switch]$NoNewline, $ForegroundColor, $BackgroundColor, $Separator = ' '
    )
    $g = $global:SanGui
    if (-not $g) { Microsoft.PowerShell.Utility\Write-Host @PSBoundParameters; return }
    $text = (@($Object) | ForEach-Object { [string]$_ }) -join $Separator
    $log = $g.log
    if ($text.StartsWith("`r")) {
        # rewrite the current line (spinners, the recording timer)
        if ($log.TextLength -gt $g.lineStart) {
            $log.Select($g.lineStart, $log.TextLength - $g.lineStart)
            $log.ReadOnly = $false; $log.SelectedText = ''; $log.ReadOnly = $true
        }
        $text = $text.TrimStart("`r")
        $cut = $text.LastIndexOf("`r")
        if ($cut -ge 0) { $text = $text.Substring($cut + 1) }
        if ($text.Trim() -eq '') { $text = '' }
    }
    if ($log.TextLength -eq $g.lineStart -and $text.StartsWith('  ')) { $text = $text.Substring(2) }   # the console indent
    $color = Get-SanGuiColor $ForegroundColor
    # tables (/top, /usage, /help...) line up only in a fixed-width font
    $font = if ($text.Trim() -match '\S {2,}\S') { $g.fontMono } else { $g.fontText }
    Add-SanGuiText $text $color $font
    if (-not $NoNewline) { $log.AppendText("`n"); $g.lineStart = $log.TextLength }
    $log.ScrollToCaret()
}

function Clear-Host {
    $g = $global:SanGui
    if (-not $g) { return }
    $g.log.Clear(); $g.lineStart = 0
}

function Start-Sleep {
    param([Parameter(Position = 0)][double]$Seconds, [int]$Milliseconds)
    $ms = if ($PSBoundParameters.ContainsKey('Milliseconds')) { $Milliseconds } else { [int]($Seconds * 1000) }
    $end = [datetime]::UtcNow.AddMilliseconds($ms)
    do {
        [Windows.Forms.Application]::DoEvents()
        $left = ($end - [datetime]::UtcNow).TotalMilliseconds
        if ($left -gt 0) { [Threading.Thread]::Sleep([int][Math]::Min(15, $left)) }
    } while ($left -gt 0)
}

function Get-ConsoleWidth { return 100000 }   # the window wraps; San never hard-wraps here
function Test-KeySkip { return $false }
function Show-Intro($cfg, [int]$factCount) { }

function Show-Banner($cfg, [int]$factCount) {
    Clear-Host
    Update-SanGuiHeader
}

function Show-Help {
    foreach ($c in $SanCommands) {
        Add-SanGuiText $c.usage (Get-SanGuiColor $UserColor) $global:SanGui.fontText
        Write-Host ('   ' + $c.desc) -ForegroundColor DarkGray
    }
    Write-Dim 'tip: type / for a live menu of these'
}

function Show-Spinner([string]$label) {
    $dots = '.' * (1 + ([int]($script:SpinFrame / 3) % 3))
    $script:SpinFrame++
    Set-SanGuiStatus (('{0} is thinking{1}' -f $cfg.bot_name, $dots))
    [Windows.Forms.Application]::DoEvents()
}
function Clear-Spinner([string]$label) { Set-SanGuiStatus '' }

function Write-SanReplyHeader($cfg, [string]$model, [bool]$isFast) {
    $g = $global:SanGui
    Set-SanGuiStatus ''
    Add-SanGuiText ([string]$cfg.bot_name) (Get-SanGuiColor $BotColor) $g.fontBold
    if ($cfg.show_model) {
        $tag = if ($isFast) { ', fast' } elseif ($model -ne $cfg.model) { ', backup' } else { '' }
        Add-SanGuiText ('   {0}{1}' -f $model, $tag) $g.pal.muted $g.fontSmall
    } elseif ($isFast) { Add-SanGuiText '   fast' $g.pal.muted $g.fontSmall }
    $g.log.AppendText("`n"); $g.lineStart = $g.log.TextLength
}

# replies are normal text color; the name above them carries the theme color
function Start-Stream([ConsoleColor]$color, [int]$typingMs) {
    $script:SW = @{
        color = [ConsoleColor]::White; typing = $typingMs; width = 100000; indent = '  '
        col = 0; pending = ''; space = $false; lineStart = $true
    }
}

# ---------- reading from the window ----------
function Wait-SanGuiLine([string]$hint, [switch]$Secret) {
    $g = $global:SanGui
    $g.queue.Clear()
    $g.prompting = $true
    if ($Secret) {
        $g.secret = $true
        $g.input.Multiline = $false; $g.input.UseSystemPasswordChar = $true
    }
    Set-SanGuiStatus $hint
    [void]$g.input.Focus()
    try {
        while ($g.queue.Count -eq 0) {
            if ($g.closeAsked) { return $null }
            Start-Sleep -Milliseconds 50
        }
        return [string]$g.queue.Dequeue()
    } finally {
        $g.prompting = $false
        if ($Secret) { $g.secret = $false; $g.input.UseSystemPasswordChar = $false; $g.input.Multiline = $true; $g.input.Clear() }
        Set-SanGuiStatus ''
    }
}

function Read-SanLine {
    $a = Wait-SanGuiLine 'San is asking: type your answer and press Enter'
    Write-Host ([string]$a) -ForegroundColor $UserColor
    return $a
}

function Read-Host {
    param([Parameter(Position = 0)] $Prompt, [switch]$AsSecureString)
    $p = ([string]$Prompt).TrimEnd()
    if ($p) { Write-Host -NoNewline ($p + ': ') -ForegroundColor Yellow }
    if ($AsSecureString) {
        $a = Wait-SanGuiLine 'Type it and press Enter (hidden)' -Secret
        Write-Host $(if ($a) { '********' } else { '' }) -ForegroundColor DarkGray
        $ss = New-Object System.Security.SecureString
        foreach ($ch in ([string]$a).ToCharArray()) { $ss.AppendChar($ch) }
        $ss.MakeReadOnly()
        return $ss
    }
    $a = Wait-SanGuiLine 'San is asking: type your answer and press Enter'
    Write-Host ([string]$a) -ForegroundColor $UserColor
    return [string]$a
}

function Confirm-San([string]$question) {
    Write-Host -NoNewline ('  ' + $question + ' [y/N] ') -ForegroundColor Yellow
    $a = Wait-SanGuiLine ('{0}  -  type y and Enter for yes, just Enter for no' -f $question)
    $yes = ($null -ne $a -and $a.Trim() -match '^(y|yes)$')
    Write-Host $(if ($yes) { 'yes' } else { 'no' }) -ForegroundColor $UserColor
    return $yes
}

function Read-SanKeyNow {
    $g = $global:SanGui
    $g.lastKeyPoll = [datetime]::UtcNow
    [Windows.Forms.Application]::DoEvents()
    if ($g.closeAsked) { return 'Escape' }
    if ($g.keyq.Count -gt 0) { return [string]$g.keyq.Dequeue() }
    return $null
}

function Select-SanOption([string]$title, $items, [int]$current = 0) {
    $items = @($items)
    if ($items.Count -eq 0) { return -1 }
    $g = $global:SanGui
    $pal = $g.pal
    $d = New-Object Windows.Forms.Form
    $d.Text = $title; $d.StartPosition = 'CenterParent'; $d.FormBorderStyle = 'FixedDialog'
    $d.MinimizeBox = $false; $d.MaximizeBox = $false; $d.ShowInTaskbar = $false
    $d.BackColor = $pal.panel; $d.ForeColor = $pal.text; $d.Font = New-Object Drawing.Font('Segoe UI', 10)
    $d.ClientSize = New-Object Drawing.Size([int](440 * $g.scale), [int](360 * $g.scale))
    $d.Padding = New-Object Windows.Forms.Padding([int](12 * $g.scale))
    $d.KeyPreview = $true
    $filter = New-Object Windows.Forms.TextBox
    $filter.Dock = 'Top'; $filter.BorderStyle = 'FixedSingle'; $filter.BackColor = $pal.input; $filter.ForeColor = $pal.text
    $list = New-Object Windows.Forms.ListBox
    $list.Dock = 'Fill'; $list.BorderStyle = 'None'; $list.BackColor = $pal.input; $list.ForeColor = $pal.text
    $list.IntegralHeight = $false
    $hint = New-Object Windows.Forms.Label
    $hint.Dock = 'Bottom'; $hint.Height = [int](24 * $g.scale); $hint.ForeColor = $pal.muted
    $hint.Text = 'type to filter  |  Enter or double-click picks  |  Esc cancels'; $hint.TextAlign = 'MiddleLeft'
    $gap = New-Object Windows.Forms.Panel; $gap.Dock = 'Top'; $gap.Height = [int](8 * $g.scale)
    $btns = New-Object Windows.Forms.FlowLayoutPanel
    $btns.Dock = 'Bottom'; $btns.FlowDirection = 'RightToLeft'; $btns.Height = [int](40 * $g.scale)
    $btns.Padding = New-Object Windows.Forms.Padding(0, [int](8 * $g.scale), 0, 0)
    $pickBtn = New-Object Windows.Forms.Button
    $pickBtn.Text = 'Pick'; $pickBtn.FlatStyle = 'Flat'; $pickBtn.FlatAppearance.BorderSize = 0
    $pickBtn.BackColor = $pal.accent; $pickBtn.ForeColor = $pal.accentText; $pickBtn.Width = [int](84 * $g.scale); $pickBtn.Height = [int](28 * $g.scale)
    $cancelBtn = New-Object Windows.Forms.Button
    $cancelBtn.Text = 'Cancel'; $cancelBtn.FlatStyle = 'Flat'; $cancelBtn.FlatAppearance.BorderColor = $pal.muted
    $cancelBtn.BackColor = $pal.panel; $cancelBtn.ForeColor = $pal.text; $cancelBtn.Width = [int](84 * $g.scale); $cancelBtn.Height = [int](28 * $g.scale)
    $btns.Controls.AddRange(@($pickBtn, $cancelBtn))
    $d.Controls.Add($list); $d.Controls.Add($gap); $d.Controls.Add($filter); $d.Controls.Add($hint); $d.Controls.Add($btns)

    $state = @{ map = @(); pick = -1 }
    $fill = {
        $q = $filter.Text.Trim()
        $list.BeginUpdate(); $list.Items.Clear(); $state.map = @()
        for ($i = 0; $i -lt $items.Count; $i++) {
            $line = ('{0}    {1}' -f $items[$i].label, $items[$i].note).TrimEnd()
            if ($q -and $line.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            [void]$list.Items.Add($line); $state.map += $i
        }
        $list.EndUpdate()
        if ($list.Items.Count -gt 0) {
            $at = [array]::IndexOf([int[]]$state.map, $current)
            $list.SelectedIndex = if ($at -ge 0) { $at } else { 0 }
        }
    }.GetNewClosure()
    & $fill
    $done = {
        if ($list.SelectedIndex -ge 0) { $state.pick = $state.map[$list.SelectedIndex] }
        $d.Close()
    }.GetNewClosure()
    $filter.add_TextChanged($fill)
    $list.add_DoubleClick($done)
    $pickBtn.add_Click($done)
    $cancelBtn.add_Click({ $d.Close() }.GetNewClosure())
    $d.add_KeyDown({
        param($s, $e)
        if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; & $done }
        elseif ($e.KeyCode -eq 'Escape') { $e.SuppressKeyPress = $true; $d.Close() }
        elseif ($e.KeyCode -eq 'Down' -and $list.SelectedIndex -lt $list.Items.Count - 1) { $list.SelectedIndex++; $e.SuppressKeyPress = $true }
        elseif ($e.KeyCode -eq 'Up' -and $list.SelectedIndex -gt 0) { $list.SelectedIndex--; $e.SuppressKeyPress = $true }
    }.GetNewClosure())
    $d.add_Shown({ $filter.Focus() }.GetNewClosure())
    [void]$d.ShowDialog($g.form)
    $d.Dispose()
    if ($state.pick -ge 0) { Write-Dim ('{0}: {1}' -f $title, $items[$state.pick].label) }
    return $state.pick
}

# The chat prompt: wait for a message, keep an eye on the drive, reminders and new code meanwhile.
function Read-SanInput([string]$prompt, $color) {
    $g = $global:SanGui
    try { Update-SanGuiHeader } catch {}
    Update-SanRateBar
    Set-SanGuiStatus ''
    $tick = 0
    while ($true) {
        if ($g.closeAsked) { return $null }
        if ($g.queue.Count -gt 0) { break }
        if ($script:IdleCheckFn -and ($tick % 10) -eq 0) {
            $sig = & $script:IdleCheckFn
            if ($sig -and ($sig -eq $script:SanUnplugged -or $g.input.TextLength -eq 0)) { return $sig }
        }
        $tick++
        Start-Sleep -Milliseconds 100
    }
    $msg = [string]$g.queue.Dequeue()
    $g.keyq.Clear()
    if ($g.rate) { $g.rate.Visible = $false }   # a rating click while San answers would land on the wrong reply
    if ($script:Synth) { Stop-SanSpeech }   # a new message cuts San off mid-sentence
    $t = $msg.Trim()
    if ($t.StartsWith('/fix ')) {
        $one = ($t -replace '\s+', ' ')
        Write-Host ('> ' + $(if ($one.Length -gt 70) { $one.Substring(0, 67) + '...' } else { $one })) -ForegroundColor DarkGray
    } elseif ($t.StartsWith('/')) {
        Write-Host ('> ' + $t) -ForegroundColor DarkGray
    } elseif ($t) {
        $name = ($prompt -replace '\s*>\s*$', '').Trim()
        if (-not $name) { $name = 'You' }
        Add-SanGuiText $name (Get-SanGuiColor $UserColor) $g.fontBold
        $g.log.AppendText("`n")
        Add-SanGuiText $t $g.pal.text $g.fontText
        $g.log.AppendText("`n"); $g.lineStart = $g.log.TextLength
        $g.log.ScrollToCaret()
        Set-SanGuiStatus ('{0} is thinking.' -f $cfg.bot_name)
    }
    return $msg
}

# ---------- rating replies for your dataset: Good / Bad / Fix it under San's newest reply ----------
function New-SanGuiButton([string]$text, [string]$tip, [bool]$main) {
    $g = $global:SanGui; $p = $g.pal
    $b = New-Object Windows.Forms.Button
    $b.Text = $text; $b.FlatStyle = 'Flat'; $b.AutoSize = $true
    $b.Height = [int](28 * $g.scale)
    $b.Font = New-Object Drawing.Font('Segoe UI', 9)
    $b.Cursor = [Windows.Forms.Cursors]::Hand; $b.TabStop = $false
    if ($main) { $b.BackColor = $p.accent; $b.ForeColor = $p.accentText; $b.FlatAppearance.BorderSize = 0 }
    else { $b.BackColor = $p.panel; $b.ForeColor = $p.text; $b.FlatAppearance.BorderColor = $p.muted; $b.FlatAppearance.BorderSize = 1 }
    $b.Margin = New-Object Windows.Forms.Padding(0, 0, [int](6 * $g.scale), 0)
    if ($tip) { $g.tips.SetToolTip($b, $tip) }
    return $b
}

# Added to the window once (also to a window opened by older San code, after a reload).
function Add-SanGuiExtras {
    $g = $global:SanGui
    $s = $g.scale
    if (-not $g.rate) {
        $rate = New-Object Windows.Forms.Panel
        $rate.Dock = 'Bottom'; $rate.Height = [int](38 * $s); $rate.BackColor = $g.pal.bg; $rate.Visible = $false
        $rate.Padding = New-Object Windows.Forms.Padding([int](18 * $s), [int](4 * $s), [int](14 * $s), [int](4 * $s))
        $flow = New-Object Windows.Forms.FlowLayoutPanel
        $flow.Dock = 'Fill'; $flow.WrapContents = $false
        $lbl = New-Object Windows.Forms.Label
        $lbl.Text = 'Rate this reply:'; $lbl.AutoSize = $true; $lbl.ForeColor = $g.pal.muted
        $lbl.Font = New-Object Drawing.Font('Segoe UI', 9)
        $lbl.Margin = New-Object Windows.Forms.Padding(0, [int](6 * $s), [int](8 * $s), 0)
        $good = New-SanGuiButton 'Good' 'San got it right (/good)' $false
        $bad  = New-SanGuiButton 'Bad' 'Wrong or off: kept out of your training data (/bad)' $false
        $fix  = New-SanGuiButton 'Fix it' 'Rewrite it the way you wanted: the best training data there is (/fix)' $false
        $why = New-Object Windows.Forms.Label
        $why.Text = 'builds your own training data'; $why.AutoSize = $true; $why.ForeColor = $g.pal.muted
        $why.Font = New-Object Drawing.Font('Segoe UI', 8)
        $why.Margin = New-Object Windows.Forms.Padding([int](6 * $s), [int](8 * $s), 0, 0)
        $flow.Controls.AddRange(@($lbl, $good, $bad, $fix, $why))
        $rate.Controls.Add($flow)
        $good.add_Click({ $g = $global:SanGui; $g.rate.Visible = $false; $g.queue.Enqueue('/good'); [void]$g.input.Focus() })
        $bad.add_Click({ $g = $global:SanGui; $g.rate.Visible = $false; $g.queue.Enqueue('/bad'); [void]$g.input.Focus() })
        $fix.add_Click({
            $g = $global:SanGui
            $t = & $g.FixDialog ([string]$g.lastReply)
            if ($t -and $t.Trim()) { $g.rate.Visible = $false; $g.queue.Enqueue('/fix ' + $t) }
            [void]$g.input.Focus()
        })
        # dock order: the transcript fills what is left, so the bar goes right behind it
        $form = $g.form
        $form.Controls.Add($rate)
        $form.Controls.SetChildIndex($rate, $form.Controls.GetChildIndex($g.log.Parent) + 1)
        $g.rate = $rate
    }
    if (-not $g.practiceBtn) {
        $left = $null
        foreach ($c in $g.bottom.Controls) { foreach ($cc in $c.Controls) { if ($cc -is [Windows.Forms.FlowLayoutPanel]) { $left = $cc } } }
        if ($left) {
            $pb = New-SanGuiButton 'Practice' 'A few questions in your topics: San answers, you rate or fix (/practice)' $false
            $pb.add_Click({ $g = $global:SanGui; if (-not $g.prompting) { $g.queue.Enqueue('/practice') }; [void]$g.input.Focus() })
            $left.Controls.Add($pb)
            $g.practiceBtn = $pb
        }
    }
    # (set every time, so a reload brings the newest version)
    $g.FixDialog = {
        param([string]$reply)
        $g = $global:SanGui; $pal = $g.pal; $s = $g.scale
        $d = New-Object Windows.Forms.Form
        $d.Text = 'Fix San''s reply'; $d.StartPosition = 'CenterParent'; $d.ShowInTaskbar = $false
        $d.MinimizeBox = $false; $d.MaximizeBox = $false; $d.KeyPreview = $true
        $d.BackColor = $pal.panel; $d.ForeColor = $pal.text; $d.Font = New-Object Drawing.Font('Segoe UI', 10)
        $d.ClientSize = New-Object Drawing.Size([int](580 * $s), [int](400 * $s))
        $d.MinimumSize = New-Object Drawing.Size([int](360 * $s), [int](260 * $s))
        $d.Padding = New-Object Windows.Forms.Padding([int](12 * $s))
        $hint = New-Object Windows.Forms.Label
        $hint.Dock = 'Top'; $hint.Height = [int](40 * $s); $hint.ForeColor = $pal.muted
        $hint.Text = 'Edit San''s reply into the one you wanted. Your version replaces it in your training data. Ctrl+Enter saves, Esc cancels.'
        $tb = New-Object Windows.Forms.TextBox
        $tb.Dock = 'Fill'; $tb.Multiline = $true; $tb.AcceptsReturn = $true; $tb.ScrollBars = 'Vertical'; $tb.WordWrap = $true
        $tb.BorderStyle = 'FixedSingle'; $tb.BackColor = $pal.input; $tb.ForeColor = $pal.text
        $tb.Font = New-Object Drawing.Font('Segoe UI', 10.5)
        $tb.Text = (([string]$reply) -replace "`r?`n", "`r`n")
        $btns = New-Object Windows.Forms.FlowLayoutPanel
        $btns.Dock = 'Bottom'; $btns.FlowDirection = 'RightToLeft'; $btns.Height = [int](42 * $s)
        $btns.Padding = New-Object Windows.Forms.Padding(0, [int](8 * $s), 0, 0)
        $save = New-Object Windows.Forms.Button
        $save.Text = 'Save my version'; $save.FlatStyle = 'Flat'; $save.FlatAppearance.BorderSize = 0; $save.AutoSize = $true
        $save.BackColor = $pal.accent; $save.ForeColor = $pal.accentText; $save.Height = [int](28 * $s)
        $cancel = New-Object Windows.Forms.Button
        $cancel.Text = 'Cancel'; $cancel.FlatStyle = 'Flat'; $cancel.FlatAppearance.BorderColor = $pal.muted; $cancel.AutoSize = $true
        $cancel.BackColor = $pal.panel; $cancel.ForeColor = $pal.text; $cancel.Height = [int](28 * $s)
        $btns.Controls.AddRange(@($save, $cancel))
        $d.Controls.Add($tb); $d.Controls.Add($hint); $d.Controls.Add($btns)
        $state = @{ text = $null }
        $ok = { $state.text = $tb.Text; $d.Close() }.GetNewClosure()
        $save.add_Click($ok)
        $cancel.add_Click({ $d.Close() }.GetNewClosure())
        $d.add_KeyDown({
            param($x, $e)
            if ($e.KeyCode -eq 'Return' -and $e.Control) { $e.SuppressKeyPress = $true; & $ok }
            elseif ($e.KeyCode -eq 'Escape') { $e.SuppressKeyPress = $true; $d.Close() }
        }.GetNewClosure())
        $d.add_Shown({ $tb.Focus(); $tb.SelectionStart = $tb.TextLength }.GetNewClosure())
        [void]$d.ShowDialog($g.form)
        $d.Dispose()
        return $state.text
    }
}

function Update-SanRateBar {
    $g = $global:SanGui
    if (-not $g -or -not $g.rate) { return }
    $show = [bool]($script:SanDatasetLast -and $script:SanDatasetRated -ne $script:SanDatasetLast -and (Test-SanDatasetOn $cfg))
    $g.lastReply = [string]$script:SanDatasetLastReply
    if ($g.rate.Visible -ne $show) { $g.rate.Visible = $show; $g.log.ScrollToCaret() }
}

function Read-SanFixText([string]$reply) {
    $t = & $global:SanGui.FixDialog $reply
    return ([string]$t).Trim()
}

# ---------- start (or pick up the window after a reload) ----------
if (-not $global:SanGui -or -not $global:SanGui.form -or $global:SanGui.form.IsDisposed) { New-SanGui }
Add-SanGuiExtras
$global:SanGui.cmds = $SanCommands
$global:SanGui.closeAsked = $false
Set-SanGuiStatus ''
Update-SanGuiHeader
