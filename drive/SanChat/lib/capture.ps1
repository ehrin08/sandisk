# San Chat - screen capture: whole screen, one window, or a region you drag. ASCII only.
# Windows APIs and System.Drawing load on first use, so startup stays quick.

function Initialize-SanCapture {
    if ('San.Win32' -as [type]) { return }
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    Add-Type -Namespace San -Name Win32 -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
[DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hWnd, int attr, out RECT r, int size);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
'@
    # Full-screen picker shown over a frozen copy of the screen: drag a box, Esc cancels.
    Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms -TypeDefinition @'
using System; using System.Drawing; using System.Windows.Forms;
namespace San {
  public class SnipForm : Form {
    Bitmap shot; Point start; bool dragging; Rectangle sel = Rectangle.Empty;
    public Rectangle Result = Rectangle.Empty;
    public SnipForm(Bitmap b, Rectangle bounds) {
      shot = b; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.Manual;
      Bounds = bounds; TopMost = true; ShowInTaskbar = false; DoubleBuffered = true; KeyPreview = true;
      Cursor = Cursors.Cross;
      Shown += (s, e) => { Activate(); Focus(); };
      KeyDown += (s, e) => { if (e.KeyCode == Keys.Escape) Close(); };
      MouseDown += (s, e) => { if (e.Button == MouseButtons.Left) { start = e.Location; dragging = true; } else Close(); };
      MouseMove += (s, e) => { if (dragging) { sel = Box(start, e.Location); Invalidate(); } };
      MouseUp += (s, e) => {
        if (!dragging) return; dragging = false; sel = Box(start, e.Location);
        if (sel.Width > 4 && sel.Height > 4) { Result = sel; Close(); } else { sel = Rectangle.Empty; Invalidate(); }
      };
    }
    static Rectangle Box(Point a, Point b) {
      return new Rectangle(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y));
    }
    protected override void OnPaint(PaintEventArgs e) {
      var g = e.Graphics; g.DrawImage(shot, 0, 0);
      using (var dim = new SolidBrush(Color.FromArgb(120, 0, 0, 0))) using (var r = new Region(ClientRectangle)) {
        if (sel.Width > 0) r.Exclude(sel);
        g.FillRegion(dim, r);
      }
      if (sel.Width > 0) using (var p = new Pen(Color.Cyan, 2)) g.DrawRectangle(p, sel);
      using (var f = new Font("Segoe UI", 12)) using (var bg = new SolidBrush(Color.FromArgb(200, 20, 20, 20))) {
        string tip = "Drag a box around what San should look at   (Esc or right-click cancels)";
        var sz = g.MeasureString(tip, f);
        g.FillRectangle(bg, 16, 16, sz.Width + 16, sz.Height + 8);
        g.DrawString(tip, f, Brushes.White, 24, 20);
      }
    }
  }
}
'@
}

function Get-SanScreenBounds([string]$screen) {
    if ($screen -eq 'primary') { return [Windows.Forms.Screen]::PrimaryScreen.Bounds }
    return [Windows.Forms.SystemInformation]::VirtualScreen
}

function Get-SanScreenBitmap($b) {
    $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
    $g = [Drawing.Graphics]::FromImage($bmp)
    try { $g.CopyFromScreen($b.X, $b.Y, 0, 0, $b.Size) } finally { $g.Dispose() }
    return $bmp
}

# Scale so the long side is at most $MaxSide, encode as JPEG. Disposes $bmp.
function ConvertTo-SanJpeg($bmp, [int]$MaxSide = 2560) {
    $img = $bmp
    $scale = [Math]::Min(1.0, $MaxSide / [double][Math]::Max($bmp.Width, $bmp.Height))
    if ($scale -lt 1.0) {
        $img = New-Object Drawing.Bitmap ([int]($bmp.Width * $scale)), ([int]($bmp.Height * $scale))
        $g = [Drawing.Graphics]::FromImage($img)
        $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($bmp, 0, 0, $img.Width, $img.Height)
        $g.Dispose(); $bmp.Dispose()
    }
    $ms = New-Object IO.MemoryStream
    try {
        $jpeg = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
        $ep = New-Object Drawing.Imaging.EncoderParameters 1
        $ep.Param[0] = New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality), ([long]85)
        $img.Save($ms, $jpeg, $ep)
        return @{ mime = 'image/jpeg'; data = [Convert]::ToBase64String($ms.ToArray()); width = $img.Width; height = $img.Height }
    } finally { $ms.Dispose(); $img.Dispose() }
}

