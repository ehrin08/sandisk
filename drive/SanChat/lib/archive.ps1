# San Chat - saved chats: /save (txt), /export (md or html), /history (browse, search, load). ASCII only.

# The conversation as plain turns: @{ role; who; text }. Images, clips and PDFs become placeholders.
function Get-SanTranscriptTurns($cfg, $history) {
    $out = New-Object System.Collections.ArrayList
    foreach ($m in $history) {
        $bits = New-Object System.Collections.ArrayList
        foreach ($p in @($m.parts)) {
            if ($p.text -and -not $p.thought) { [void]$bits.Add([string]$p.text) }
            elseif ($p.inlineData) {
                $mime = [string]$p.inlineData.mimeType
                [void]$bits.Add($(if ($mime -like 'image/*') { '[image]' } elseif ($mime -like 'audio/*') { '[voice clip]' } elseif ($mime -eq 'application/pdf') { '[PDF]' } else { '[attachment]' }))
            }
        }
        if (@($m.parts | Where-Object { $_.functionResponse -or $_.functionCall }).Count -and $bits.Count -eq 0) { continue }
        $t = ($bits -join "`n").Trim()
        if (-not $t) { continue }
        $who = if ($m.role -eq 'user') { $cfg.user_name } else { $cfg.bot_name }
        [void]$out.Add(@{ role = [string]$m.role; who = [string]$who; text = $t })
    }
    return ,$out
}

