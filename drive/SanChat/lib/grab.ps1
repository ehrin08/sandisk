# San Chat - /clip (ask about the clipboard) and /grab (ask about a file, or copy it onto the drive). ASCII only.

$script:SanTextExt = '\.(txt|md|markdown|csv|tsv|json|xml|ya?ml|ini|cfg|conf|log|ps1|psm1|psd1|bat|cmd|sh|py|js|mjs|ts|tsx|jsx|html?|css|scss|c|h|cpp|hpp|cs|java|kt|go|rs|rb|php|sql|lua|swift|r|toml|env|reg|srt|vtt)$'
$script:SanImageExt = '\.(png|jpe?g|gif|bmp|webp|tiff?)$'
$script:SanTextCap = 30000          # characters of text sent along
$script:SanPdfCap = 15MB
$script:SanGrabAsk = 500MB          # /grab save asks first above this

# A path typed after a command: "quoted path" rest, or the longest prefix that exists (paths with spaces).
function Split-SanPathArg([string]$arg) {
    $arg = ([string]$arg).Trim()
    if (-not $arg) { return $null }
    if ($arg.StartsWith('"')) {
        $end = $arg.IndexOf('"', 1)
        if ($end -gt 0) { return @{ path = $arg.Substring(1, $end - 1); rest = $arg.Substring($end + 1).Trim() } }
        return @{ path = $arg.Trim('"'); rest = '' }
    }
    $words = $arg -split ' '
    for ($n = $words.Count; $n -ge 1; $n--) {
        $p = ($words[0..($n - 1)] -join ' ')
        if (Test-Path -LiteralPath $p) { return @{ path = $p; rest = (@($words | Select-Object -Skip $n) -join ' ').Trim() } }
    }
    return @{ path = $words[0]; rest = (@($words | Select-Object -Skip 1) -join ' ').Trim() }
}

function Test-SanLooksText([string]$path) {
    try {
        $fs = [IO.File]::OpenRead($path)
        try { $buf = New-Object byte[] 4096; $n = $fs.Read($buf, 0, 4096) } finally { $fs.Dispose() }
        for ($i = 0; $i -lt $n; $i++) { if ($buf[$i] -eq 0) { return $false } }
        return $true
    } catch { return $false }
}

function Get-SanCappedText([string]$text) {
    if ($text.Length -le $SanTextCap) { return @{ text = $text; cut = $false } }
    return @{ text = $text.Substring(0, $SanTextCap); cut = $true }
}

function ConvertFrom-SanImageFile([string]$path) {
    Add-Type -AssemblyName System.Drawing
    $img = [Drawing.Image]::FromFile($path)
    try { $bmp = New-Object Drawing.Bitmap $img } finally { $img.Dispose() }
    return (ConvertTo-SanJpeg $bmp)
}

# One file -> @{ turn; note } or @{ error }
function New-SanFileTurn([string]$path, [string]$question) {
    $path = [Environment]::ExpandEnvironmentVariables(([string]$path).Trim().Trim('"'))
    if (-not $path) { return @{ error = 'usage: /grab <file> [question]   or   /grab save <file or folder>' } }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        if (Test-Path -LiteralPath $path -PathType Container) { return @{ error = 'that is a folder; pick a file (or /grab save to copy the folder to the drive)' } }
        return @{ error = "can't find $path" }
    }
    $f = Get-Item -LiteralPath $path -Force
    $name = $f.Name
    if (-not $question) { $question = 'Here is a file. Tell me briefly what it is and anything important in it.' }
    if ($name -match $SanImageExt) {
        try { $shot = ConvertFrom-SanImageFile $f.FullName } catch { return @{ error = "couldn't open that image" } }
        return @{ note = ('[{0}, {1}x{2}]' -f $name, $shot.width, $shot.height)
                  turn = @{ role = 'user'; parts = @(@{ text = ('{0} (file: {1})' -f $question, $name) }, @{ inlineData = @{ mimeType = $shot.mime; data = $shot.data } }) } }
    }
    if ($name -match '\.pdf$') {
        if ($f.Length -gt $SanPdfCap) { return @{ error = ('that PDF is {0:N0} MB; I can read up to {1:N0} MB' -f ($f.Length / 1MB), ($SanPdfCap / 1MB)) } }
        $data = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.FullName))
        return @{ note = ('[{0}, {1:N1} MB PDF]' -f $name, ($f.Length / 1MB))
                  turn = @{ role = 'user'; parts = @(@{ text = ('{0} (file: {1})' -f $question, $name) }, @{ inlineData = @{ mimeType = 'application/pdf'; data = $data } }) } }
    }
    if ($name -match $SanTextExt -or (Test-SanLooksText $f.FullName)) {
        try { $raw = [IO.File]::ReadAllText($f.FullName) } catch { return @{ error = "couldn't read that file: $($_.Exception.Message)" } }
        $c = Get-SanCappedText $raw
        $tail = if ($c.cut) { "`n[... cut: only the first $SanTextCap characters were sent]" } else { '' }
        $note = if ($c.cut) { '[{0}, first {1:N0} of {2:N0} characters]' -f $name, $SanTextCap, $raw.Length } else { '[{0}, {1:N0} characters]' -f $name, $raw.Length }
        return @{ note = $note; turn = @{ role = 'user'; parts = @(@{ text = ("{0}`n`n--- file: {1} ---`n{2}{3}" -f $question, $name, $c.text, $tail) }) } }
    }
    return @{ error = "I can read text, code, images and PDFs, not $($f.Extension) files. (/grab save copies it onto the drive.)" }
}

