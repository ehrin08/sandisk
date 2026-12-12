# San Chat - line editor with a live slash-command menu, plus an arrow-key list picker.
# Falls back to plain ReadLine when input/output is redirected. ASCII only.

# Slash commands shown in the live menu and in /help.
# args: '' = none, 'opt' = optional argument, 'req' = needs an argument
$script:SanCommands = @(
    @{ name = '/help';    args = '';    usage = '/help';           desc = 'show all commands' },
    @{ name = '/retry';   args = '';    usage = '/retry';          desc = 'ask your last message again' },
    @{ name = '/undo';    args = '';    usage = '/undo';           desc = 'remove your last message and the reply' },
    @{ name = '/copy';    args = 'opt'; usage = '/copy [code]';    desc = 'copy the last reply (or just its code) to the clipboard' },
    @{ name = '/snip';    args = 'opt'; usage = '/snip [question]'; desc = 'drag a box on screen and ask about it' },
    @{ name = '/screen';  args = 'opt'; usage = '/screen [question]'; desc = 'ask about the whole screen' },
    @{ name = '/clip';    args = 'opt'; usage = '/clip [question]'; desc = 'ask about what you copied (text, image or file)' },
    @{ name = '/grab';    args = 'req'; usage = '/grab <file> [question]'; desc = 'ask about a file; /grab save <path> copies it to the drive' },
    @{ name = '/talk';    args = '';    usage = '/talk';           desc = 'say your message out loud (Enter sends)' },
    @{ name = '/voice';   args = 'opt'; usage = '/voice [on|off|list|name]'; desc = 'San reads replies aloud' },
    @{ name = '/sounds';  args = 'opt'; usage = '/sounds [on|off|test]'; desc = 'a chime on start and on every reply' },
    @{ name = '/model';   args = 'opt'; usage = '/model [name]';   desc = 'switch the Gemini model (brain); /model refresh reloads the list' },
    @{ name = '/auto';    args = '';    usage = '/auto';           desc = 'quick chat to the fast model, real work to the main one' },
    @{ name = '/fast';    args = '';    usage = '/fast';           desc = 'use the fast model for everything' },
    @{ name = '/smart';   args = '';    usage = '/smart';          desc = 'use the main model for everything' },
    @{ name = '/usage';   args = '';    usage = '/usage';          desc = 'requests and tokens used today, and what is left' },
    @{ name = '/cmd';     args = 'req'; usage = '/cmd <task>';     desc = 'get the command for a task, copied to clipboard' },
    @{ name = '/cleanup'; args = '';    usage = '/cleanup';        desc = 'free space on this PC (asks before each item)' },
    @{ name = '/wifi';    args = '';    usage = '/wifi';           desc = 'Wi-Fi signal, ping and download speed' },
    @{ name = '/top';     args = '';    usage = '/top';            desc = 'what is using the CPU and memory' },
    @{ name = '/theme';   args = '';    usage = '/theme';          desc = 'pick a color theme' },
    @{ name = '/today';   args = '';    usage = '/today';          desc = 'greeting with date, weather and your last note' },
    @{ name = '/city';    args = 'req'; usage = '/city <name>';    desc = 'set your city for the weather' },
    @{ name = '/clear';   args = '';    usage = '/clear';          desc = 'start a fresh conversation (memory is kept)' },
    @{ name = '/memory';  args = '';    usage = '/memory';         desc = 'show what San remembers about you' },
    @{ name = '/forget';  args = '';    usage = '/forget';         desc = 'wipe San''s memory' },
    @{ name = '/save';    args = '';    usage = '/save';           desc = 'save this chat to SanChat\history' },
    @{ name = '/export';  args = 'opt'; usage = '/export [md|html]'; desc = 'save this chat as a Markdown or web page file' },
    @{ name = '/history'; args = 'opt'; usage = '/history [find x|load n]'; desc = 'browse, search or bring back saved chats' },
    @{ name = '/good';    args = '';    usage = '/good';           desc = 'mark the last reply good (for your dataset)' },
    @{ name = '/bad';     args = '';    usage = '/bad';            desc = 'mark the last reply bad: kept out of exports' },
    @{ name = '/fix';     args = 'req'; usage = '/fix <better reply>'; desc = 'save the reply San should have given' },
    @{ name = '/dataset'; args = 'opt'; usage = '/dataset [on|off|export]'; desc = 'your training data: progress, pause, export' },
    @{ name = '/practice'; args = 'opt'; usage = '/practice [n|on|off]'; desc = 'daily practice: San answers questions in your topics, you rate or fix' },
    @{ name = '/outbox';  args = 'opt'; usage = '/outbox [send|clear]'; desc = 'messages waiting for the internet' },
    @{ name = '/sync';    args = 'opt'; usage = '/sync [setup|phone|off]'; desc = 'sync memory, notes, reminders and chat with San on your phone' },
    @{ name = '/key';     args = '';    usage = '/key';            desc = 'change your Gemini API key' },
    @{ name = '/lock';    args = 'opt'; usage = '/lock [off]';     desc = 'lock the API key with a passphrase' },
    @{ name = '/forgetpc'; args = '';   usage = '/forgetpc';       desc = 'make this PC ask for the passphrase again' },
    @{ name = '/update';  args = '';    usage = '/update';         desc = 'get the newest San from GitHub' },
    @{ name = '/reload';  args = '';    usage = '/reload';         desc = 'load new San code now (happens by itself after a deploy)' },
    @{ name = '/health';  args = '';    usage = '/health';         desc = 'drive space and speed test' },
    @{ name = '/whereabouts'; args = ''; usage = '/whereabouts';   desc = 'PCs this drive has been used on' },
    @{ name = '/pcname';  args = 'req'; usage = '/pcname <name>';  desc = 'name this PC so San greets it by name' },
    @{ name = '/pcnote';  args = 'opt'; usage = '/pcnote [text|clear]'; desc = 'notes about this PC, shown when you are back on it' },
    @{ name = '/reminders'; args = 'opt'; usage = '/reminders [cancel n]'; desc = 'your reminders (say "remind me at 5pm to ..." to add)' },
    @{ name = '/backup';  args = 'opt'; usage = '/backup [folder|auto]'; desc = 'encrypted backup; /backup auto weekly does it by itself' },
    @{ name = '/restore'; args = 'opt'; usage = '/restore [file]'; desc = 'bring back a backup (e.g. onto a new stick)' },
    @{ name = '/borrowed'; args = 'opt'; usage = '/borrowed [on|off]'; desc = 'mark this PC as borrowed: San leaves nothing behind' },
    @{ name = '/panic';   args = '';    usage = '/panic';          desc = 'wipe everything San put on this PC, then close' },
    @{ name = '/owner';   args = '';    usage = '/owner';          desc = 'set the lost-and-found card on the drive' },
    @{ name = '/exit';    args = '';    usage = '/exit';           desc = 'close the chat' }
)

