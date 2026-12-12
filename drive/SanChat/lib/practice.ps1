# San Chat - daily practice for your dataset. San makes up a few questions you would really ask it
# (from what it remembers and what you have asked before), answers each, and you rate or fix the answer.
# Five a day is ~150 rated examples a month. Practice answers go in the dataset with source 'practice';
# they never touch the chat itself. ASCII only.

$script:PracticePath    = Join-Path $DatasetDir 'practice.json'
$script:PracticeDefault = 5

function Get-SanPracticeState {
    $s = Read-JsonObject $PracticePath
    return @{ last = [string]$s.last; days = @($s.days | Where-Object { $_ }); asked = @($s.asked | Where-Object { $_ }) }
}

# Days in a row with practice, ending today (or yesterday: today's can still come).
function Get-SanPracticeStreak {
    $days = @{}; foreach ($d in (Get-SanPracticeState).days) { $days[[string]$d] = $true }
    $day = Get-Date
    if (-not $days[$day.ToString('yyyy-MM-dd')]) { $day = $day.AddDays(-1) }
    $n = 0
    while ($days[$day.ToString('yyyy-MM-dd')]) { $n++; $day = $day.AddDays(-1) }
    return $n
}

function Save-SanPracticeDone([string[]]$questions) {
    $s = Get-SanPracticeState
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $days = @(@($s.days) + $today | Select-Object -Unique)
    if ($days.Count -gt 90) { $days = $days[($days.Count - 90)..($days.Count - 1)] }
    $asked = @(@($s.asked) + @($questions))
    if ($asked.Count -gt 80) { $asked = $asked[($asked.Count - 80)..($asked.Count - 1)] }
    Write-JsonObject $PracticePath @{ last = $today; days = $days; asked = $asked }
}

# At start: one quiet line if today's practice is still to do.
function Show-SanPracticeNudge($cfg) {
    if (-not (Test-SanDatasetOn $cfg) -or $cfg.practice_nudge -eq $false) { return }
    try {
        if ((Get-SanPracticeState).last -eq (Get-Date).ToString('yyyy-MM-dd')) { return }
        $streak = Get-SanPracticeStreak
        $tail = if ($streak -gt 0) { " Keep your $streak-day streak going." } else { '' }
        Write-Dim ("Daily practice: $PracticeDefault quick questions for your own training data, about 5 minutes. /practice to start.$tail")
        Write-Host ''
    } catch {}
}

# Ask Gemini for $n questions in your own topics and voice. Returns @{ ok; questions } or @{ ok=$false; error }.
function Get-SanPracticeQuestions($cfg, [int]$n) {
    $facts = @(Get-MemoryFacts)
    $mine = New-Object System.Collections.ArrayList
    foreach ($x in @((Read-SanDataset).Values | Where-Object { -not $_.dropped -and $_.source -notlike '*practice*' } | Select-Object -Last 30)) {
        foreach ($m in @($x.messages)) {
            if ($m.role -ne 'user') { continue }
            $t = ([string]$m.content -replace '\s+', ' ').Trim()
            if ($t.Length -gt 160) { $t = $t.Substring(0, 157) + '...' }
            if ($t) { [void]$mine.Add($t) }
        }
    }
    $asked = @((Get-SanPracticeState).asked | Select-Object -Last 40)
    $p = "Write $n messages that this person would realistically send to San, their personal AI assistant. "
    $p += 'Mix them: everyday help, their interests and projects, advice or opinions, a quick fact, a bit of casual chat. '
    $p += 'Write them the way the person types (same tone, length and style as their earlier messages). Every one must make sense on its own, with no earlier chat. '
    $p += 'Never ask for passwords, keys or private numbers. Never repeat or closely rephrase the already-used ones. '
    $p += 'Reply with ONLY a JSON array of strings, nothing else.'
    if ($facts.Count) { $p += "`n`nWhat San knows about them:`n" + (($facts | ForEach-Object { '- ' + $_ }) -join "`n") }
    if ($mine.Count) { $p += "`n`nThings they have asked before:`n" + (($mine | ForEach-Object { '- ' + $_ }) -join "`n") }
    else { $p += "`n`nThey have not chatted much yet: go for common, useful everyday questions." }
    if ($asked.Count) { $p += "`n`nAlready used (do not reuse):`n" + (($asked | ForEach-Object { '- ' + $_ }) -join "`n") }
    $sys = 'You write realistic practice prompts for building a personal fine-tuning dataset. Output JSON only.'
    $r = Invoke-GeminiStream $cfg @(@{ role = 'user'; parts = @(@{ text = $p }) }) $sys $null -Quiet
    if (-not $r.ok) { return $r }
    $raw = ([string]$r.text) -replace '(?s)^\s*```[a-zA-Z]*\s*', '' -replace '(?s)\s*```\s*$', ''
    $a = $raw.IndexOf('['); $b = $raw.LastIndexOf(']')
    $qs = @()
    if ($a -ge 0 -and $b -gt $a) { try { $qs = @($raw.Substring($a, $b - $a + 1) | ConvertFrom-Json) } catch {} }
    $qs = @($qs | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Select-Object -First $n)
    if ($qs.Count -eq 0) { return @{ ok = $false; error = "Couldn't make up questions this time, try /practice again." } }
    return @{ ok = $true; questions = $qs }
}

