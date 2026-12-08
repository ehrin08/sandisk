# San Chat - API key lock. ASCII only.
# The key on the drive is encrypted with your passphrase: PBKDF2-SHA256 (200k rounds) -> AES-256-CBC
# + HMAC-SHA256 (encrypt-then-MAC, so a wrong passphrase is caught cleanly).
# "Remember this PC" keeps a copy protected by Windows (DPAPI, your account on this PC only),
# so you only type the passphrase on PCs you haven't trusted.

$script:KdfRounds = 200000

function Get-SanKeyMaterial([string]$pass, [byte[]]$salt) {
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes ($pass, $salt, $KdfRounds, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    try { return ,$kdf.GetBytes(64) } finally { $kdf.Dispose() }
}

function Get-SanMac([byte[]]$macKey, [byte[]]$iv, [byte[]]$data) {
    $h = New-Object System.Security.Cryptography.HMACSHA256 (,$macKey)
    try { return ,$h.ComputeHash([byte[]]($iv + $data)) } finally { $h.Dispose() }
}

# Encrypts bytes with a passphrase; returns @{ v; salt; iv; data; mac } (base64 strings).
function Protect-SanBytes([byte[]]$in, [string]$pass) {
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $salt = New-Object byte[] 16; $rng.GetBytes($salt)
    $km = Get-SanKeyMaterial $pass $salt
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.Key = [byte[]]$km[0..31]; $aes.GenerateIV()
        $enc = $aes.CreateEncryptor().TransformFinalBlock($in, 0, $in.Length)
        $mac = Get-SanMac ([byte[]]$km[32..63]) $aes.IV $enc
        return [pscustomobject]@{ v = 1; salt = [Convert]::ToBase64String($salt); iv = [Convert]::ToBase64String($aes.IV)
                                  data = [Convert]::ToBase64String($enc); mac = [Convert]::ToBase64String($mac) }
    } finally { $aes.Dispose(); $rng.Dispose() }
}

# The plain bytes, or $null if the passphrase is wrong or the data was changed.
function Unprotect-SanBytes($box, [string]$pass) {
    try {
        $salt = [Convert]::FromBase64String($box.salt); $iv = [Convert]::FromBase64String($box.iv)
        $data = [Convert]::FromBase64String($box.data); $mac = [Convert]::FromBase64String($box.mac)
        $km = Get-SanKeyMaterial $pass $salt
        $check = Get-SanMac ([byte[]]$km[32..63]) $iv $data
        if ($mac.Length -ne 32) { return $null }
        $diff = 0; for ($i = 0; $i -lt 32; $i++) { $diff = $diff -bor ($check[$i] -bxor $mac[$i]) }   # constant-time compare
        if ($diff -ne 0) { return $null }
        $aes = [System.Security.Cryptography.Aes]::Create()
        try {
            $aes.Key = [byte[]]$km[0..31]; $aes.IV = $iv
            return ,$aes.CreateDecryptor().TransformFinalBlock($data, 0, $data.Length)
        } finally { $aes.Dispose() }
    } catch { return $null }
}

function Protect-SanSecret([string]$plain, [string]$pass) { return (Protect-SanBytes ([Text.Encoding]::UTF8.GetBytes($plain)) $pass) }

# The plain secret, or $null if the passphrase is wrong or the data was changed.
function Unprotect-SanSecret($box, [string]$pass) {
    $b = Unprotect-SanBytes $box $pass
    if ($null -eq $b) { return $null }
    return [Text.Encoding]::UTF8.GetString($b)
}

# ---------- remember this PC (DPAPI) ----------
function Get-SanPcKeyPath($box) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fp = -join ($sha.ComputeHash([Convert]::FromBase64String($box.salt))[0..5] | ForEach-Object { $_.ToString('x2') })
    $sha.Dispose()
    $base = if ($env:SANCHAT_PCKEYDIR) { $env:SANCHAT_PCKEYDIR } else { Join-Path $env:LOCALAPPDATA 'SanChat' }
    return (Join-Path $base "key-$fp.dat")
}

function Save-SanPcKey($box, [string]$plain) {
    Add-Type -AssemblyName System.Security
    $p = Get-SanPcKeyPath $box
    New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null
    $blob = [System.Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($plain), [Convert]::FromBase64String($box.salt), 'CurrentUser')
    [IO.File]::WriteAllBytes($p, $blob)
}

function Read-SanPcKey($box) {
    try {
        Add-Type -AssemblyName System.Security
        $p = Get-SanPcKeyPath $box
        if (-not (Test-Path $p)) { return $null }
        $plain = [System.Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($p), [Convert]::FromBase64String($box.salt), 'CurrentUser')
        return [Text.Encoding]::UTF8.GetString($plain)
    } catch { return $null }
}

function Remove-SanPcKey($box) {
    $p = Get-SanPcKeyPath $box
    if (Test-Path $p) { Remove-Item $p -Force; return $true }
    return $false
}