$script:InputHistory = New-Object System.Collections.ArrayList
$script:PanelRows = 0                                   # blank rows reserved under the anchor row
$script:ReadKeyFn      = { [Console]::ReadKey($true) }  # swappable for tests
$script:KeyAvailableFn = { [Console]::KeyAvailable }
$script:IdleCheckFn    = $null   # run ~once a second while waiting for a key; a returned signal string ends the read

function Test-InteractiveConsole {
    try { return (-not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) } catch { return $false }
}

function Get-ViewWidth {
    try { return [Math]::Max(20, [Math]::Min([Console]::BufferWidth, [Console]::WindowWidth)) } catch { return 80 }
}

function Set-CursorShown([bool]$on) { try { [Console]::CursorVisible = $on } catch {} }

# Make sure rows up to $lastRow exist; scrolls the buffer if needed. Returns how many rows it scrolled.
function Request-Rows([int]$lastRow) {
    $bh = [Console]::BufferHeight
    if ($lastRow -lt $bh) { return 0 }
    $k = $lastRow - $bh + 1
    [Console]::SetCursorPosition(0, $bh - 1)
    [Console]::Write("`n" * $k)
    return $k
}

# Draw $lines under row $anchorTop (caret is restored by the caller). Each line: @{ text; fg; bg }.
# Returns how many rows the screen scrolled to make room.
function Show-Panel([int]$anchorTop, $lines) {
    $lines = @($lines)
    $w = Get-ViewWidth
    $scrolled = 0
    if ($lines.Count -gt $script:PanelRows) {
        $scrolled = Request-Rows ($anchorTop + $lines.Count)
        $anchorTop -= $scrolled
        $script:PanelRows = $lines.Count
    }
    $fg0 = [Console]::ForegroundColor; $bg0 = [Console]::BackgroundColor
    for ($i = 0; $i -lt $script:PanelRows; $i++) {
        [Console]::SetCursorPosition(0, $anchorTop + 1 + $i)
        if ($i -lt $lines.Count) {
            $l = $lines[$i]
            $t = [string]$l.text
            if ($t.Length -gt $w - 1) { $t = $t.Substring(0, $w - 4) + '...' }
            if ($l.bg) { $t = $t.PadRight($w - 1); [Console]::BackgroundColor = $l.bg }
            if ($l.fg) { [Console]::ForegroundColor = $l.fg }
            [Console]::Write($t)
            [Console]::ForegroundColor = $fg0; [Console]::BackgroundColor = $bg0
            if ($t.Length -lt $w - 1) { [Console]::Write(' ' * ($w - 1 - $t.Length)) }
        } else {
            [Console]::Write(' ' * ($w - 1))
        }
    }
    return $scrolled
}

