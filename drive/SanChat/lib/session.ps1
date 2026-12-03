# San Chat - conversation helpers: /undo, /retry, /copy. ASCII only.

# Text of one message (no thoughts, no tool parts).
function Get-SanPartText($m) {
    return ((@($m.parts) | Where-Object { $_.text -and -not $_.thought } | ForEach-Object { [string]$_.text }) -join '')
}

# Index of the last thing YOU said (a user turn with text or media, not a tool result), or -1.
function Get-LastExchangeStart($history) {
    for ($i = $history.Count - 1; $i -ge 0; $i--) {
        $m = $history[$i]
        if ($m.role -ne 'user') { continue }
        $parts = @($m.parts)
        if (@($parts | Where-Object { $_.functionResponse }).Count -gt 0) { continue }
        if (@($parts | Where-Object { $_.text -or $_.inlineData }).Count -gt 0) { return $i }
    }
    return -1
}

# Removes your last message and everything San did after it. Returns the removed user turn, or $null.
function Remove-LastExchange($history) {
    $i = Get-LastExchangeStart $history
    if ($i -lt 0) { return $null }
    $userTurn = $history[$i]
    $history.RemoveRange($i, $history.Count - $i)
    return $userTurn
}

# The newest reply text San gave, or $null.
function Get-LastReplyText($history) {
    for ($i = $history.Count - 1; $i -ge 0; $i--) {
        if ($history[$i].role -ne 'model') { continue }
        $t = Get-SanPartText $history[$i]
        if ($t) {
            # a reply can be spread over several model turns (text, tool call, more text): join this exchange
            $start = Get-LastExchangeStart $history
            if ($start -ge 0 -and $start -lt $i) {
                $all = @(for ($j = $start + 1; $j -le $i; $j++) { if ($history[$j].role -eq 'model') { Get-SanPartText $history[$j] } }) -join "`n"
                if ($all.Trim()) { return $all.Trim() }
            }
            return $t.Trim()
        }
    }
    return $null
}

# The last fenced ``` code block in a text, or $null.
function Get-LastCodeBlock([string]$text) {
    $ms = [regex]::Matches($text, '```[^\r\n]*\r?\n([\s\S]*?)```')
    if ($ms.Count -eq 0) { return $null }
    return $ms[$ms.Count - 1].Groups[1].Value.TrimEnd()
}

function Copy-SanReply($history, [string]$what) {
    $t = Get-LastReplyText $history
    if (-not $t) { Write-Dim 'nothing to copy yet'; return }
    if ($what -eq 'code') {
        $code = Get-LastCodeBlock $t
        if (-not $code) { Write-Dim 'the last reply has no code block; /copy copies the whole reply'; return }
        $t = $code
    }
    try { Set-Clipboard -Value $t; Write-Dim ('copied {0} characters' -f $t.Length) } catch { Write-Dim "couldn't reach the clipboard" }
}
