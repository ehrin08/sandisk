# San Chat - memory: lasting facts about the user + recent conversation. ASCII only.

$script:MemDir    = Join-Path $Here 'memory'
$script:FactsPath  = Join-Path $MemDir 'facts.json'
$script:RecentPath = Join-Path $MemDir 'recent.json'

function Read-JsonArray([string]$path) {
    if (-not (Test-Path $path)) { return ,@() }
    try {
        $x = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json   # assign first: PS 5.1 pipeline quirk
        if ($null -eq $x) { return ,@() }
        return ,@($x)
    } catch { return ,@() }
}

function Write-JsonArray([string]$path, $items) {
    New-Item -ItemType Directory -Force $MemDir | Out-Null
    $json = ConvertTo-Json -InputObject @($items) -Depth 10
    if (@($items).Count -eq 0) { $json = '[]' }
    [IO.File]::WriteAllText($path, $json, $Utf8NoBom)
}

# JSON object files (usage, whereabouts, caches) as nested hashtables; @{} if missing or broken.
function ConvertTo-SanHashtable($x) {
    if ($x -is [System.Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($p in $x.PSObject.Properties) { $h[$p.Name] = ConvertTo-SanHashtable $p.Value }
        return $h
    }
    if ($x -is [array]) { return ,@($x | ForEach-Object { ConvertTo-SanHashtable $_ }) }
    return $x
}

function Read-JsonObject([string]$path) {
    if (-not (Test-Path $path)) { return @{} }
    try {
        $x = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -eq $x) { return @{} }
        return (ConvertTo-SanHashtable $x)
    } catch { return @{} }
}

function Write-JsonObject([string]$path, $obj) {
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $obj -Depth 10), $Utf8NoBom)
}

function Get-MemoryFacts { return ,(Read-JsonArray $FactsPath) }

function Add-MemoryFact([string]$fact) {
    $fact = ($fact -replace '\s+', ' ').Trim()
    if (-not $fact) { return 'nothing to remember' }
    if ($fact.Length -gt 200) { $fact = $fact.Substring(0, 200) }
    $facts = New-Object System.Collections.ArrayList
    foreach ($f in (Get-MemoryFacts)) { [void]$facts.Add([string]$f) }
    foreach ($f in $facts) { if ($f -ieq $fact) { return 'already remembered' } }
    [void]$facts.Add($fact)
    while ($facts.Count -gt 50) { $facts.RemoveAt(0) }
    Write-JsonArray $FactsPath $facts
    return 'saved'
}

# Plain user/model text turns only (tool calls are dropped), newest last.
function Save-RecentTurns($cfg, $history) {
    if (-not $cfg.memory) { return }
    $turns = New-Object System.Collections.ArrayList
    foreach ($m in $history) {
        $t = (@($m.parts) | Where-Object { $_.text -and -not $_.thought } | ForEach-Object { [string]$_.text }) -join ''
        if (-not $t) { continue }
        [void]$turns.Add(@{ role = [string]$m.role; parts = @(@{ text = $t }) })
    }
    $n = [Math]::Max(0, [int]$cfg.recent_turns)
    $start = [Math]::Max(0, $turns.Count - $n)
    $keep = @(if ($turns.Count -gt 0 -and $n -gt 0) { $turns[$start..($turns.Count - 1)] })
    # history must start with a user turn
    while ($keep.Count -gt 0 -and $keep[0].role -ne 'user') { $keep = @($keep | Select-Object -Skip 1) }
    Write-JsonArray $RecentPath $keep
}

function Get-RecentTurns($cfg) {
    if (-not $cfg.memory) { return ,@() }
    return ,(Read-JsonArray $RecentPath)
}

function Clear-Memory {
    Remove-Item $FactsPath, $RecentPath -Force -ErrorAction SilentlyContinue
}

function Get-SystemText($cfg) {
    $s = [string]$cfg.system_prompt
    $s += "`n`nIt is now " + (Get-Date -Format 'dddd, MMMM d yyyy, h:mm tt') + '.'
    if ($cfg.tools) {
        $s += "`nYou have tools to act on this PC: open websites, apps and files, list and read files on the San flash drive, check system info, save notes, look at the screen (whole screen, one window, or a region the user drags), check Wi-Fi and what's using the CPU, close apps, scan for space to free, and run shell commands (PowerShell or cmd) after the user approves them. After running a command, briefly explain what the output means. Use them only when the user asks for something they help with. Opening things asks the user to confirm first; if they decline, just roll with it."
    }
    $pc = if (Get-Command Get-SanPcInfo -ErrorAction SilentlyContinue) { Get-SanPcInfo } else { $null }
    if ($pc -and $pc.isNew) {
        $s += "`nThis is the first time San has run on this PC ($($pc.pc))."
    } elseif ($pc) {
        $nm = if ($pc.name) { "`"$($pc.name)`" ($($pc.pc), Windows user $($pc.user))" } else { "$($pc.pc) (Windows user $($pc.user))" }
        $whose = if ($pc.owner -eq 'borrowed') { 'a borrowed PC' } else { "the user's PC" }
        $s += "`nYou are running on $whose $nm. San has been used here $($pc.visits) times"
        if ($pc.first) { $s += "; first on " + $pc.first.ToString('MMM d yyyy') }
        if ($pc.prevLast) { $s += ", previous visit " + $pc.prevLast.ToString('MMM d yyyy') }
        $s += '.'
    }
    if ($pc -and @($pc.notes).Count -gt 0) {
        $s += "`nNotes about this PC: " + (@($pc.notes) -join '; ') + '. Use them when they are relevant.'
    }
    if (Get-Command Get-SanPendingReminders -ErrorAction SilentlyContinue) {
        $rem = Get-SanPendingReminders; $rem = @($rem | Select-Object -First 5)
        if ($rem.Count -gt 0) { $s += "`nReminders set: " + (($rem | ForEach-Object { '{0} at {1}' -f $_.text, $_.due.ToString('ddd MMM d h:mm tt') }) -join '; ') + '.' }
    }
    if ($pc -and $pc.owner -eq 'borrowed') {
        $s += "`nThis PC is borrowed, shared or public, not the user's own. Don't suggest saving passwords, logins or files on it, and point out anything that would leave a trace on it."
    }
    if ($cfg.memory) {
        $s += "`nWhen the user shares something lasting about themselves (their name, likes, goals, projects), call remember with a short fact. Don't announce every memory."
        $facts = Get-MemoryFacts
        if ($facts.Count -gt 0) {
            $s += "`n`nWhat you remember about the user:`n" + (($facts | ForEach-Object { '- ' + $_ }) -join "`n")
        }
    }
    return $s
}
