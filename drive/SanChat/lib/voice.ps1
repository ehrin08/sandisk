# San Chat - voice: San reads replies aloud (Windows voices), and /talk records you for Gemini. ASCII only.
# Nothing to install: System.Speech for speaking, winmm (MCI) for the microphone. Both load on first use.

$script:Synth = $null

function Get-SanSynth($cfg) {
    if (-not $script:Synth) {
        Add-Type -AssemblyName System.Speech
        $script:Synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
        $script:Synth.SetOutputToDefaultAudioDevice()
    }
    if ($cfg -and $cfg.voice_name) { try { $script:Synth.SelectVoice([string]$cfg.voice_name) } catch {} }
    return $script:Synth
}

# Markdown and code don't read well out loud.
function ConvertTo-SanSpeech([string]$text) {
    $t = [regex]::Replace($text, '```[\s\S]*?```', ' (code on screen) ')
    $t = $t -replace '`', '' -replace '\*\*|__|#{1,6}\s', '' -replace '\[([^\]]+)\]\([^)]+\)', '$1' -replace 'https?://\S+', 'a link'
    return $t.Trim()
}

function Invoke-SanSpeech($cfg, [string]$text) {
    if (-not $cfg.voice -or -not $text) { return }
    try {
        $s = Get-SanSynth $cfg
        $s.SpeakAsyncCancelAll()
        [void]$s.SpeakAsync((ConvertTo-SanSpeech $text))
    } catch {}
}

# Called when you start typing, so San stops talking over you.
function Stop-SanSpeech {
    if ($script:Synth) { try { $script:Synth.SpeakAsyncCancelAll() } catch {} }
}

function Set-SanVoice($cfg, [string]$arg) {
    $arg = ([string]$arg).Trim()
    $s = $null
    try { $s = Get-SanSynth $null } catch { Write-Dim "Windows speech isn't available on this PC."; return }
    $voices = @($s.GetInstalledVoices() | Where-Object Enabled | ForEach-Object { $_.VoiceInfo.Name })
    if ($arg -eq 'list') { Write-Dim 'voices on this PC:'; foreach ($v in $voices) { Write-Dim ('  ' + $v) }; return }
    if ($arg -and $arg -notmatch '^(on|off)$') {
        $pick = $voices | Where-Object { $_ -like "*$arg*" } | Select-Object -First 1
        if (-not $pick) { Write-Dim "No voice matches '$arg'. Try /voice list."; return }
        $cfg.voice_name = $pick; $cfg.voice = $true
    } elseif ($arg -eq 'on') { $cfg.voice = $true }
    elseif ($arg -eq 'off') { $cfg.voice = $false }
    else { $cfg.voice = -not $cfg.voice }
    Save-SanConfig $cfg
    if ($cfg.voice) {
        $name = if ($cfg.voice_name) { $cfg.voice_name } else { $s.Voice.Name }
        Write-Dim "voice on ($name). Start typing to cut San off. /voice off to stop."
        Invoke-SanSpeech $cfg 'Voice is on.'
    } else { Stop-SanSpeech; Write-Dim 'voice off.' }
}

# ---------- microphone ----------
function Initialize-SanMic {
    if ('San.Mci' -as [type]) { return }
    Add-Type -Namespace San -Name Mci -MemberDefinition @'
[DllImport("winmm.dll", CharSet = CharSet.Unicode)] public static extern int mciSendString(string command, System.Text.StringBuilder ret, int retLength, IntPtr callback);
[DllImport("winmm.dll", CharSet = CharSet.Unicode)] public static extern bool mciGetErrorString(int err, System.Text.StringBuilder text, int length);
'@
}

function Invoke-SanMci([string]$command) {
    $code = [San.Mci]::mciSendString($command, $null, 0, [IntPtr]::Zero)
    if ($code -ne 0) {
        $sb = New-Object System.Text.StringBuilder 256
        [void][San.Mci]::mciGetErrorString($code, $sb, 256)
        throw ("microphone: " + $sb.ToString())
    }
}