# /clip [question]: image, copied files, or text on the clipboard -> @{ turn; note } or @{ error }
function New-SanClipTurn([string]$question) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if ([Windows.Forms.Clipboard]::ContainsImage()) {
        $img = [Windows.Forms.Clipboard]::GetImage()
        if ($img) {
            $bmp = New-Object Drawing.Bitmap $img; $img.Dispose()
            $shot = ConvertTo-SanJpeg $bmp
            $shot.what = 'clipboard image'
            return @{ note = ('[clipboard image, {0}x{1}]' -f $shot.width, $shot.height); turn = (New-SanImageTurn $shot $question) }
        }
    }
    if ([Windows.Forms.Clipboard]::ContainsFileDropList()) {
        $files = @([Windows.Forms.Clipboard]::GetFileDropList())
        $r = New-SanFileTurn $files[0] $question
        if ($files.Count -gt 1 -and -not $r.error) { $r.note += (' (first of {0} copied files)' -f $files.Count) }
        return $r
    }
    if ([Windows.Forms.Clipboard]::ContainsText()) {
        $raw = [Windows.Forms.Clipboard]::GetText()
        if ($raw.Trim()) {
            if (-not $question) { $question = 'Here is something I copied. Explain it, or tell me what matters in it.' }
            $c = Get-SanCappedText $raw
            $tail = if ($c.cut) { "`n[... cut: only the first $SanTextCap characters were sent]" } else { '' }
            return @{ note = ('[clipboard text, {0:N0} characters{1}]' -f $raw.Length, $(if ($c.cut) { ', cut' } else { '' }))
                      turn = @{ role = 'user'; parts = @(@{ text = ("{0}`n`n--- clipboard ---`n{1}{2}" -f $question, $c.text, $tail) }) } }
        }
    }
    return @{ error = 'the clipboard is empty (copy some text, an image or a file first)' }
}

function Get-SanItemSize([string]$path) {
    if (Test-Path -LiteralPath $path -PathType Leaf) { return (Get-Item -LiteralPath $path -Force).Length }
    $s = 0; foreach ($f in (Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue)) { $s += $f.Length }
    return $s
}

# /grab save <file or folder>: copy it from this PC to <drive>\Grabbed
function Save-SanGrab([string]$arg) {
    $a = Split-SanPathArg $arg
    if (-not $a) { Write-Dim 'usage: /grab save <file or folder>'; return }
    $src = [Environment]::ExpandEnvironmentVariables($a.path)
    if (-not (Test-Path -LiteralPath $src)) { Write-Dim "can't find $src"; return }
    $src = (Resolve-Path -LiteralPath $src).ProviderPath
    if ($src.StartsWith($DriveRoot, [StringComparison]::OrdinalIgnoreCase)) { Write-Dim "that's already on the drive."; return }
    $size = Get-SanItemSize $src
    $free = (New-Object IO.DriveInfo $DriveRoot).AvailableFreeSpace
    if ($size -gt $free - 50MB) { Write-Host ('  Not enough room: {0:N1} MB needed, {1:N1} MB free on the drive.' -f ($size / 1MB), ($free / 1MB)) -ForegroundColor Yellow; return }
    if ($size -gt $SanGrabAsk -and -not (Confirm-San ('That is {0:N1} GB. Copy it to the drive?' -f ($size / 1GB)))) { Write-Dim 'Not copied.'; return }
    $dir = Join-Path $DriveRoot 'Grabbed'
    New-Item -ItemType Directory -Force $dir | Out-Null
    $leaf = Split-Path $src -Leaf
    $to = Join-Path $dir $leaf
    $n = 2
    while (Test-Path -LiteralPath $to) {
        $base = [IO.Path]::GetFileNameWithoutExtension($leaf); $ext = [IO.Path]::GetExtension($leaf)
        if (Test-Path -LiteralPath $src -PathType Container) { $base = $leaf; $ext = '' }
        $to = Join-Path $dir ('{0} ({1}){2}' -f $base, $n, $ext); $n++
    }
    Write-Host -NoNewline ('  copying {0:N1} MB...' -f ($size / 1MB)) -ForegroundColor DarkGray
    try {
        Copy-Item -LiteralPath $src -Destination $to -Recurse -Force
        Write-Host "`r                              `r" -NoNewline
        Write-Host ('  Saved to {0}' -f $to) -ForegroundColor Green
    } catch {
        Write-Host ''
        Write-Wrapped ('Copy failed: ' + $_.Exception.Message) ([ConsoleColor]::Red)
    }
}
