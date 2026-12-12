# San Chat - sync with San on your phone (the web app). ASCII only.
# Memory facts, reminders, notes and the recent conversation live in one secret GitHub Gist, encrypted
# with your sync passphrase (same PBKDF2 -> AES-256-CBC + HMAC box as the key lock, see secure.ps1),
# so GitHub only ever stores ciphertext. Changes on both sides are merged against the last synced copy
# (memory\sync-base.json): something deleted on one side stays deleted, something added on either side is kept.

$script:SyncBasePath  = Join-Path $MemDir 'sync-base.json'
$script:SyncFile      = 'san-sync.json'
$script:SyncEntropy   = [Text.Encoding]::ASCII.GetBytes('san-sync-pass')
$script:SyncPass      = $null          # the passphrase, for this run only
$script:SyncClient    = $null
$script:SanPhoneUrl   = 'https://ehrin08.github.io/sandisk/'

function Test-SanSyncOn($cfg) {
    return [bool]($cfg.PSObject.Properties.Name -contains 'sync_gist' -and $cfg.sync_gist -and $cfg.sync_token_enc)
}

# ---------- passphrase remembered on this PC (DPAPI) ----------
function Get-SanSyncPassPath { return (Join-Path (Join-Path $env:LOCALAPPDATA 'SanChat') 'sync-pass.dat') }
function Save-SanSyncPass([string]$pass) {
    Add-Type -AssemblyName System.Security
    $p = Get-SanSyncPassPath
    New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null
    [IO.File]::WriteAllBytes($p, [System.Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($pass), $SyncEntropy, 'CurrentUser'))
}
function Read-SanSyncPass {
    try {
        Add-Type -AssemblyName System.Security
        $p = Get-SanSyncPassPath
        if (-not (Test-Path $p)) { return $null }
        return [Text.Encoding]::UTF8.GetString([System.Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($p), $SyncEntropy, 'CurrentUser'))
    } catch { return $null }
}
function Remove-SanSyncPass { $p = Get-SanSyncPassPath; if (Test-Path $p) { Remove-Item $p -Force; return $true }; return $false }

# The GitHub token, or $null. Asks for the passphrase unless -Quiet (then only a remembered one is used).
function Get-SanSyncToken($cfg, [switch]$Quiet) {
    if ($script:SyncPass) { $t = Unprotect-SanSecret $cfg.sync_token_enc $script:SyncPass; if ($t) { return $t } }
    $p = Read-SanSyncPass
    if ($p) { $t = Unprotect-SanSecret $cfg.sync_token_enc $p; if ($t) { $script:SyncPass = $p; return $t } }
    if ($Quiet) { return $null }
    for ($try = 1; $try -le 3; $try++) {
        $p = Read-SanSecretLine 'Sync passphrase'
        if (-not $p) { return $null }
        $t = Unprotect-SanSecret $cfg.sync_token_enc $p
        if ($t) {
            $script:SyncPass = $p
            if (-not (Test-SanBorrowedPc) -and (Confirm-San 'Remember the sync passphrase on this PC (your Windows account only)?')) { Save-SanSyncPass $p; Write-Dim 'remembered.' }
            return $t
        }
        Write-Host '  Wrong passphrase.' -ForegroundColor Red
    }
    return $null
}