function Get-SanChatStamp { return (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') }

function Save-Transcript($cfg, $history) {
    $turns = Get-SanTranscriptTurns $cfg $history
    if ($turns.Count -eq 0) { return $null }
    $lines = New-Object System.Collections.ArrayList
    foreach ($t in $turns) { [void]$lines.Add(('{0}: {1}' -f $t.who, $t.text)); [void]$lines.Add('') }
    New-Item -ItemType Directory -Force $HistoryDir | Out-Null
    $file = Join-Path $HistoryDir ('chat-{0}.txt' -f (Get-SanChatStamp))
    [IO.File]::WriteAllLines($file, [string[]]$lines, $Utf8NoBom)
    return $file
}

# ---------- /export ----------
$script:SanCssColors = @{
    Black = '#1e1e1e'; DarkBlue = '#1f4e9c'; DarkGreen = '#1e7a32'; DarkCyan = '#1a7f86'; DarkRed = '#9b1c1c'; DarkMagenta = '#7d2a8c'
    DarkYellow = '#8a6d00'; Gray = '#6b6b6b'; DarkGray = '#555555'; Blue = '#2f6fe0'; Green = '#1f9d47'; Cyan = '#0f8fa0'
    Red = '#d12f2f'; Magenta = '#b5359f'; Yellow = '#a88a00'; White = '#333333'
}

function ConvertTo-SanHtmlBody([string]$text) {
    $sb = New-Object Text.StringBuilder
    $chunks = [regex]::Split($text, '```')
    for ($i = 0; $i -lt $chunks.Count; $i++) {
        $c = $chunks[$i]
        if ($i % 2 -eq 1) {
            $code = $c -replace '^[A-Za-z0-9_+-]*\r?\n', ''   # drop the language tag line
            [void]$sb.Append('<pre><code>' + [Net.WebUtility]::HtmlEncode($code.TrimEnd()) + '</code></pre>')
        } else {
            $e = [Net.WebUtility]::HtmlEncode($c.Trim("`r", "`n"))
            $e = [regex]::Replace($e, '`([^`]+)`', '<code>$1</code>')
            $e = [regex]::Replace($e, '\*\*([^*]+)\*\*', '<b>$1</b>')
            if ($e) { [void]$sb.Append('<p>' + ($e -replace '\r?\n', '<br>') + '</p>') }
        }
    }
    return $sb.ToString()
}

function Export-SanChat($cfg, $history, [string]$format) {
    $format = ([string]$format).Trim().ToLower()
    if (-not $format) { $format = 'md' }
    if ($format -notin 'md', 'html') { Write-Dim 'usage: /export [md|html]'; return }
    $turns = Get-SanTranscriptTurns $cfg $history
    if ($turns.Count -eq 0) { Write-Dim 'nothing to export yet'; return }
    $when = Get-Date -Format 'MMMM d yyyy, h:mm tt'
    $title = 'Chat with {0}, {1}' -f $cfg.bot_name, $when
    if ($format -eq 'md') {
        $sb = New-Object Text.StringBuilder
        [void]$sb.AppendLine("# $title"); [void]$sb.AppendLine()
        foreach ($t in $turns) { [void]$sb.AppendLine(('**{0}:** {1}' -f $t.who, $t.text)); [void]$sb.AppendLine() }
        $body = $sb.ToString()
    } else {
        $uc = $SanCssColors[[string]$cfg.user_color]; if (-not $uc) { $uc = '#0f8fa0' }
        $bc = $SanCssColors[[string]$cfg.bot_color]; if (-not $bc) { $bc = '#1f9d47' }
        $sb = New-Object Text.StringBuilder
        foreach ($t in $turns) {
            $cls = if ($t.role -eq 'user') { 'u' } else { 'b' }
            [void]$sb.Append(('<div class="m {0}"><div class="who">{1}</div>{2}</div>' -f $cls, [Net.WebUtility]::HtmlEncode($t.who), (ConvertTo-SanHtmlBody $t.text)))
        }
        $body = @"
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>$([Net.WebUtility]::HtmlEncode($title))</title>
<style>
body{font:15px/1.5 Segoe UI,system-ui,sans-serif;max-width:760px;margin:2em auto;padding:0 1em;color:#222;background:#fafafa}
h1{font-size:1.3em;color:#444}
.m{margin:1em 0;padding:.6em .9em;border-left:4px solid;background:#fff;border-radius:4px}
.u{border-color:$uc}.b{border-color:$bc}
.who{font-weight:600;font-size:.85em;margin-bottom:.2em}.u .who{color:$uc}.b .who{color:$bc}
p{margin:.3em 0}pre{background:#f0f0f0;padding:.6em;overflow:auto;border-radius:4px}code{font:13px Consolas,monospace}
</style></head><body><h1>$([Net.WebUtility]::HtmlEncode($title))</h1>
$($sb.ToString())
</body></html>
"@
    }
    New-Item -ItemType Directory -Force $HistoryDir | Out-Null
    $file = Join-Path $HistoryDir ('chat-{0}.{1}' -f (Get-SanChatStamp), $format)
    [IO.File]::WriteAllText($file, $body, $Utf8NoBom)
    Write-Host ('  Exported to {0}' -f $file) -ForegroundColor Green
    if (Confirm-San 'Open it?') { try { Invoke-Item -LiteralPath $file } catch { Write-Dim "couldn't open it: $($_.Exception.Message)" } }
}

# ---------- /history ----------
function Get-SanSavedChats {
    if (-not (Test-Path $HistoryDir)) { return ,@() }
    return ,@(Get-ChildItem -LiteralPath $HistoryDir -Filter 'chat-*.txt' -File | Sort-Object Name -Descending)
}

function Get-SanChatDate($f) {
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact(($f.BaseName -replace '^chat-', ''), 'yyyy-MM-dd_HH-mm-ss', $null, 'None', [ref]$d)) { return $d }
    return $f.LastWriteTime
}

# Saved .txt chat -> turns. A line starting with "<you>: " or "<San>: " starts a turn; other lines continue it.
function Read-SanSavedChat($cfg, $f) {
    $turns = New-Object System.Collections.ArrayList
    $uPre = [string]$cfg.user_name + ': '; $bPre = [string]$cfg.bot_name + ': '
    $cur = $null
    foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
        $role = $null
        if ($line.StartsWith($uPre)) { $role = 'user'; $line = $line.Substring($uPre.Length) }
        elseif ($line.StartsWith($bPre)) { $role = 'model'; $line = $line.Substring($bPre.Length) }
        if ($role) { $cur = @{ role = $role; lines = New-Object System.Collections.ArrayList }; [void]$turns.Add($cur) }
        if ($cur) { [void]$cur.lines.Add($line) }
    }
    $out = New-Object System.Collections.ArrayList
    foreach ($t in $turns) {
        $text = ($t.lines -join "`n").Trim()
        if ($text) { [void]$out.Add(@{ role = $t.role; parts = @(@{ text = $text }) }) }
    }
    return ,$out
}

function Get-SanChatPreview($cfg, $f) {
    try {
        foreach ($line in [IO.File]::ReadLines($f.FullName)) {
            $pre = [string]$cfg.user_name + ': '
            if ($line.StartsWith($pre)) { $t = $line.Substring($pre.Length).Trim(); if ($t.Length -gt 50) { $t = $t.Substring(0, 47) + '...' }; return $t }
        }
    } catch {}
    return ''
}

function Select-SanSavedChat($cfg, [string]$title, [string]$num) {
    $chats = Get-SanSavedChats
    if ($chats.Count -eq 0) { Write-Dim 'No saved chats yet. /save saves this one (or set save_history to true in config.json).'; return $null }
    $n = 0
    if ([int]::TryParse(([string]$num).Trim(), [ref]$n)) {
        if ($n -ge 1 -and $n -le $chats.Count) { return $chats[$n - 1] }
        Write-Dim ('pick 1 to {0}' -f $chats.Count); return $null
    }
    $items = foreach ($f in $chats) { @{ label = (Get-SanChatDate $f).ToString('MMM d yyyy, h:mm tt'); note = (Get-SanChatPreview $cfg $f) } }
    $i = Select-SanOption $title $items
    if ($i -lt 0) { return $null }
    return $chats[$i]
}

# /history | /history find <text> | /history load [n]
function Invoke-SanHistoryCommand($cfg, $history, [string]$arg) {
    $arg = ([string]$arg).Trim()
    if ($arg -match '^find\s+(.+)$') {
        $q = $Matches[1].Trim()
        $chats = Get-SanSavedChats
        $hits = @(if ($chats.Count) { Select-String -LiteralPath ($chats | ForEach-Object FullName) -Pattern $q -SimpleMatch })
        if ($hits.Count -eq 0) { Write-Dim "no saved chat mentions '$q'"; return }
        foreach ($h in ($hits | Select-Object -First 30)) {
            $f = Get-Item -LiteralPath $h.Path
            $t = $h.Line.Trim(); if ($t.Length -gt 100) { $t = $t.Substring(0, 97) + '...' }
            $idx = [array]::IndexOf([string[]]@($chats | ForEach-Object FullName), $f.FullName) + 1
            Write-Dim ('#{0} {1}: {2}' -f $idx, (Get-SanChatDate $f).ToString('MMM d'), $t)
        }
        if ($hits.Count -gt 30) { Write-Dim ('... and {0} more' -f ($hits.Count - 30)) }
        Write-Dim '/history load <#> brings one back'
        return
    }
    if ($arg -match '^load(\s+(.*))?$') {
        $f = Select-SanSavedChat $cfg 'Load which chat' $Matches[2]
        if (-not $f) { return }
        $turns = Read-SanSavedChat $cfg $f
        while ($turns.Count -gt 0 -and $turns[0].role -ne 'user') { $turns.RemoveAt(0) }
        if ($turns.Count -eq 0) { Write-Dim 'that chat is empty'; return }
        if ($history.Count -gt 0 -and -not (Confirm-San 'Replace the current conversation with that one? (/save first if you want to keep it)')) { Write-Dim 'Kept the current one.'; return }
        $history.Clear()
        foreach ($t in $turns) { [void]$history.Add($t) }
        Save-RecentTurns $cfg $history
        Write-Wrapped ('Loaded the chat from {0} ({1} messages). Carry on.' -f (Get-SanChatDate $f).ToString('MMM d'), $turns.Count) $BotColor
        return
    }
    if ($arg) { Write-Dim 'usage: /history, /history find <text>, /history load [#]'; return }
    $f = Select-SanSavedChat $cfg 'Saved chats' ''
    if (-not $f) { return }
    Write-Host ''
    foreach ($t in (Read-SanSavedChat $cfg $f)) {
        $who = if ($t.role -eq 'user') { $cfg.user_name } else { $cfg.bot_name }
        $col = if ($t.role -eq 'user') { $UserColor } else { $BotColor }
        Write-Wrapped ('{0}: {1}' -f $who, $t.parts[0].text) $col
        Write-Host ''
    }
    Write-Dim ('{0}  (/history load to continue it)' -f $f.FullName)
}