# Minimize the chat window (console or Windows Terminal) while $action runs, then bring it back.
function Invoke-SanHidden([scriptblock]$action) {
    $win = [San.Win32]::GetForegroundWindow()
    $hid = ($win -ne [IntPtr]::Zero) -and [San.Win32]::ShowWindow($win, 6)    # 6 = minimize
    if ($hid) { Start-Sleep -Milliseconds 450 }                                # let the animation finish
    try { return (& $action) }
    finally { if ($hid) { [void][San.Win32]::ShowWindow($win, 9); [void][San.Win32]::SetForegroundWindow($win) } }   # 9 = restore
}

# The best window for a title text (case-insensitive part of the title or process name), or $null.
function Find-SanWindow([string]$text) {
    $text = $text.Trim()
    $wins = @(Get-Process | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero -and $_.MainWindowTitle -and $_.Id -ne $PID })
    $hit = $wins | Where-Object { $_.MainWindowTitle -like "*$text*" } | Select-Object -First 1
    if (-not $hit) { $hit = $wins | Where-Object { $_.ProcessName -like "*$text*" } | Select-Object -First 1 }
    return $hit
}

function Get-SanWindowRect([IntPtr]$h) {
    $r = New-Object San.Win32+RECT
    # DWMWA_EXTENDED_FRAME_BOUNDS (9): the visible edges, without the invisible resize border
    if ([San.Win32]::DwmGetWindowAttribute($h, 9, [ref]$r, 16) -ne 0) { [void][San.Win32]::GetWindowRect($h, [ref]$r) }
    return New-Object Drawing.Rectangle $r.Left, $r.Top, ($r.Right - $r.Left), ($r.Bottom - $r.Top)
}

# Ask the user to drag a region over a frozen screen. Returns the cropped Bitmap, or $null if cancelled.
function Read-SanRegion {
    $b = Get-SanScreenBounds 'all'
    $full = Get-SanScreenBitmap $b
    $form = New-Object San.SnipForm $full, $b
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $sel = $form.Result
    if ($sel.Width -le 0) { $full.Dispose(); return $null }
    $crop = $full.Clone($sel, $full.PixelFormat)
    $full.Dispose()
    return $crop
}

# area: screen | window | region. Returns @{ mime; data; width; height; what } or @{ error }.
function Get-SanScreenshot([string]$screen, [int]$MaxSide = 2560, [string]$area = 'screen', [string]$window = '') {
    Initialize-SanCapture
    [void][San.Win32]::SetProcessDPIAware()   # real pixels on scaled (125%, 150%) displays
    switch ($area) {
        'window' {
            $p = Find-SanWindow $window
            if (-not $p) { return @{ error = "no open window matches '$window'" } }
            $h = $p.MainWindowHandle
            $back = [San.Win32]::GetForegroundWindow()
            if ([San.Win32]::IsIconic($h)) { [void][San.Win32]::ShowWindow($h, 9) }
            [void][San.Win32]::SetForegroundWindow($h)
            Start-Sleep -Milliseconds 400
            try { $bmp = Get-SanScreenBitmap (Get-SanWindowRect $h) }
            finally { [void][San.Win32]::SetForegroundWindow($back) }
            $shot = ConvertTo-SanJpeg $bmp $MaxSide
            $shot.what = 'window "' + $p.MainWindowTitle + '"'
            return $shot
        }
        'region' {
            $bmp = Invoke-SanHidden { Read-SanRegion }
            if (-not $bmp) { return @{ error = 'cancelled' } }
            $shot = ConvertTo-SanJpeg $bmp $MaxSide
            $shot.what = 'selected region'
            return $shot
        }
        default {
            $b = Get-SanScreenBounds $screen
            $bmp = Invoke-SanHidden { Get-SanScreenBitmap $b }
            $shot = ConvertTo-SanJpeg $bmp $MaxSide
            $shot.what = 'screen'
            return $shot
        }
    }
}