# ---------- GitHub Gist ----------
function Invoke-SanGist([string]$method, [string]$path, $body, [string]$token) {
    if (-not $script:SyncClient) {
        $script:SyncClient = New-Object System.Net.Http.HttpClient
        $script:SyncClient.Timeout = [TimeSpan]::FromSeconds(20)
    }
    $req = New-Object System.Net.Http.HttpRequestMessage ((New-Object System.Net.Http.HttpMethod $method), ('https://api.github.com' + $path))
    $req.Headers.Add('Authorization', 'Bearer ' + $token)
    $req.Headers.Add('Accept', 'application/vnd.github+json')
    $req.Headers.Add('User-Agent', 'SanChat')
    $req.Headers.Add('X-GitHub-Api-Version', '2022-11-28')
    if ($null -ne $body) {
        $req.Content = New-Object System.Net.Http.ByteArrayContent (,$Utf8NoBom.GetBytes(($body | ConvertTo-Json -Depth 12 -Compress)))
        $req.Content.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue 'application/json'
    }
    try { $resp = $script:SyncClient.SendAsync($req).Result }
    catch { return @{ ok = $false; error = "couldn't reach GitHub (no internet?)" } }
    $raw = $Utf8NoBom.GetString($resp.Content.ReadAsByteArrayAsync().Result)
    $json = $null; try { $json = $raw | ConvertFrom-Json } catch {}
    if ($resp.IsSuccessStatusCode) { return @{ ok = $true; json = $json } }
    $code = [int]$resp.StatusCode
    $why = switch ($code) {
        401 { 'GitHub says the token is wrong or expired. Run /sync setup with a new one.' }
        403 { 'GitHub refused it: the token needs the "gist" permission.' }
        404 { "GitHub can't find the sync gist (deleted, or the token belongs to another account)." }
        default { 'GitHub error {0}: {1}' -f $code, $(if ($json -and $json.message) { $json.message } else { $resp.ReasonPhrase }) }
    }
    return @{ ok = $false; error = $why }
}

# The decrypted sync data from the gist: @{ ok; data } (data $null if the gist has no San data yet).
function Read-SanSyncRemote($cfg, [string]$token, [string]$pass) {
    $r = Invoke-SanGist 'GET' ('/gists/' + $cfg.sync_gist) $null $token
    if (-not $r.ok) { return $r }
    $f = $r.json.files.$SyncFile
    if (-not $f) { return @{ ok = $true; data = $null } }
    $content = [string]$f.content
    if ($f.truncated) {
        try { $content = $Utf8NoBom.GetString($script:SyncClient.GetByteArrayAsync([string]$f.raw_url).Result) } catch { return @{ ok = $false; error = "couldn't download the sync file" } }
    }
    $box = $null; try { $box = $content | ConvertFrom-Json } catch {}
    if (-not $box -or -not $box.data) { return @{ ok = $true; data = $null } }
    $plain = Unprotect-SanSecret $box $pass
    if (-not $plain) { return @{ ok = $false; error = "the sync passphrase doesn't open the data in the gist" } }
    return @{ ok = $true; data = (ConvertTo-SanHashtable ($plain | ConvertFrom-Json)) }
}

function Write-SanSyncRemote($cfg, [string]$token, [string]$pass, $data) {
    $box = Protect-SanSecret ($data | ConvertTo-Json -Depth 12 -Compress) $pass
    $box | Add-Member -NotePropertyName app -NotePropertyValue 'san-sync'
    $files = @{}; $files[$SyncFile] = @{ content = ($box | ConvertTo-Json -Compress) }
    return (Invoke-SanGist 'PATCH' ('/gists/' + $cfg.sync_gist) @{ files = $files } $token)
}

# ---------- local data ----------
function Get-SanNoteLines {
    $p = Join-Path $Here 'notes.txt'
    if (-not (Test-Path $p)) { return ,@() }
    return ,@([IO.File]::ReadAllLines($p, $Utf8NoBom) | Where-Object { $_.Trim() })
}

function Get-SanSyncLocal($cfg) {
    $recentAt = if (Test-Path $RecentPath) { (Get-Item $RecentPath).LastWriteTimeUtc.ToString('o') } else { '' }
    $rem = foreach ($r in (Get-SanReminders)) { if ($r) { @{ id = [string]$r.id; due = [string]$r.due; text = [string]$r.text; made = [string]$r.made; done = [bool]$r.done } } }
    # (assign first: these return ,@(...), which @() would wrap as one item)
    $facts = Get-MemoryFacts; $notes = Get-SanNoteLines; $turns = Read-JsonArray $RecentPath
    return @{
        facts = @($facts | ForEach-Object { [string]$_ })
        reminders = @($rem | Where-Object { $_ })
        notes = @($notes | ForEach-Object { [string]$_ })
        recent = @{ at = $recentAt; turns = @($turns) }
    }
}

