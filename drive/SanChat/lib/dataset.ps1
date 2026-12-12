# San Chat - your own training dataset. Every finished exchange is logged to memory\dataset\YYYY-MM.jsonl,
# /good /bad /fix rate the last one, /dataset shows progress and exports a clean file for fine-tuning.
# The log is append-only (safe if the drive is pulled mid-write): ratings and undos are extra event lines. ASCII only.

$script:DatasetDir     = Join-Path $MemDir 'dataset'
$script:DatasetExports = Join-Path $DatasetDir 'exports'
$script:DatasetGoal    = 500    # rough size of a first useful fine-tune
$script:DatasetContext = 6      # earlier turns kept with each exchange, so the model learns from the flow
$script:SanDatasetLast = $null  # id of the newest exchange logged in this session
$script:SanDatasetLastReply = ''   # San's words in it (the Fix box starts from them)
$script:SanDatasetRated = $null    # id of the newest exchange already rated (the window hides its rate buttons)

# The window shows Good / Bad / Fix buttons under an unrated reply (gui.ps1 redefines this; the console has none).
function Update-SanRateBar { }

# The reply San should have given, starting from San's own. Console: one typed line. gui.ps1 opens an editor.
function Read-SanFixText([string]$reply) {
    Write-Dim 'type the reply San should have given (one line, Enter alone cancels):'
    $t = Read-SanLine
    return ([string]$t).Trim()
}

function Test-SanDatasetOn($cfg) { return [bool]$cfg.dataset }

function Get-SanDatasetFile { return (Join-Path $DatasetDir ((Get-Date -Format 'yyyy-MM') + '.jsonl')) }

function Add-SanDatasetLine($obj) {
    if (-not (Test-Path -LiteralPath $DatasetDir)) { New-Item -ItemType Directory -Force $DatasetDir | Out-Null }
    $line = ($obj | ConvertTo-Json -Compress -Depth 8) + "`n"
    $file = Get-SanDatasetFile
    if (Test-Path -LiteralPath $file) {
        # an unplug can leave a half line behind: start on a fresh line so this one stays readable
        $fs = [IO.File]::OpenRead($file)
        try { if ($fs.Length -gt 0) { [void]$fs.Seek(-1, 'End'); if ($fs.ReadByte() -ne 10) { $line = "`n" + $line } } } finally { $fs.Close() }
    }
    [IO.File]::AppendAllText($file, $line, $Utf8NoBom)
}

# Text of one history message for the dataset: words only, media as a placeholder, tool steps skipped.
function Get-SanDatasetText($m) {
    $bits = New-Object System.Collections.ArrayList
    foreach ($p in @($m.parts)) {
        if ($p.functionCall -or $p.functionResponse) { continue }
        if ($p.text -and -not $p.thought) { [void]$bits.Add([string]$p.text) }
        elseif ($p.inlineData) {
            $mime = [string]$p.inlineData.mimeType
            [void]$bits.Add($(if ($mime -like 'image/*') { '[image]' } elseif ($mime -like 'audio/*') { '[voice clip]' } elseif ($mime -eq 'application/pdf') { '[PDF]' } else { '[attachment]' }))
        }
    }
    return (($bits -join "`n").Trim())
}

# Plain @{role; content} turns from $history[$from..$to], merging San's split replies into one.
function ConvertTo-SanDatasetTurns($history, [int]$from, [int]$to) {
    $out = New-Object System.Collections.ArrayList
    for ($i = $from; $i -le $to; $i++) {
        $t = Get-SanDatasetText $history[$i]
        if (-not $t) { continue }
        $role = if ($history[$i].role -eq 'user') { 'user' } else { 'assistant' }
        if ($out.Count -gt 0 -and $out[$out.Count - 1].role -eq $role) { $out[$out.Count - 1].content += "`n" + $t }
        else { [void]$out.Add(@{ role = $role; content = $t }) }
    }
    return ,$out
}