# /practice [n] | /practice on|off (the daily reminder line)
function Invoke-SanPractice($cfg, [string]$arg) {
    $arg = ([string]$arg).Trim()
    if ($arg -eq 'off') { $cfg.practice_nudge = $false; Save-SanConfig $cfg; Write-Dim 'no more daily practice reminders (/practice on brings them back)'; return }
    if ($arg -eq 'on')  { $cfg.practice_nudge = $true;  Save-SanConfig $cfg; Write-Dim 'San will mention practice once a day when you open it'; return }
    $n = $PracticeDefault
    if ($arg) {
        if ($arg -notmatch '^\d+$' -or [int]$arg -lt 1 -or [int]$arg -gt 20) { Write-Dim 'usage: /practice [1-20], /practice on|off'; return }
        $n = [int]$arg
    }
    if (-not (Test-SanDatasetOn $cfg)) { Write-Dim 'the dataset is off: /dataset on first, then /practice'; return }

    Write-Dim "making up $n questions in your topics..."
    $q = Get-SanPracticeQuestions $cfg $n
    if (-not $q.ok) { Write-Wrapped $q.error ([ConsoleColor]::Red); return }
    $qs = @($q.questions)
    $how = if ($script:SanGuiMode) { 'use the buttons, or type' } else { 'type' }
    Write-Dim ("For each one San answers, then you $how`: g = good, b = bad, f = fix it (write the reply you wanted), Enter = skip, q = stop.")

    # practice must not disturb the chat: its own history, no PC tools, and the chat's last reply stays rateable
    $saved = @{ last = $script:SanDatasetLast; reply = $script:SanDatasetLastReply; rated = $script:SanDatasetRated; tools = $cfg.tools }
    $count = @{ good = 0; fixed = 0; bad = 0; skipped = 0 }
    $done = New-Object System.Collections.ArrayList
    try {
        $cfg.tools = $false
        for ($i = 0; $i -lt $qs.Count; $i++) {
            Write-Host ''
            Write-Host ('  Practice {0}/{1}' -f ($i + 1), $qs.Count) -ForegroundColor DarkGray
            Write-Wrapped $qs[$i] $UserColor
            Write-Host ''
            $h = New-Object System.Collections.ArrayList
            [void]$h.Add(@{ role = 'user'; parts = @(@{ text = $qs[$i] }) })
            try { $r = Invoke-SanTurn $cfg $h } catch { if (Test-SanDriveHere) { throw }; $r = @{ ok = $false; offline = $true; error = 'The flash drive was unplugged.' } }
            if (-not $r.ok) {
                Write-Wrapped $r.error ([ConsoleColor]::Red)
                if ($r.offline) { break } else { continue }
            }
            [void]$done.Add($qs[$i])
            $script:SanDatasetLast = $null
            Add-SanDatasetEntry $cfg $h 0 'practice'
            if (-not $script:SanDatasetLast) { continue }
            $stop = $false
            while ($true) {
                Write-Host -NoNewline '  g / b / f / Enter / q: ' -ForegroundColor Yellow
                $a = Read-SanLine
                if ($null -eq $a) { $stop = $true; break }   # window closing
                $a = ([string]$a).Trim()
                if ($a -match '^/?(g|good)$') { Set-SanDatasetRating $cfg 'good' ''; $count.good++; break }
                if ($a -match '^/?(b|bad)$')  { Set-SanDatasetRating $cfg 'bad' ''; $count.bad++; break }
                $fix = $null
                if ($a -match '^/fix\s+([\s\S]+)$') { $fix = (($Matches[1] -replace "`r`n", "`n").Trim()) }   # the Fix it button
                elseif ($a -match '^/?(f|fix)$') {
                    $fix = Read-SanFixText $script:SanDatasetLastReply
                    if (-not $fix) { Write-Dim 'no change saved'; continue }
                }
                if ($fix) {
                    $wasGood = ($fix -ceq $script:SanDatasetLastReply.Trim())
                    Set-SanDatasetRating $cfg 'fix' $fix
                    if ($wasGood) { $count.good++ } else { $count.fixed++ }
                    break
                }
                if ($a -match '^/?(q|quit|stop|exit)$') { $stop = $true; break }
                if ($a -eq '' -or $a -match '^/?(s|skip)$') { $count.skipped++; break }
                Write-Dim 'g = good, b = bad, f = fix it, Enter = skip, q = stop'
            }
            $script:SanDatasetRated = $script:SanDatasetLast; Update-SanRateBar
            if ($stop) { break }
        }
    } finally {
        $cfg.tools = $saved.tools
        $script:SanDatasetLast = $saved.last; $script:SanDatasetLastReply = $saved.reply; $script:SanDatasetRated = $saved.rated
        Update-SanRateBar
    }
    Write-Host ''
    if ($done.Count -eq 0) { Write-Dim 'no practice answers this time'; return }
    Save-SanPracticeDone @($done)
    $streak = Get-SanPracticeStreak
    Write-Dim ('practice done: {0} good, {1} fixed by you, {2} bad, {3} skipped. Streak: {4} day(s).' -f $count.good, $count.fixed, $count.bad, $count.skipped, $streak)
    if ($count.fixed -gt 0) { Write-Dim 'your fixes are the most valuable part: they teach your model your way of answering' }
}