# Three-way merge of two lists against the last synced one. $key turns an item into its identity.
function Merge-SanSyncList($base, $local, $remote, [scriptblock]$key) {
    $inBase = @{}; foreach ($x in @($base)) { if ($null -ne $x) { $inBase[(& $key $x)] = $true } }
    $inLocal = @{}; foreach ($x in @($local)) { if ($null -ne $x) { $inLocal[(& $key $x)] = $x } }
    $inRemote = @{}; foreach ($x in @($remote)) { if ($null -ne $x) { $inRemote[(& $key $x)] = $x } }
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($x in (@($remote) + @($local))) {
        if ($null -eq $x) { continue }
        $k = & $key $x
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        if ($inBase.ContainsKey($k) -and (-not $inLocal.ContainsKey($k) -or -not $inRemote.ContainsKey($k))) { continue }   # deleted on one side
        [void]$out.Add($x)
    }
    return ,$out.ToArray()
}

function Merge-SanSyncData($base, $local, $remote) {
    if (-not $base) { $base = @{ facts = @(); reminders = @(); notes = @() } }
    if (-not $remote) { $remote = @{ facts = @(); reminders = @(); notes = @(); recent = @{ at = ''; turns = @() } } }
    $facts = Merge-SanSyncList $base.facts $local.facts $remote.facts { param($f) ([string]$f).ToLowerInvariant() }
    if ($facts.Count -gt 50) { $facts = $facts[($facts.Count - 50)..($facts.Count - 1)] }
    $notes = Merge-SanSyncList $base.notes $local.notes $remote.notes { param($n) [string]$n }
    $rem = Merge-SanSyncList $base.reminders $local.reminders $remote.reminders { param($r) [string]$r.id }
    $doneIds = @{}
    foreach ($r in (@($local.reminders) + @($remote.reminders))) { if ($r -and $r.done) { $doneIds[[string]$r.id] = $true } }
    $rem = @($rem | ForEach-Object { $c = @{}; foreach ($k in $_.Keys) { $c[$k] = $_[$k] }; if ($doneIds[[string]$c.id]) { $c.done = $true }; $c })
    $la = [string]$local.recent.at; $ra = [string]$remote.recent.at
    $recent = if ($ra -and (-not $la -or ([datetime]$ra).ToUniversalTime() -gt ([datetime]$la).ToUniversalTime())) { $remote.recent } else { $local.recent }
    return @{ facts = @($facts); notes = @($notes); reminders = @($rem); recent = $recent }
}

function Save-SanSyncLocal($cfg, $merged, $local) {
    $sameFacts = (@($merged.facts) -join "`n") -ceq (@($local.facts) -join "`n")
    if (-not $sameFacts) { Write-JsonArray $FactsPath @($merged.facts) }
    if ((@($merged.notes) -join "`n") -cne (@($local.notes) -join "`n")) {
        $txt = if (@($merged.notes).Count) { (@($merged.notes) -join "`r`n") + "`r`n" } else { '' }
        [IO.File]::WriteAllText((Join-Path $Here 'notes.txt'), $txt, $Utf8NoBom)
    }
    Save-SanReminders @($merged.reminders)
    if ([string]$merged.recent.at -ne [string]$local.recent.at) {
        Write-JsonArray $RecentPath @($merged.recent.turns)
        if ($merged.recent.at) { (Get-Item $RecentPath).LastWriteTimeUtc = ([datetime]$merged.recent.at).ToUniversalTime() }
    }
}