# Log the exchange that starts at $history[$mark] (your message) and runs to the end (San's reply).
function Add-SanDatasetEntry($cfg, $history, [int]$mark, [string]$source = 'pc') {
    if (-not (Test-SanDatasetOn $cfg)) { return }
    try {
        $now = ConvertTo-SanDatasetTurns $history $mark ($history.Count - 1)
        if ($now.Count -lt 2 -or $now[0].role -ne 'user' -or $now[$now.Count - 1].role -ne 'assistant') { return }
        $ctx = @()
        if ($mark -gt 0) {
            $before = ConvertTo-SanDatasetTurns $history 0 ($mark - 1)
            $start = [Math]::Max(0, $before.Count - $DatasetContext)
            $ctx = @(if ($before.Count -gt 0) { $before[$start..($before.Count - 1)] })
            while ($ctx.Count -gt 0 -and $ctx[0].role -ne 'user') { $ctx = @($ctx | Select-Object -Skip 1) }
        }
        $id = (Get-Date -Format 'yyyyMMddHHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 6))
        Add-SanDatasetLine ([ordered]@{
            type = 'chat'; id = $id; time = (Get-Date).ToString('s'); source = $source
            context = @($ctx); messages = @($now)
        })
        $script:SanDatasetLast = $id
        $script:SanDatasetLastReply = [string]$now[$now.Count - 1].content
        $script:SanDatasetRated = $null
        Update-SanRateBar
    } catch {
        if (Test-SanDriveHere) { Write-Dim "couldn't add that one to your dataset" }
    }
}

# /good, /bad, /fix <better reply>: rate the newest logged exchange.
function Set-SanDatasetRating($cfg, [string]$rating, [string]$fix) {
    if (-not (Test-SanDatasetOn $cfg)) { Write-Dim 'the dataset is off (/dataset on to start collecting)'; return }
    if (-not $script:SanDatasetLast) { Write-Dim 'nothing to rate yet: send a message first'; return }
    if ($rating -eq 'fix') {
        $fix = (([string]$fix) -replace "`r`n", "`n").Trim()
        if (-not $fix -and $script:SanGuiMode) {
            $fix = Read-SanFixText $script:SanDatasetLastReply
            if (-not $fix) { Write-Dim 'cancelled'; return }
        }
        if (-not $fix) { Write-Dim 'usage: /fix <the reply San should have given>'; return }
        if ($fix -ceq $script:SanDatasetLastReply.Trim()) { $rating = 'good' }   # saved without changes: San got it right
        else {
            Add-SanDatasetLine ([ordered]@{ type = 'rate'; ref = $script:SanDatasetLast; time = (Get-Date).ToString('s'); rating = 'fixed'; fix = $fix })
            $script:SanDatasetRated = $script:SanDatasetLast; Update-SanRateBar
            Write-Dim 'saved your version as the right answer'
            return
        }
    }
    Add-SanDatasetLine ([ordered]@{ type = 'rate'; ref = $script:SanDatasetLast; time = (Get-Date).ToString('s'); rating = $rating })
    $script:SanDatasetRated = $script:SanDatasetLast; Update-SanRateBar
    Write-Dim $(if ($rating -eq 'good') { 'marked good' } else { 'marked bad: it stays out of exports' })
}

# /undo and /retry: the removed exchange no longer counts.
function Remove-SanDatasetLast($cfg) {
    if (-not $script:SanDatasetLast) { return }
    try { Add-SanDatasetLine ([ordered]@{ type = 'drop'; ref = $script:SanDatasetLast; time = (Get-Date).ToString('s') }) } catch {}
    $script:SanDatasetLast = $null
    Update-SanRateBar
}

# Everything logged, events applied: ordered id -> entry (with .rating, .fix, .dropped).
function Read-SanDataset {
    $entries = [ordered]@{}
    if (-not (Test-Path -LiteralPath $DatasetDir)) { return $entries }
    $events = New-Object System.Collections.ArrayList
    foreach ($f in (Get-ChildItem -LiteralPath $DatasetDir -Filter '*.jsonl' -File | Sort-Object Name)) {
        foreach ($line in [IO.File]::ReadAllLines($f.FullName, $Utf8NoBom)) {
            if (-not $line.Trim()) { continue }
            try { $o = $line | ConvertFrom-Json } catch { continue }   # a half-written line from an unplug
            if ($o.type -eq 'chat') {
                $entries[[string]$o.id] = @{ id = [string]$o.id; time = [string]$o.time; source = [string]$o.source
                    context = @($o.context); messages = @($o.messages); rating = $null; fix = $null; dropped = $false }
            } else { [void]$events.Add($o) }
        }
    }
    foreach ($e in $events) {
        $x = $entries[[string]$e.ref]
        if (-not $x) { continue }
        if ($e.type -eq 'drop') { $x.dropped = $true }
        elseif ($e.type -eq 'rate') { $x.rating = [string]$e.rating; $x.fix = if ($e.rating -eq 'fixed') { [string]$e.fix } else { $null } }
    }
    return $entries
}

function Get-SanWordCount([string]$t) { return @(($t -split '\s+') | Where-Object { $_ }).Count }

function Show-SanDatasetStats($cfg) {
    $all = @((Read-SanDataset).Values)
    $live = @($all | Where-Object { -not $_.dropped })
    $state = if (Test-SanDatasetOn $cfg) { 'collecting (/dataset off to pause)' } else { 'paused (/dataset on to collect)' }
    if ($live.Count -eq 0) {
        Write-Dim ('Your dataset is empty - {0}.' -f $state)
        Write-Dim 'Every chat adds to it. /good, /bad and /fix rate the last reply.'
        return
    }
    $good  = @($live | Where-Object { $_.rating -eq 'good' }).Count
    $bad   = @($live | Where-Object { $_.rating -eq 'bad' }).Count
    $fixed = @($live | Where-Object { $_.rating -eq 'fixed' }).Count
    $words = 0
    foreach ($x in $live) { foreach ($m in $x.messages) { if ($m.role -eq 'user') { $words += Get-SanWordCount ([string]$m.content) } } }
    $first = ($live | Select-Object -First 1).time.Substring(0, 10)
    $last  = ($live | Select-Object -Last 1).time.Substring(0, 10)
    $usable = $live.Count - $bad
    $pct = [Math]::Min(100, [int](100 * $usable / $DatasetGoal))
    $bar = ('#' * [int]($pct / 5)).PadRight(20, '-')
    Write-Dim ('Dataset: {0} exchanges, {1} to {2}' -f $live.Count, $first, $last)
    Write-Dim ('rated: {0} good, {1} fixed by you, {2} bad, {3} not rated yet' -f $good, $fixed, $bad, ($live.Count - $good - $fixed - $bad))
    Write-Dim ('your words in it: {0:N0}   (undone and left out: {1})' -f $words, ($all.Count - $live.Count))
    $src = @{}; foreach ($x in $live) { $k = if ($x.source -like '*practice*') { 'practice' } elseif ($x.source -like 'phone*') { 'phone' } else { 'pc' }; $src[$k] = 1 + [int]$src[$k] }
    Write-Dim ('from: {0} PC chats, {1} phone chats, {2} practice answers' -f [int]$src.pc, [int]$src.phone, [int]$src.practice)
    if (Get-Command Get-SanPracticeStreak -ErrorAction SilentlyContinue) {
        $streak = Get-SanPracticeStreak
        Write-Dim $(if ($streak -gt 0) { 'practice streak: {0} day(s) (/practice)' -f $streak } else { 'no practice streak yet: /practice takes about 5 minutes' })
    }
    Write-Dim ('[{0}] {1}% of ~{2} usable for a first fine-tune' -f $bar, $pct, $DatasetGoal)
    Write-Dim ('{0} - saved in SanChat\memory\dataset' -f $state)
}

# Scrub personal details before anything leaves as an export.
function Protect-SanDatasetText([string]$t) {
    $t = [regex]::Replace($t, 'AIza[0-9A-Za-z_\-]{30,}', '[API_KEY]')
    $t = [regex]::Replace($t, '\b(gh[pousr]_[0-9A-Za-z]{20,}|github_pat_[0-9A-Za-z_]{20,}|sk-[0-9A-Za-z_\-]{20,})', '[API_KEY]')
    $t = [regex]::Replace($t, '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}', '[EMAIL]')
    $t = [regex]::Replace($t, '\b(?:\d[ \-]?){12,18}\d\b', {                             # card numbers (Luhn check)
        param($m)
        $d = ($m.Value -replace '\D', '')
        $sum = 0; $alt = $false
        for ($i = $d.Length - 1; $i -ge 0; $i--) {
            $n = [int][string]$d[$i]
            if ($alt) { $n *= 2; if ($n -gt 9) { $n -= 9 } }
            $sum += $n; $alt = -not $alt
        }
        if ($sum % 10 -eq 0) { return '[NUMBER]' } else { return $m.Value }
    })
    $t = [regex]::Replace($t, '\b(?:\d{1,3}\.){3}\d{1,3}\b', '[IP]')
    # phone numbers: 9 to 15 digits with spaces, dashes or brackets; dates and versions are left alone
    $t = [regex]::Replace($t, '(?<![\w.])\+?\(?\d[\d \-()]{6,}\d(?![\w.])', {
        param($m)
        $v = $m.Value; $d = ($v -replace '\D', '').Length
        if ($d -lt 9 -or $d -gt 15 -or $v -match '^\d{4}-\d{2}-\d{2}') { return $v }
        return '[PHONE]'
    })
    $t = [regex]::Replace($t, '(?i)\b(password|passphrase|pwd|pin)\s*(is|:|=)\s*\S+', '$1 $2 [SECRET]')
    return $t
}

# /dataset export [good]: one training example per line, {"messages":[system, ..., user, assistant]}.
# Default: everything except bad and undone. good: only replies you marked good or fixed.
function Export-SanDataset($cfg, [string]$which) {
    $onlyGood = ($which -eq 'good')
    $all = @((Read-SanDataset).Values | Where-Object { -not $_.dropped -and $_.rating -ne 'bad' })
    if ($onlyGood) { $all = @($all | Where-Object { $_.rating -in @('good', 'fixed') }) }
    if ($all.Count -eq 0) { Write-Dim $(if ($onlyGood) { 'nothing rated good yet: /good after a reply you like' } else { 'nothing to export yet' }); return }
    $lines = New-Object System.Collections.ArrayList
    $sys = Protect-SanDatasetText ([string]$cfg.system_prompt)
    foreach ($x in $all) {
        $msgs = New-Object System.Collections.ArrayList
        if ($sys) { [void]$msgs.Add([ordered]@{ role = 'system'; content = $sys }) }
        foreach ($m in @($x.context) + @($x.messages)) { [void]$msgs.Add([ordered]@{ role = [string]$m.role; content = (Protect-SanDatasetText ([string]$m.content)) }) }
        if ($x.rating -eq 'fixed' -and $x.fix) {
            # your rewrite replaces San's whole reply
            while ($msgs.Count -gt 0 -and $msgs[$msgs.Count - 1].role -eq 'assistant') { $msgs.RemoveAt($msgs.Count - 1) }
            [void]$msgs.Add([ordered]@{ role = 'assistant'; content = (Protect-SanDatasetText $x.fix) })
        }
        [void]$lines.Add(([ordered]@{ messages = @($msgs) } | ConvertTo-Json -Compress -Depth 8))
    }
    New-Item -ItemType Directory -Force $DatasetExports | Out-Null
    $tag = if ($onlyGood) { 'good' } else { 'all' }
    $file = Join-Path $DatasetExports ('san-dataset-{0}-{1}.jsonl' -f $tag, (Get-Date -Format 'yyyy-MM-dd_HH-mm'))
    [IO.File]::WriteAllLines($file, [string[]]$lines, $Utf8NoBom)
    Write-Dim ('exported {0} examples: {1}' -f $lines.Count, $file)
    Write-Dim 'emails, phone numbers, keys and passwords are replaced with [EMAIL], [PHONE], [API_KEY]...'
    Write-Dim 'San''s replies come from Gemini: check Google''s terms before training a model on them.'
}

function Set-SanDatasetOn($cfg, [bool]$on) {
    $cfg.dataset = $on; Save-SanConfig $cfg
    Update-SanRateBar
    Write-Dim $(if ($on) { 'collecting: every chat adds to your dataset' } else { 'paused: chats are no longer added (what is there stays)' })
}

# Import chat/rate events synced from the phone into the drive's JSONL log (deduped). Returns count imported.
function Import-SanDatasetEvents($cfg, $events) {
    $events = @($events | Where-Object { $_ })
    if ($events.Count -eq 0) { return 0 }
    $have = Read-SanDataset
    $added = 0
    foreach ($e in $events) {
        $t = [string]$e.type
        if ($t -eq 'chat') {
            $id = [string]$e.id
            if (-not $id -or $have.Contains($id)) { continue }
            $msgs = @($e.messages | Where-Object { $_ } | ForEach-Object { [ordered]@{ role = [string]$_.role; content = [string]$_.content } })
            if ($msgs.Count -lt 2) { continue }
            $ctx = @($e.context | Where-Object { $_ } | ForEach-Object { [ordered]@{ role = [string]$_.role; content = [string]$_.content } })
            $src = if ($e.source) { [string]$e.source } else { 'phone' }
            $tm  = if ($e.time) { [string]$e.time } else { (Get-Date).ToString('s') }
            Add-SanDatasetLine ([ordered]@{ type = 'chat'; id = $id; time = $tm; source = $src; context = @($ctx); messages = @($msgs) })
            $have[$id] = @{ id = $id; rating = $null; fix = $null; dropped = $false }
            $added++
        } elseif ($t -eq 'rate') {
            $ref = [string]$e.ref; $rat = [string]$e.rating
            if (-not $ref -or -not $have.Contains($ref) -or $rat -notin @('good', 'bad', 'fixed')) { continue }
            $cur = $have[$ref]
            $fx = if ($rat -eq 'fixed') { [string]$e.fix } else { $null }
            if ($cur.rating -eq $rat -and $cur.fix -ceq $fx) { continue }
            $row = [ordered]@{ type = 'rate'; ref = $ref; time = $(if ($e.time) { [string]$e.time } else { (Get-Date).ToString('s') }); rating = $rat }
            if ($rat -eq 'fixed' -and $fx) { $row.fix = $fx }
            Add-SanDatasetLine $row
            $cur.rating = $rat; $cur.fix = $fx
            $added++
        }
    }
    return $added
}

# /dataset | /dataset on|off | /dataset export [good]
function Invoke-SanDatasetCommand($cfg, [string]$arg) {
    $arg = ([string]$arg).Trim()
    if (-not $arg) { Show-SanDatasetStats $cfg; return }
    if ($arg -eq 'on')  { Set-SanDatasetOn $cfg $true; return }
    if ($arg -eq 'off') { Set-SanDatasetOn $cfg $false; return }
    if ($arg -match '^export(\s+(\S+))?$') {
        $w = [string]$Matches[2]
        if ($w -and $w -ne 'good' -and $w -ne 'all') { Write-Dim 'usage: /dataset export [good]'; return }
        Export-SanDataset $cfg $w; return
    }
    Write-Dim 'usage: /dataset, /dataset on|off, /dataset export [good]'
}
