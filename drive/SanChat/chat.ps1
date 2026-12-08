# San Chat v3 - an AI chat that lives on a flash drive, in its own window (or the terminal).
# Brain: Google Gemini API. Runs on stock Windows PowerShell 5.1 (no installs).
# Keep every .ps1 here ASCII-only: PS 5.1 reads BOM-less scripts as ANSI.
#
# This file stays tiny on purpose: San itself is lib\main.ps1. When new code lands on the drive
# (deploy.ps1, /update) main.ps1 asks to be reloaded, and this loop runs it again from disk,
# in the same window, with the conversation carried over. No replug, no new terminal.
param(
    [switch]$Resume,    # restarted after the drive came back at a new letter (no intro, no visit counted)
    [switch]$Terminal   # use the console even when the window is the default ("San Terminal.bat")
)

# Window or terminal? The window unless asked for the terminal, config says "window": false,
# or Windows Forms is missing (then the terminal still works).
$gui = -not $Terminal
if ($gui) {
    try {
        $cfgPath = if ($env:SANCHAT_CONFIG) { $env:SANCHAT_CONFIG } else { Join-Path $PSScriptRoot 'config.json' }
        if (Test-Path $cfgPath) {
            $c = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($c.PSObject.Properties.Name -contains 'window' -and $c.window -eq $false) { $gui = $false }
        }
    } catch {}
}
if ($gui) {
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        if (-not ('San.Native' -as [type])) {
            Add-Type -Namespace San -Name Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
'@
        }
        [void][San.Native]::ShowWindow([San.Native]::GetConsoleWindow(), 0)   # hide this console; San has its own window
    } catch { $gui = $false }
}

$reloaded = $false
while ($true) {
    $global:SanNext = $null
    try {
        & (Join-Path $PSScriptRoot 'lib\main.ps1') -Resume:$Resume -Reloaded:$reloaded -Gui:$gui
    } catch {
        if (-not $gui) { throw }
        # the console is hidden: show what went wrong instead of vanishing
        [void][Windows.Forms.MessageBox]::Show(("San hit an error and has to close:`n`n{0}`n`n{1}" -f $_.Exception.Message, $_.InvocationInfo.PositionMessage), 'San Chat', 'OK', 'Error')
        break
    }
    if ($global:SanNext -ne 'reload') { break }
    $Resume = $true; $reloaded = $true
}
$global:SanCarry = $null