# What the phone needs to sound like San on this drive.
function Get-SanSyncSettings($cfg) {
    return @{ bot_name = [string]$cfg.bot_name; system_prompt = [string]$cfg.system_prompt; model = [string]$cfg.model
              fallback_models = @($cfg.fallback_models); fast_model = [string]$cfg.fast_model; weather_city = [string]$cfg.weather_city
              dataset = [bool]$cfg.dataset }
}

# One full sync. Returns @{ ok; summary } or @{ ok=$false; error }.
function Invoke-SanSyncNow($cfg, [switch]$Quiet) {
    if (-not (Test-SanSyncOn $cfg)) { return @{ ok = $false; error = 'sync is not set up (/sync setup)' } }
    $token = Get-SanSyncToken $cfg -Quiet:$Quiet
    if (-not $token) { return @{ ok = $false; error = 'sync is locked (type /sync to unlock it)'; locked = $true } }
    $remote = Read-SanSyncRemote $cfg $token $script:SyncPass
    if (-not $remote.ok) { return $remote }
    $local = Get-SanSyncLocal $cfg
    $base = Read-JsonObject $SyncBasePath
    $merged = Merge-SanSyncData $base $local $remote.data
    Save-SanSyncLocal $cfg $merged $local
    $gotD = 0
    $acked = @($remote.data.dataset_acked | Where-Object { $_ })
    $inbox = @($remote.data.dataset_inbox | Where-Object { $_ })
    if ($inbox.Count -gt 0) {
        if ((Test-SanDatasetOn $cfg) -and (Get-Command Import-SanDatasetEvents -ErrorAction SilentlyContinue)) {
            $gotD = Import-SanDatasetEvents $cfg $inbox
        }
        $newAcks = @($inbox | ForEach-Object { if ($_.eid) { [string]$_.eid } } | Where-Object { $_ })
        $acked = @($acked + $newAcks | Select-Object -Unique)
        if ($acked.Count -gt 200) { $acked = $acked[($acked.Count - 200)..($acked.Count - 1)] }
    }
    $pcLabel = $env:COMPUTERNAME
    try { $l = Get-SanPcLabel (Get-SanPcInfo); if ($l) { $pcLabel = $l } } catch {}
    $data = @{ v = 1; updated = (Get-Date).ToUniversalTime().ToString('o'); by = ('PC ' + $pcLabel)
               facts = $merged.facts; notes = $merged.notes; reminders = $merged.reminders; recent = $merged.recent
               settings = (Get-SanSyncSettings $cfg); dataset_inbox = @(); dataset_acked = @($acked) }
    $w = Write-SanSyncRemote $cfg $token $script:SyncPass $data
    if (-not $w.ok) { return $w }
    Write-JsonObject $SyncBasePath @{ facts = $merged.facts; notes = $merged.notes; reminders = $merged.reminders }
    $hadF = @{}; foreach ($f in $local.facts) { $hadF[([string]$f).ToLowerInvariant()] = $true }
    $gotF = @($merged.facts | Where-Object { -not $hadF[([string]$_).ToLowerInvariant()] }).Count
    $hadN = @{}; foreach ($n in $local.notes) { $hadN[[string]$n] = $true }
    $gotN = @($merged.notes | Where-Object { -not $hadN[[string]$_] }).Count
    $bits = @()
    if ($gotF -gt 0) { $bits += "$gotF new memory fact(s)" }
    if ($gotN -gt 0) { $bits += "$gotN new note(s)" }
    if ($gotD -gt 0) { $bits += "$gotD phone training item(s)" }
    if ([string]$merged.recent.at -ne [string]$local.recent.at) { $bits += 'the newer conversation from your phone' }
    $from = if ($remote.data -and $remote.data.by) { [string]$remote.data.by } else { '' }
    return @{ ok = $true; summary = $(if ($bits.Count) { 'got ' + ($bits -join ', ') } else { 'everything was already in step' }); from = $from; gotRecent = ([string]$merged.recent.at -ne [string]$local.recent.at) }
}

