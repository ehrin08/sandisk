# San Chat - which files are the app and which are your data. Shared by deploy.ps1 and `san update`,
# so neither can ever overwrite your key, memory, history or notes. ASCII only, no other dependencies.

# Paths are relative to the drive root, e.g. "SanChat\lib\core.ps1".
$script:SanUserDataPattern = '^SanChat\\(config\.json$|notes\.txt$|memory\\|history\\|\.speedtest)|^README-IF-FOUND\.txt$'

function Test-SanUserData([string]$rel) { return ($rel -match $SanUserDataPattern) }

# App files under $root (drive\ in the repo, or a drive root): relative path -> full path.
function Get-SanAppFiles([string]$root) {
    $root = $root.TrimEnd('\')
    $map = @{}
    foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue) {
        $rel = $f.FullName.Substring($root.Length).TrimStart('\')
        if ($rel -like 'System Volume Information*') { continue }
        if (-not (Test-SanUserData $rel)) { $map[$rel] = $f.FullName }
    }
    return $map
}

# What would change if $srcRoot replaced the app on $dstRoot: @{ added; changed; removed } (relative paths).
# Only app files inside SanChat\ count as removable; anything else on the drive is left alone.
function Compare-SanApp([string]$srcRoot, [string]$dstRoot) {
    $src = Get-SanAppFiles $srcRoot
    $dst = Get-SanAppFiles $dstRoot
    $diff = @{ added = @(); changed = @(); removed = @() }
    foreach ($rel in ($src.Keys | Sort-Object)) {
        if (-not $dst.ContainsKey($rel)) { $diff.added += $rel }
        elseif ((Get-FileHash -LiteralPath $src[$rel]).Hash -ne (Get-FileHash -LiteralPath $dst[$rel]).Hash) { $diff.changed += $rel }
    }
    foreach ($rel in ($dst.Keys | Sort-Object)) {
        if (-not $src.ContainsKey($rel) -and $rel -like 'SanChat\*' -and $rel -match '\.(ps1|bat|json|ico|txt)$|\\VERSION$') { $diff.removed += $rel }
    }
    return $diff
}

# Copy the app from $srcRoot onto $dstRoot. Never touches user data. -Prune deletes $diff.removed.
function Copy-SanApp([string]$srcRoot, [string]$dstRoot, $diff, [switch]$Prune) {
    $srcRoot = $srcRoot.TrimEnd('\'); $dstRoot = $dstRoot.TrimEnd('\')
    $ai = Join-Path $dstRoot 'autorun.inf'
    if (Test-Path -LiteralPath $ai) { attrib -h -s -r $ai }
    foreach ($rel in (Get-SanAppFiles $srcRoot).Keys) {
        if (Test-SanUserData $rel) { continue }   # belt and braces
        $to = Join-Path $dstRoot $rel
        $dir = Split-Path $to
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
        Copy-Item -LiteralPath (Join-Path $srcRoot $rel) $to -Force
    }
    if ($Prune -and $diff) { foreach ($rel in $diff.removed) { Remove-Item -LiteralPath (Join-Path $dstRoot $rel) -Force -ErrorAction SilentlyContinue } }
    if (Test-Path -LiteralPath $ai) { attrib +h $ai }
}