# Record until Enter (send) or Esc (cancel), max $maxSec. Returns @{ wav (bytes); seconds } or $null.
# -Seconds N records for exactly N seconds with no keys (used by tests).
function Read-SanVoice([int]$maxSec = 60, [int]$Seconds = 0) {
    Initialize-SanMic
    $file = Join-Path ([IO.Path]::GetTempPath()) ('san-voice-{0}.wav' -f $PID)
    $alias = 'sanrec'
    try { Invoke-SanMci "close $alias" } catch {}
    try {
        Invoke-SanMci "open new type waveaudio alias $alias"
        Invoke-SanMci "set $alias time format ms bitspersample 16 channels 1 samplespersec 16000 bytespersec 32000 alignment 2"
        Invoke-SanMci "record $alias"
    } catch {
        try { Invoke-SanMci "close $alias" } catch {}
        Write-Wrapped ("Couldn't start recording: {0}. Is a microphone connected and allowed in Windows privacy settings?" -f $_.Exception.Message) ([ConsoleColor]::Red)
        return $null
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $cancelled = $false
    try {
        while ($sw.Elapsed.TotalSeconds -lt $(if ($Seconds) { $Seconds } else { $maxSec })) {
            if (-not $Seconds) {
                Write-Host -NoNewline ("`r  recording {0,2}s ... Enter = send, Esc = cancel " -f [int]$sw.Elapsed.TotalSeconds) -ForegroundColor Red
                if ([Console]::KeyAvailable) {
                    $k = [Console]::ReadKey($true)
                    if ($k.Key -eq [ConsoleKey]::Enter) { break }
                    if ($k.Key -eq [ConsoleKey]::Escape) { $cancelled = $true; break }
                }
            }
            Start-Sleep -Milliseconds 100
        }
        Invoke-SanMci "stop $alias"
        if (-not $cancelled) { Invoke-SanMci ('save {0} "{1}"' -f $alias, $file) }
    } finally {
        try { Invoke-SanMci "close $alias" } catch {}
        if (-not $Seconds) { Write-Host -NoNewline ("`r" + (' ' * 60) + "`r") }
    }
    if ($cancelled) { Write-Dim 'cancelled'; return $null }
    $secs = [Math]::Round($sw.Elapsed.TotalSeconds, 1)
    if ($secs -lt 0.7 -or -not (Test-Path $file)) { Write-Dim 'too short, nothing sent'; return $null }
    $bytes = [IO.File]::ReadAllBytes($file)
    Remove-Item $file -Force -ErrorAction SilentlyContinue
    return @{ wav = $bytes; seconds = $secs }
}

# A user turn that carries the recording (Gemini hears it directly; no extra request).
function New-SanVoiceTurn($rec) {
    return @{ role = 'user'; parts = @(
        @{ text = ('(voice message, {0} s - listen to it and reply to what I said)' -f $rec.seconds) },
        @{ inlineData = @{ mimeType = 'audio/wav'; data = [Convert]::ToBase64String($rec.wav) } }
    ) }
}

# ---------- sound effects (/sounds) ----------
$script:SanSoundFiles = @{ boot = 'Speech On.wav'; reply = 'Windows Notify Messaging.wav'; error = 'Windows Exclamation.wav' }
$script:SanPlayer = $null   # kept alive so the async sound isn't cut off

function Invoke-SanSound($cfg, [string]$kind, [switch]$Force) {
    if (-not $Force -and -not $cfg.sounds) { return }
    if ($kind -eq 'reply' -and $cfg.voice -and -not $Force) { return }   # San is about to talk anyway
    try {
        $f = Join-Path $env:WINDIR ('Media\' + $SanSoundFiles[$kind])
        if (-not (Test-Path -LiteralPath $f)) { return }
        $script:SanPlayer = New-Object System.Media.SoundPlayer $f
        $script:SanPlayer.Play()
    } catch {}
}

# /sounds [on|off|test]
function Set-SanSounds($cfg, [string]$arg) {
    switch (([string]$arg).Trim().ToLower()) {
        'on'   { $cfg.sounds = $true; Save-SanConfig $cfg; Invoke-SanSound $cfg 'reply' -Force; Write-Dim 'sounds on: a chime on start and on every reply.' }
        'off'  { $cfg.sounds = $false; Save-SanConfig $cfg; Write-Dim 'sounds off.' }
        'test' { foreach ($k in 'boot', 'reply', 'error') { Write-Dim $k; Invoke-SanSound $cfg $k -Force; Start-Sleep -Milliseconds 1200 } }
        default { Write-Dim ('sounds are {0}. /sounds on, /sounds off, /sounds test' -f $(if ($cfg.sounds) { 'on' } else { 'off' })) }
    }
}