# ---------- setup ----------
function Invoke-SanSyncSetup($cfg) {
    if (Test-SanBorrowedPc) { Write-Dim 'Not on a borrowed PC: set up sync on your own PC.'; return }
    Write-Dim 'Sync keeps memory, reminders, notes and the latest chat the same here and on your phone.'
    Write-Dim 'It is stored in a secret GitHub Gist, encrypted with a passphrase you pick, so GitHub only sees gibberish.'
    Write-Dim '1. Make a GitHub token that can only touch gists (opening the page in your browser):'
    $url = 'https://github.com/settings/tokens/new?scopes=gist&description=San%20sync'
    Write-Dim ('   ' + $url)
    if (Confirm-San 'Open that page now?') { Start-Process $url }
    Write-Dim '   Pick an expiry, click "Generate token", copy it.'
    $token = (Read-SanSecretLine 'GitHub token').Trim()
    if (-not $token) { Write-Dim 'No token, sync not set up.'; return }
    $me = Invoke-SanGist 'GET' '/user' $null $token
    if (-not $me.ok) { Write-Host ('  ' + $me.error) -ForegroundColor Red; return }
    Write-Dim ('token works (GitHub user {0}).' -f $me.json.login)

    Write-Dim '2. If your phone (or another drive) already set up sync, paste its gist id; otherwise press Enter.'
    Write-Host -NoNewline '  Gist id: ' -ForegroundColor Yellow
    $gist = ([string](Read-SanLine)).Trim()
    if ($gist -match '([0-9a-f]{20,})/?$') { $gist = $Matches[1] }

    if ($gist) {
        $pass = Read-SanSecretLine 'Sync passphrase (the one you picked on the phone)'
        $tmp = [pscustomobject]@{ sync_gist = $gist }
        $r = Read-SanSyncRemote $tmp $token $pass
        if (-not $r.ok) { Write-Host ('  ' + $r.error) -ForegroundColor Red; return }
    } else {
        Write-Dim '3. Pick a sync passphrase. You type the same one on your phone.'
        $pass = Read-SanSecretLine 'New sync passphrase (8+ characters)'
        if ($pass.Length -lt 8) { Write-Dim 'Too short, sync not set up.'; return }
        if ((Read-SanSecretLine 'Type it again') -ne $pass) { Write-Dim "They don't match, sync not set up."; return }
        $files = @{}; $files[$SyncFile] = @{ content = '{"app":"san-sync"}' }
        $c = Invoke-SanGist 'POST' '/gists' @{ description = 'San sync (encrypted)'; public = $false; files = $files } $token
        if (-not $c.ok) { Write-Host ('  ' + $c.error) -ForegroundColor Red; return }
        $gist = [string]$c.json.id
    }
    foreach ($n in 'sync_gist', 'sync_token_enc') { if (-not ($cfg.PSObject.Properties.Name -contains $n)) { $cfg | Add-Member -NotePropertyName $n -NotePropertyValue $null } }
    $cfg.sync_gist = $gist
    $cfg.sync_token_enc = Protect-SanSecret $token $pass
    Save-SanConfig $cfg
    Remove-Item $SyncBasePath -Force -ErrorAction SilentlyContinue
    $script:SyncPass = $pass
    if (Confirm-San 'Remember the sync passphrase on this PC (your Windows account only)?') { Save-SanSyncPass $pass; Write-Dim 'remembered: San syncs by itself when it opens and closes here.' }
    $s = Invoke-SanSyncNow $cfg
    if ($s.ok) { Write-Host ('  Sync is on. ' + $s.summary + '.') -ForegroundColor Green } else { Write-Host ('  ' + $s.error) -ForegroundColor Red }
    Write-Dim 'Next: /sync phone makes a link that sets up San on your phone in one tap.'
}