function Hide-Panel([int]$anchorTop) {
    if ($script:PanelRows -gt 0) { [void](Show-Panel $anchorTop @()); $script:PanelRows = 0 }
}

function Get-CommandMatches([string]$text) {
    if (-not $text.StartsWith('/') -or $text.Contains(' ')) { return ,@() }
    $q = $text.Substring(1).ToLower()
    $starts = @($SanCommands | Where-Object { $_.name.Substring(1).StartsWith($q) })
    # also match inside names, and descriptions once a few letters are typed ("/mod", "/clip")
    $inside = @($SanCommands | Where-Object {
        -not $_.name.Substring(1).StartsWith($q) -and ($_.name.Contains($q) -or ($q.Length -ge 3 -and $_.desc.Contains($q)))
    })
    return ,@($starts + $inside)
}

# Read one line. Typing "/" opens a live command menu under the input.
function Read-SanInput([string]$prompt, [ConsoleColor]$color) {
    Write-Host -NoNewline $prompt -ForegroundColor $color
    if (-not (Test-InteractiveConsole)) { return [Console]::In.ReadLine() }

    $sb = New-Object System.Text.StringBuilder
    $caret = 0
    $startLeft = [Console]::CursorLeft
    $startTop = [Console]::CursorTop
    $lastLen = 0
    $sel = 0
    $menuClosed = $false
    $menuOpen = $false
    $cmds = @()
    $histIdx = $script:InputHistory.Count
    $draft = ''
    $script:PanelRows = 0
    $anchorTop = $startTop

    while ($true) {
        if ($script:IdleCheckFn) {
            $tick = 0
            while (-not (& $script:KeyAvailableFn)) {
                if (($tick++ % 10) -eq 0) {
                    $sig = & $script:IdleCheckFn
                    # unplugged: stop now; anything else (a reminder): only when nothing is typed yet
                    if ($sig -and ($sig -eq $script:SanUnplugged -or $sb.Length -eq 0)) {
                        Hide-Panel $anchorTop; Set-CursorShown $true; Write-Host ''
                        return $sig
                    }
                }
                Start-Sleep -Milliseconds 100
            }
        }
        $k = & $script:ReadKeyFn
        if ($script:Synth) { Stop-SanSpeech }   # typing cuts San off mid-sentence
        $key = $k.Key
        $ch = $k.KeyChar
        $ctrl = [bool]($k.Modifiers -band [ConsoleModifiers]::Control)
        $text = $sb.ToString()
        $before = $text
        $submit = $false
        $fromHistory = $false

        if ($key -eq [ConsoleKey]::Enter) {
            if ($menuOpen -and $cmds.Count -gt 0 -and $text -ne $cmds[$sel].name) {
                $c = $cmds[$sel]
                $new = if ($c.args -eq 'req') { $c.name + ' ' } else { $c.name }
                [void]$sb.Clear().Append($new); $caret = $new.Length
                if ($c.args -ne 'req') { $submit = $true }
            } else { $submit = $true }
        }
        elseif ($key -eq [ConsoleKey]::Tab) {
            if ($menuOpen -and $cmds.Count -gt 0) {
                $c = $cmds[$sel]
                $new = if ($c.args) { $c.name + ' ' } else { $c.name }
                [void]$sb.Clear().Append($new); $caret = $new.Length
            }
        }
        elseif ($key -eq [ConsoleKey]::Escape) {
            if ($menuOpen) { $menuClosed = $true } else { [void]$sb.Clear(); $caret = 0 }
        }
        elseif ($key -eq [ConsoleKey]::UpArrow -or $key -eq [ConsoleKey]::DownArrow) {
            $up = ($key -eq [ConsoleKey]::UpArrow)
            if ($menuOpen -and $cmds.Count -gt 0) {
                $sel = if ($up) { ($sel - 1 + $cmds.Count) % $cmds.Count } else { ($sel + 1) % $cmds.Count }
            } elseif ($up -and $histIdx -gt 0) {
                if ($histIdx -eq $script:InputHistory.Count) { $draft = $text }
                $histIdx--
                [void]$sb.Clear().Append($script:InputHistory[$histIdx]); $caret = $sb.Length
                $fromHistory = $true
            } elseif (-not $up -and $histIdx -lt $script:InputHistory.Count) {
                $histIdx++
                $new = if ($histIdx -eq $script:InputHistory.Count) { $draft } else { $script:InputHistory[$histIdx] }
                [void]$sb.Clear().Append($new); $caret = $sb.Length
                $fromHistory = $true
            }
        }
        elseif ($key -eq [ConsoleKey]::LeftArrow)  { if ($caret -gt 0) { $caret-- } }
        elseif ($key -eq [ConsoleKey]::RightArrow) { if ($caret -lt $sb.Length) { $caret++ } }
        elseif ($key -eq [ConsoleKey]::Home)       { $caret = 0 }
        elseif ($key -eq [ConsoleKey]::End)        { $caret = $sb.Length }
        elseif ($key -eq [ConsoleKey]::Backspace)  { if ($caret -gt 0) { [void]$sb.Remove($caret - 1, 1); $caret-- } }
        elseif ($key -eq [ConsoleKey]::Delete)     { if ($caret -lt $sb.Length) { [void]$sb.Remove($caret, 1) } }
        elseif ($ch -and [int]$ch -ge 32 -and -not $ctrl) { [void]$sb.Insert($caret, [string]$ch); $caret++ }

        $text = $sb.ToString()
        # a recalled history line keeps the menu shut so Up/Down keep walking history
        if ($fromHistory) { $menuClosed = $true; $sel = 0 }
        elseif ($text -ne $before) { $menuClosed = $false; $sel = 0 }
        $cmds = Get-CommandMatches $text
        $menuOpen = $text.StartsWith('/') -and -not $text.Contains(' ') -and -not $menuClosed
        if ($sel -ge $cmds.Count) { $sel = 0 }

        if (-not $submit -and (& $script:KeyAvailableFn)) { continue }   # pasting: draw once at the end

        # ---- draw the input ----
        $w = Get-ViewWidth
        Set-CursorShown $false
        if ($submit -or -not $menuOpen) { Hide-Panel $anchorTop }   # clear the menu before the input can grow into it
        $len = [Math]::Max($text.Length, $lastLen)
        $startTop -= (Request-Rows ($startTop + [Math]::Floor(($startLeft + $len + 1) / $w)))
        [Console]::SetCursorPosition($startLeft, $startTop)
        [Console]::Write($text + (' ' * [Math]::Max(0, $lastLen - $text.Length)))
        $lastLen = $text.Length
        $anchorTop = $startTop + [Math]::Floor(($startLeft + $text.Length) / $w)

        if ($submit) {
            $end = $startLeft + $text.Length
            [Console]::SetCursorPosition($end % $w, $startTop + [Math]::Floor($end / $w))
            Set-CursorShown $true
            Write-Host ''
            if ($text.Trim() -and ($script:InputHistory.Count -eq 0 -or $script:InputHistory[$script:InputHistory.Count - 1] -ne $text)) {
                [void]$script:InputHistory.Add($text)
            }
            return $text
        }

        # ---- draw the command menu ----
        if ($menuOpen) {
            $lines = New-Object System.Collections.ArrayList
            $more = ''
            if ($cmds.Count -eq 0) {
                [void]$lines.Add(@{ text = '  no matching command'; fg = 'DarkGray' })
            } else {
                # a 9-row window that scrolls with the selection
                $win = 9
                $first = [Math]::Max(0, [Math]::Min($sel - $win + 1, $cmds.Count - $win))
                if ($sel -lt $win) { $first = 0 }
                $last = [Math]::Min($cmds.Count, $first + $win)
                for ($i = $first; $i -lt $last; $i++) {
                    $c = $cmds[$i]
                    $row = '  ' + $c.usage.PadRight(19) + $c.desc
                    if ($i -eq $sel) { [void]$lines.Add(@{ text = $row; fg = 'White'; bg = 'DarkCyan' }) }
                    else { [void]$lines.Add(@{ text = $row; fg = 'Gray' }) }
                }
                $hidden = $cmds.Count - ($last - $first)
                if ($hidden -gt 0) { $more = '   ({0} more: arrows or keep typing)' -f $hidden }
            }
            [void]$lines.Add(@{ text = ('  up/down choose   tab complete   enter run   esc close' + $more); fg = 'DarkGray' })
            $scrolled = Show-Panel $anchorTop $lines
            $startTop -= $scrolled
            $anchorTop -= $scrolled
        }

        $pos = $startLeft + $caret
        [Console]::SetCursorPosition($pos % $w, $startTop + [Math]::Floor($pos / $w))
        Set-CursorShown $true
    }
}