# ---------- prompts ----------
function Read-SanSecretLine([string]$label) {
    $secure = Read-Host ('  ' + $label) -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Test-SanKeyLocked($cfg) { return [bool]($cfg.PSObject.Properties.Name -contains 'api_key_enc' -and $cfg.api_key_enc) }

# Puts the usable key in $cfg.api_key (memory only). Returns $false if it stays locked.
function Unlock-SanApiKey($cfg) {
    if (-not (Test-SanKeyLocked $cfg)) { return [bool]$cfg.api_key }
    $box = $cfg.api_key_enc
    $k = Read-SanPcKey $box
    if ($k) { $cfg.api_key = $k; return $true }
    Write-Host '  Your API key is locked.' -ForegroundColor Yellow
    for ($try = 1; $try -le 3; $try++) {
        $pass = Read-SanSecretLine 'Passphrase'
        if (-not $pass) { return $false }
        $k = Unprotect-SanSecret $box $pass
        if ($k) {
            $cfg.api_key = $k
            if (-not (Test-SanBorrowedPc) -and (Confirm-San 'Remember on this PC (only for your Windows account)?')) { Save-SanPcKey $box $k; Write-Dim 'remembered.' }
            return $true
        }
        Write-Host '  Wrong passphrase.' -ForegroundColor Red
    }
    return $false
}

function Lock-SanApiKey($cfg) {
    if (-not $cfg.api_key) { Write-Dim 'No key to lock yet. Use /key first.'; return }
    if (Test-SanKeyLocked $cfg) { Write-Dim 'Already locked. /lock off to remove the lock, /forgetpc to forget this PC.'; return }
    Write-Dim 'Pick a passphrase. Without it, the key cannot be recovered (you can always make a new key).'
    $a = Read-SanSecretLine 'New passphrase (8+ characters)'
    if ($a.Length -lt 8) { Write-Dim 'Too short, not locked.'; return }
    $b = Read-SanSecretLine 'Type it again'
    if ($a -ne $b) { Write-Dim "They don't match, not locked."; return }
    $box = Protect-SanSecret $cfg.api_key $a
    if (-not ($cfg.PSObject.Properties.Name -contains 'api_key_enc')) { $cfg | Add-Member -NotePropertyName api_key_enc -NotePropertyValue $null }
    $cfg.api_key_enc = $box
    Save-SanConfig $cfg            # writes api_key = "" because the lock is set
    Write-Host '  Key locked. config.json no longer contains it in plain text.' -ForegroundColor Green
    if (-not (Test-SanBorrowedPc) -and (Confirm-San 'Remember on this PC (only for your Windows account)?')) { Save-SanPcKey $box $cfg.api_key; Write-Dim 'remembered.' }
}

function Unlock-SanApiKeyForGood($cfg) {
    if (-not (Test-SanKeyLocked $cfg)) { Write-Dim 'The key is not locked.'; return }
    $pass = Read-SanSecretLine 'Passphrase'
    $k = Unprotect-SanSecret $cfg.api_key_enc $pass
    if (-not $k) { Write-Host '  Wrong passphrase.' -ForegroundColor Red; return }
    [void](Remove-SanPcKey $cfg.api_key_enc)
    $cfg.PSObject.Properties.Remove('api_key_enc')
    $cfg.api_key = $k
    Save-SanConfig $cfg
    Write-Dim 'Lock removed. The key is stored in plain text in config.json again.'
}

function Remove-SanPcTrust($cfg) {
    if ((Get-Command Remove-SanBackupPass -ErrorAction SilentlyContinue) -and (Remove-SanBackupPass)) { Write-Dim 'This PC forgot the auto-backup passphrase.' }
    if ((Get-Command Remove-SanSyncPass -ErrorAction SilentlyContinue) -and (Remove-SanSyncPass)) { Write-Dim 'This PC forgot the phone sync passphrase.' }
    if (-not (Test-SanKeyLocked $cfg)) { Write-Dim 'The key is not locked, so there is no key to forget.'; return }
    if (Remove-SanPcKey $cfg.api_key_enc) { Write-Dim 'This PC no longer remembers your key. Next start asks for the passphrase.' }
    else { Write-Dim "This PC wasn't remembering it." }
}

# /key: new key; if locked, it's encrypted again with the same passphrase.
function Set-SanApiKey($cfg) {
    $k = Read-ApiKey
    if (-not $k) { return }
    if (Test-SanKeyLocked $cfg) {
        $pass = Read-SanSecretLine 'Your passphrase (to lock the new key)'
        if (-not (Unprotect-SanSecret $cfg.api_key_enc $pass)) { Write-Host '  Wrong passphrase, key not changed.' -ForegroundColor Red; return }
        $hadPc = [bool](Read-SanPcKey $cfg.api_key_enc)
        [void](Remove-SanPcKey $cfg.api_key_enc)
        $cfg.api_key_enc = Protect-SanSecret $k $pass
        if ($hadPc) { Save-SanPcKey $cfg.api_key_enc $k }
    }
    $cfg.api_key = $k
    Save-SanConfig $cfg
    Write-Dim 'key saved.'
}