# A link with the API key, token and gist id, encrypted with the sync passphrase, in the URL #fragment
# (browsers never send the fragment to the server). The phone asks for the passphrase to open it.
function New-SanPhoneLink($cfg) {
    if (-not (Test-SanSyncOn $cfg)) { Write-Dim 'Set up sync first: /sync setup'; return }
    $token = Get-SanSyncToken $cfg
    if (-not $token) { return }
    $pair = @{ k = [string]$cfg.api_key; t = $token; g = [string]$cfg.sync_gist } | ConvertTo-Json -Compress
    $box = Protect-SanSecret $pair $script:SyncPass
    $b64 = [Convert]::ToBase64String($Utf8NoBom.GetBytes(($box | ConvertTo-Json -Compress))).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    $link = $SanPhoneUrl + '#pair=' + $b64
    try { Set-SanClipboard $link; $copied = $true } catch { $copied = $false }
    Write-Host ''
    Write-Host ('  ' + $link) -ForegroundColor Cyan
    Write-Host ''
    if ($copied) { Write-Dim 'Copied. Send it to yourself (email, chat to yourself), open it on your phone, type the sync passphrase.' }
    Write-Dim 'It holds your Gemini key and GitHub token, locked with the sync passphrase. Only share it with yourself.'
    Write-Dim 'Then in your phone browser: Share / menu -> "Add to Home screen" so San opens like an app.'
}

function Disable-SanSync($cfg) {
    if (-not (Test-SanSyncOn $cfg)) { Write-Dim 'Sync is already off.'; return }
    if (-not (Confirm-San 'Turn sync off on this drive? (the gist and your phone are left as they are)')) { return }
    $cfg.PSObject.Properties.Remove('sync_gist'); $cfg.PSObject.Properties.Remove('sync_token_enc')
    Save-SanConfig $cfg
    [void](Remove-SanSyncPass)
    Remove-Item $SyncBasePath -Force -ErrorAction SilentlyContinue
    $script:SyncPass = $null
    Write-Dim 'Sync is off. To delete the data on GitHub too, delete the gist at https://gist.github.com'
}

# /sync [setup|phone|off]
function Invoke-SanSyncCommand($cfg, [string]$arg, $history) {
    $arg = ([string]$arg).Trim().ToLower()
    if ($arg -eq 'setup') { Invoke-SanSyncSetup $cfg; return }
    if ($arg -eq 'phone') { New-SanPhoneLink $cfg; return }
    if ($arg -eq 'off') { Disable-SanSync $cfg; return }
    if ($arg) { Write-Dim 'usage: /sync [setup|phone|off]'; return }
    if (-not (Test-SanSyncOn $cfg)) { Write-Dim 'Sync with your phone is not set up yet. Type /sync setup.'; return }
    Write-Dim 'syncing...'
    $s = Invoke-SanSyncNow $cfg
    if (-not $s.ok) { Write-Host ('  ' + $s.error) -ForegroundColor Red; return }
    Write-Dim ('synced: ' + $s.summary + '.')
    if ($s.gotRecent -and $history) {
        $history.Clear()
        foreach ($t in (Read-JsonArray $RecentPath)) { [void]$history.Add($t) }
        Write-Dim 'picked up the conversation from your phone.'
    }
}

# Quiet sync when San opens or closes: only if the passphrase is remembered on this PC.
function Invoke-SanAutoSync($cfg, [switch]$Closing) {
    if (-not (Test-SanSyncOn $cfg) -or (Test-SanBorrowedPc)) { return $null }
    if (-not $script:SyncPass -and -not (Read-SanSyncPass)) {
        if (-not $Closing) { Write-Dim 'phone sync is locked on this PC: /sync to unlock it.' }
        return $null
    }
    $s = Invoke-SanSyncNow $cfg -Quiet
    if (-not $s.ok) { Write-Dim ('phone sync skipped: ' + $s.error); return $s }
    if (-not $Closing -and $s.summary -ne 'everything was already in step') { Write-Dim ('phone sync: ' + $s.summary + '.') }
    return $s
}