# Arrow-key list picker. $items: @{ label; note }. Returns the chosen index, or -1 if cancelled.
function Select-SanOption([string]$title, $items, [int]$current = 0) {
    $items = @($items)
    if ($items.Count -eq 0) { return -1 }
    if (-not (Test-InteractiveConsole)) {
        Write-Host ('  ' + $title) -ForegroundColor DarkGray
        for ($i = 0; $i -lt $items.Count; $i++) { Write-Host ('  {0,2}. {1}  {2}' -f ($i + 1), $items[$i].label, $items[$i].note) }
        Write-Host -NoNewline '  number (Enter to cancel): '
        $a = Read-SanLine
        $n = 0
        if ([int]::TryParse([string]$a, [ref]$n) -and $n -ge 1 -and $n -le $items.Count) { return $n - 1 }
        return -1
    }

    $labelW = ($items | ForEach-Object { ([string]$_.label).Length } | Measure-Object -Maximum).Maximum + 2
    $max = 10
    $query = ''
    $sel = [Math]::Min([Math]::Max(0, $current), $items.Count - 1)
    $offset = 0
    $script:PanelRows = 0
    Write-Host -NoNewline ('  ' + $title + ' > ') -ForegroundColor DarkGray
    $qLeft = [Console]::CursorLeft
    $anchor = [Console]::CursorTop
    $result = -1
    $lastQ = 0

    while ($true) {
        $pattern = '*' + [Management.Automation.WildcardPattern]::Escape($query) + '*'
        $filtered = @(for ($i = 0; $i -lt $items.Count; $i++) {
            if (-not $query -or ([string]$items[$i].label + ' ' + [string]$items[$i].note) -like $pattern) { $i }
        })
        if ($sel -ge $filtered.Count) { $sel = [Math]::Max(0, $filtered.Count - 1) }
        if ($sel -lt $offset) { $offset = $sel }
        if ($sel -ge $offset + $max) { $offset = $sel - $max + 1 }

        $lines = New-Object System.Collections.ArrayList
        if ($filtered.Count -eq 0) { [void]$lines.Add(@{ text = '    nothing matches'; fg = 'DarkGray' }) }
        if ($offset -gt 0) { [void]$lines.Add(@{ text = "    ... $offset more above"; fg = 'DarkGray' }) }
        $last = [Math]::Min($filtered.Count, $offset + $max)
        for ($j = $offset; $j -lt $last; $j++) {
            $it = $items[$filtered[$j]]
            $row = '    ' + ([string]$it.label).PadRight($labelW) + [string]$it.note
            if ($j -eq $sel) { [void]$lines.Add(@{ text = ('  > ' + $row.Substring(4)); fg = 'White'; bg = 'DarkCyan' }) }
            else { [void]$lines.Add(@{ text = $row; fg = 'Gray' }) }
        }
        if ($filtered.Count -gt $last) { [void]$lines.Add(@{ text = "    ... $($filtered.Count - $last) more below"; fg = 'DarkGray' }) }
        [void]$lines.Add(@{ text = '    up/down move   enter pick   esc cancel   type to filter'; fg = 'DarkGray' })

        Set-CursorShown $false
        $anchor -= (Show-Panel $anchor $lines)
        [Console]::SetCursorPosition($qLeft, $anchor)
        [Console]::Write($query + (' ' * [Math]::Max(0, $lastQ - $query.Length)))
        $lastQ = $query.Length
        [Console]::SetCursorPosition($qLeft + $query.Length, $anchor)
        Set-CursorShown $true

        $k = & $script:ReadKeyFn
        $key = $k.Key
        if ($key -eq [ConsoleKey]::Enter) { if ($filtered.Count -gt 0) { $result = $filtered[$sel] }; break }
        elseif ($key -eq [ConsoleKey]::Escape) { $result = -1; break }
        elseif ($key -eq [ConsoleKey]::UpArrow)   { if ($sel -gt 0) { $sel-- } }
        elseif ($key -eq [ConsoleKey]::DownArrow) { if ($sel -lt $filtered.Count - 1) { $sel++ } }
        elseif ($key -eq [ConsoleKey]::PageUp)    { $sel = [Math]::Max(0, $sel - $max) }
        elseif ($key -eq [ConsoleKey]::PageDown)  { $sel = [Math]::Min([Math]::Max(0, $filtered.Count - 1), $sel + $max) }
        elseif ($key -eq [ConsoleKey]::Home)      { $sel = 0 }
        elseif ($key -eq [ConsoleKey]::End)       { $sel = [Math]::Max(0, $filtered.Count - 1) }
        elseif ($key -eq [ConsoleKey]::Backspace) { if ($query) { $query = $query.Substring(0, $query.Length - 1); $sel = 0; $offset = 0 } }
        elseif ($k.KeyChar -and [int]$k.KeyChar -ge 32) { $query += [string]$k.KeyChar; $sel = 0; $offset = 0 }
    }

    Hide-Panel $anchor
    [Console]::SetCursorPosition($qLeft, $anchor)
    $picked = if ($result -ge 0) { [string]$items[$result].label } else { 'cancelled' }
    [Console]::Write($picked + (' ' * [Math]::Max(0, $lastQ - $picked.Length)))
    Write-Host ''
    return $result
}
