<#
 DevExcusesSaver.ps1  (multi-monitor + images + tray icon + meeting/video detection)
 A screensaver-like script that needs NO admin rights and NO browser.

 - Starts after $IdleMinutes of no keyboard/mouse input (default 3)
 - Covers EVERY monitor with a fullscreen window: a random excuse from
   http://developerexcuses.com/ in large white text, on a plain dark background
   (or a dimmed photo with -OnlinePhotos). Refreshed every 30 s.
 - Runs for $RunMinutes (default 60), then puts the PC to sleep
 - Any key press or mouse movement closes it immediately

 TRAY ICON (bottom right, maybe under the ^ arrow) - right-click it:
   Show screensaver now   starts it instantly, ignoring idle time, pauses and
                          meeting/video detection. Let go of the mouse for a
                          second, then any key/mouse movement closes it.
                          A manual run never puts the PC to sleep.
   Pause for 1 hour / Pause until I resume / Resume
   Open error log
   Quit
 Double-click the icon to toggle pause on/off.
 The icon is drawn by the script and changes with the state:
   purple bubble with dots  = active / showing
   grey bubble with bars    = paused
   amber bubble with "!"    = held back (meeting, sound or fullscreen app)
 To change the colours, edit $iconActive / $iconPaused / $iconHold below.
 The top line of the menu shows the status, and "Last held back" tells you
 why the automatic start was skipped (sound, mic/camera, fullscreen app).

 OTHER WAYS TO TURN IT OFF
 - Command line:  .\DevExcusesSaver.ps1 -Stop      (stops the running copy)
 - Automatic detection keeps it OFF while it sees:
     * a meeting/call (microphone or camera in use)
     * sound playing (video, music)
     * a fullscreen app or presentation
   Use -IgnoreAudio if background music keeps it from ever starting,
   or -NoAutoDetect to switch all automatic detection off.

 BACKGROUND (optional)
   -OnlinePhotos      random photo from picsum.photos behind the text, dimmed so the
                      text stays readable. Without it the background is plain dark.

 EXAMPLES
   Test (20 s idle, 40 s run, no sleep):
     powershell -ExecutionPolicy Bypass -File .\DevExcusesSaver.ps1 -IdleMinutes 0.33 -RunMinutes 0.7 -NoSleep
   Autostart at every logon (remembers all options you pass):
     powershell -ExecutionPolicy Bypass -File .\DevExcusesSaver.ps1 -Install -OnlinePhotos
   Remove autostart:   ... -Uninstall
   Stop it now:        ... -Stop
#>
param(
    [double]$IdleMinutes   = 3,
    [double]$RunMinutes    = 60,
    [int]$RefreshSeconds   = 30,
    [string]$ImageFolder   = '',   # removed feature: ignored, only accepted so old autostart shortcuts keep working
    [switch]$OnlinePhotos,
    [switch]$NoSleep,
    [switch]$IgnoreAudio,
    [switch]$NoAutoDetect,
    [switch]$Install,
    [switch]$Uninstall,
    [switch]$Stop
)

$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'DevExcusesSaver.lnk'

# ---------- -Stop : end any running copy ----------
if ($Stop) {
    $n = 0
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -like '*DevExcusesSaver*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue; $n++ }
    Write-Host "Stopped $n running copy/copies."
    return
}

# ---------- -Uninstall : remove autostart ----------
if ($Uninstall) {
    if (Test-Path $startupLnk) { Remove-Item $startupLnk -Force; Write-Host "Autostart removed." }
    else { Write-Host "No autostart shortcut found." }
    return
}

# ---------- -Install : autostart shortcut in the user's Startup folder ----------
if ($Install) {
    $argLine = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"' +
               ' -IdleMinutes ' + $IdleMinutes.ToString($inv) + ' -RunMinutes ' + $RunMinutes.ToString($inv)
    if ($OnlinePhotos)  { $argLine += ' -OnlinePhotos' }
    if ($NoSleep)       { $argLine += ' -NoSleep' }
    if ($IgnoreAudio)   { $argLine += ' -IgnoreAudio' }
    if ($NoAutoDetect)  { $argLine += ' -NoAutoDetect' }

    $sh = New-Object -ComObject WScript.Shell
    $s  = $sh.CreateShortcut($startupLnk)
    $s.TargetPath       = 'powershell.exe'
    $s.Arguments        = $argLine
    $s.WorkingDirectory = Split-Path $PSCommandPath
    $s.WindowStyle      = 7   # minimized
    $s.Save()
    Write-Host "Autostart shortcut created: $startupLnk"
    Write-Host "Arguments: $argLine"
    Write-Host "It starts at your next logon (or run the shortcut once now)."
    return
}

# ---------- Only one instance at a time ----------
$mutex = New-Object System.Threading.Mutex($false, 'Local\DevExcusesSaver')
if (-not $mutex.WaitOne(0)) {
    Write-Host "Already running (look for the tray icon). Use -Stop to end it."
    return
}

# ---------- Native helpers ----------
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class Native
{
    [StructLayout(LayoutKind.Sequential)]
    struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

    [DllImport("user32.dll")]   static extern bool GetLastInputInfo(ref LASTINPUTINFO p);
    [DllImport("kernel32.dll")] static extern uint GetTickCount();
    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);
    [DllImport("powrprof.dll")] static extern bool SetSuspendState(bool hibernate, bool force, bool disableWake);
    [DllImport("user32.dll")]   static extern bool SetProcessDPIAware();
    [DllImport("shell32.dll")]  static extern int SHQueryUserNotificationState(out int state);

    public static uint IdleMs()
    {
        LASTINPUTINFO i = new LASTINPUTINFO();
        i.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        if (!GetLastInputInfo(ref i)) return 0;
        return unchecked(GetTickCount() - i.dwTime);
    }

    // Tick count of the last keyboard/mouse input. It changes whenever the user does something.
    public static uint LastInputTick()
    {
        LASTINPUTINFO i = new LASTINPUTINFO();
        i.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        GetLastInputInfo(ref i);
        return i.dwTime;
    }

    // ES_CONTINUOUS | ES_DISPLAY_REQUIRED  (keeps the screens on while the saver runs)
    public static void KeepDisplayOn(bool on)
    {
        SetThreadExecutionState(on ? 0x80000002u : 0x80000000u);
    }

    public static void DpiAware() { SetProcessDPIAware(); }
    public static void Sleep()    { SetSuspendState(false, false, false); }

    // 2 = fullscreen app, 3 = fullscreen Direct3D, 4 = presentation mode, 5 = normal
    public static int NotifState()
    {
        int s;
        if (SHQueryUserNotificationState(out s) != 0) return 5;
        return s;
    }

    // ----- Is anything playing sound on the default output device? (peak 0..1) -----
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumerator { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        int Activate(ref Guid iid, int clsCtx, IntPtr activationParams,
                     [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    }

    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioMeterInformation
    {
        int GetPeakValue(out float peak);
    }

    public static float AudioPeak()
    {
        try
        {
            IMMDeviceEnumerator en = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            IMMDevice dev;
            if (en.GetDefaultAudioEndpoint(0, 1, out dev) != 0) return 0f;
            Guid iid = typeof(IAudioMeterInformation).GUID;
            object o;
            if (dev.Activate(ref iid, 23, IntPtr.Zero, out o) != 0) return 0f;
            float p;
            ((IAudioMeterInformation)o).GetPeakValue(out p);
            return p;
        }
        catch { return 0f; }
    }
}
'@

[Native]::DpiAware()
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$work = Join-Path $env:LOCALAPPDATA 'DevExcusesSaver'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$errorLog = Join-Path $work 'error.log'

$fallback = @(
    "It works on my machine.",
    "That's a feature, not a bug.",
    "Must be a caching issue.",
    "It was working yesterday.",
    "Someone else must have changed that."
)

try { [System.Net.WebRequest]::DefaultWebProxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials } catch {}

# ---------- Tiny error log (only writes when the message changes) ----------
$script:lastErr = ''
function Write-Err($e) {
    $m = "$($e.Exception.Message) (line $($e.InvocationInfo.ScriptLineNumber))"
    if ($m -ne $script:lastErr) {
        $script:lastErr = $m
        try { Add-Content -LiteralPath $errorLog -Value ("{0:s}  {1}" -f (Get-Date), $m) } catch {}
    }
}

# ---------- Fetch an excuse (falls back to a built-in list if offline) ----------
function Get-Excuse {
    try {
        $r = Invoke-WebRequest -Uri 'http://developerexcuses.com/' -UseBasicParsing -TimeoutSec 3
        $m = [regex]::Match($r.Content, '(?s)<a[^>]*>(.*?)</a>')
        if ($m.Success) {
            $t = [System.Net.WebUtility]::HtmlDecode(($m.Groups[1].Value -replace '<[^>]+>', '')).Trim()
            if ($t.Length -gt 0 -and $t.Length -lt 300) { return $t }
        }
    } catch {}
    return ($fallback | Get-Random)
}

# ---------- Background photo (only with -OnlinePhotos, otherwise plain dark) ----------
function Get-Background([int]$w, [int]$h) {
    if ($OnlinePhotos) {
        try {
            $r = Invoke-WebRequest -Uri "https://picsum.photos/$w/$h" -UseBasicParsing -TimeoutSec 8
            return ,$r.Content
        } catch {}
    }
    return $null
}

# ---------- Draw one frame: image (cropped to fill) + excuse on a dark panel ----------
function New-Frame([int]$w, [int]$h, [string]$text) {
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode     = 'AntiAlias'
        $g.InterpolationMode = 'HighQualityBicubic'
        $g.TextRenderingHint = 'AntiAliasGridFit'
        $g.Clear([System.Drawing.Color]::FromArgb(15, 17, 21))

        $bytes = Get-Background $w $h
        if ($bytes) {
            try {
                $ms  = New-Object System.IO.MemoryStream(,$bytes)
                $img = [System.Drawing.Image]::FromStream($ms)
                $scale = [Math]::Max($w / $img.Width, $h / $img.Height)
                $dw = $img.Width * $scale
                $dh = $img.Height * $scale
                $g.DrawImage($img, [single](($w - $dw) / 2), [single](($h - $dh) / 2), [single]$dw, [single]$dh)
                $img.Dispose()
                $ms.Dispose()

                # Even dimming over the whole photo (no box): keeps the white text readable on any picture
                $dim = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150, 0, 0, 0))
                $g.FillRectangle($dim, 0, 0, $w, $h)
                $dim.Dispose()
            } catch {}
        }

        # Shrink the font until the text fits comfortably
        $maxW = [int]($w * 0.70)
        $maxH = $h * 0.55
        $px   = $h / 14.0
        while ($true) {
            $font = New-Object System.Drawing.Font('Segoe UI Semibold', [single]$px, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
            $size = $g.MeasureString($text, $font, $maxW)
            if ($size.Height -le $maxH -or $px -le 20) { break }
            $font.Dispose()
            $px = $px * 0.9
        }

        # No box: the text sits straight on the background, centred, with a soft shadow
        $textW = [Math]::Min($size.Width + $px * 0.3, $maxW)
        $x     = ($w - $textW) / 2
        $y     = ($h - $size.Height) / 2
        $off   = [Math]::Max(2, $px * 0.04)

        $sf = New-Object System.Drawing.StringFormat
        $sf.Alignment     = [System.Drawing.StringAlignment]::Center
        $sf.LineAlignment = [System.Drawing.StringAlignment]::Center

        $passes = @(
            @{ d = $off * 1.6; a = 90  },    # wide, faint shadow
            @{ d = $off;       a = 140 },    # tight shadow
            @{ d = 0;          a = 255 }     # the text itself
        )
        foreach ($p in $passes) {
            if ($p.a -eq 255) { $col = [System.Drawing.Color]::FromArgb(250, 250, 250) }
            else              { $col = [System.Drawing.Color]::FromArgb($p.a, 0, 0, 0) }
            $br   = New-Object System.Drawing.SolidBrush($col)
            $rect = New-Object System.Drawing.RectangleF([single]($x + $p.d), [single]($y + $p.d), [single]$textW, [single]$size.Height)
            $g.DrawString($text, $font, $br, $rect, $sf)
            $br.Dispose()
        }
        $sf.Dispose(); $font.Dispose()
    }
    finally { $g.Dispose() }
    return $bmp
}

# ---------- One borderless, topmost window per monitor ----------
$script:screens = New-Object System.Collections.ArrayList

function Start-Saver {
    $bg =[System.Drawing.Color]::FromArgb(15, 17, 21)

    foreach ($scr in [System.Windows.Forms.Screen]::AllScreens) {
        try {
            $b = $scr.Bounds

            $f = New-Object System.Windows.Forms.Form
            $f.FormBorderStyle = 'None'
            $f.StartPosition   = 'Manual'
            $f.ShowInTaskbar   = $false
            $f.TopMost         = $true
            $f.BackColor       = $bg
            $f.Bounds          = $b

            $pb = New-Object System.Windows.Forms.PictureBox
            $pb.Dock      = 'Fill'
            $pb.SizeMode  = 'StretchImage'
            $pb.BackColor = $bg
            $pb.Image     = New-Frame $b.Width $b.Height (Get-Excuse)
            $f.Controls.Add($pb)

            $f.Show()
            $f.Bounds = $b      # set again after showing, in case Windows nudged it
            $f.Activate()

            [void]$script:screens.Add([pscustomobject]@{ Form = $f; Box = $pb; W = $b.Width; H = $b.Height })
        }
        catch { Write-Err $_ }   # one bad monitor must not stop the others
    }
    [System.Windows.Forms.Cursor]::Hide()
    [Native]::KeepDisplayOn($true)
}

function Update-Saver {
    foreach ($s in $script:screens) {
        $old = $s.Box.Image
        $s.Box.Image = New-Frame $s.W $s.H (Get-Excuse)
        if ($old) { $old.Dispose() }
    }
}

function Stop-Saver {
    [Native]::KeepDisplayOn($false)
    if ($script:screens.Count -gt 0) {
        foreach ($s in $script:screens) {
            try {
                $img = $s.Box.Image
                $s.Form.Close()
                $s.Form.Dispose()
                if ($img) { $img.Dispose() }
            } catch {}
        }
        $script:screens.Clear()
        [System.Windows.Forms.Cursor]::Show()
    }
}

# ---------- "Busy" detection: meeting, video/sound, fullscreen app ----------
$script:lastAudio   = $null
$script:lastDevTest = [datetime]::MinValue
$script:devBusy     = $false

# Microphone / camera currently in use by any app? (Windows privacy registry, no admin needed)
function Test-DeviceInUse {
    foreach ($cap in 'microphone', 'webcam') {
        $base = "HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$cap"
        if (-not (Test-Path $base)) { continue }
        $keys = @(Get-ChildItem $base -ErrorAction SilentlyContinue)
        $np = Join-Path $base 'NonPackaged'
        if (Test-Path $np) { $keys += @(Get-ChildItem $np -ErrorAction SilentlyContinue) }
        foreach ($k in $keys) {
            $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
            if ($p -and $p.LastUsedTimeStart -gt 0 -and $p.LastUsedTimeStop -eq 0) { return $true }
        }
    }
    return $false
}

# Returns a short reason text when the PC looks busy, otherwise $null.
# $checkFullscreen is $false while our own fullscreen windows are showing.
function Get-BusyReason([bool]$checkFullscreen) {
    if ($NoAutoDetect) { return $null }

    if (-not $IgnoreAudio) {
        if ([Native]::AudioPeak() -gt 0.002) { $script:lastAudio = Get-Date }
        if ($script:lastAudio -and ((Get-Date) - $script:lastAudio).TotalSeconds -lt 20) { return 'sound is playing' }
    }

    if (((Get-Date) - $script:lastDevTest).TotalSeconds -ge 5) {
        $script:devBusy     = Test-DeviceInUse
        $script:lastDevTest = Get-Date
    }
    if ($script:devBusy) { return 'mic or camera in use' }

    if ($checkFullscreen) {
        $ns = [Native]::NotifState()
        if ($ns -eq 2 -or $ns -eq 3 -or $ns -eq 4) { return 'fullscreen app' }
    }
    return $null
}

# ---------- State ----------
$script:pausedUntil   = [datetime]::MinValue
$script:state         = 'waiting'   # waiting -> running -> (sleep) cooldown -> waiting
$script:startedAt     = $null
$script:lastFetch     = $null
$script:skipping      = $false
$script:lastHold      = ''          # e.g. "sound is playing at 21:58" (shown in the tray menu)
$script:manualRequest = $false      # set by the tray item "Show screensaver now"
$script:manual        = $false      # current run was started by hand
$script:baseTick      = $null       # last-input tick when the saver became "armed"
$script:retryAt       = [datetime]::MinValue

function Test-Paused { return ((Get-Date) -lt $script:pausedUntil) }

function Set-Pause([datetime]$until) {
    $script:pausedUntil = $until
    if ((Test-Paused) -and $script:state -eq 'running' -and -not $script:manual) {
        Stop-Saver
        $script:state = 'waiting'
    }
    Update-Tray
}

function Set-Hold([string]$reason) {
    $script:skipping = $true
    $script:lastHold = ('{0} at {1:HH:mm}' -f $reason, (Get-Date))
}

# Starts the saver and switches to the 'running' state.
function Start-SaverSession([bool]$manual) {
    $script:state     = 'running'      # set first, so a failure can never cause endless retries
    $script:manual    = $manual
    $script:startedAt = Get-Date
    $script:lastFetch = Get-Date
    $script:baseTick  = $null
    try { Start-Saver } catch { Write-Err $_ }
    if ($script:screens.Count -eq 0) {
        # nothing could be shown: give up for a minute, details are in the error log
        $script:state   = 'waiting'
        $script:retryAt = (Get-Date).AddMinutes(1)
    }
}

# ---------- Tray icon ----------
# Icon colours (white symbol on each colour keeps good contrast on light and dark taskbars)
$iconActive = [System.Drawing.ColorTranslator]::FromHtml('#6D5EF5')   # purple : active / showing
$iconPaused = [System.Drawing.ColorTranslator]::FromHtml('#6B7280')   # grey   : paused
$iconHold   = [System.Drawing.ColorTranslator]::FromHtml('#B87500')   # amber  : held back (meeting, sound, fullscreen)

# Draws a speech bubble with a symbol inside. No .ico file needed.
function New-TrayIcon([string]$kind) {
    $color = $iconActive
    if ($kind -eq 'paused') { $color = $iconPaused }
    elseif ($kind -eq 'hold') { $color = $iconHold }

    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $brush = New-Object System.Drawing.SolidBrush($color)
    $white = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
    $path  = New-Object System.Drawing.Drawing2D.GraphicsPath
    try {
        $g.SmoothingMode = 'AntiAlias'
        $g.Clear([System.Drawing.Color]::Transparent)

        # bubble body (rounded rectangle) + tail
        $x = 2; $y = 3; $w = 28; $h = 20; $d = 10
        $path.AddArc($x, $y, $d, $d, 180, 90)
        $path.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
        $path.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
        $path.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
        $path.CloseFigure()
        $g.FillPath($brush, $path)
        $tail = [System.Drawing.PointF[]]@(
            (New-Object System.Drawing.PointF(7, 21)),
            (New-Object System.Drawing.PointF(7, 30)),
            (New-Object System.Drawing.PointF(17, 22)))
        $g.FillPolygon($brush, $tail)

        # symbol inside the bubble
        if ($kind -eq 'paused') {
            $g.FillRectangle($white, [single]10, [single]8, [single]4, [single]10)
            $g.FillRectangle($white, [single]18, [single]8, [single]4, [single]10)
        }
        elseif ($kind -eq 'hold') {
            $g.FillRectangle($white, [single]14, [single]7, [single]4, [single]9)
            $g.FillEllipse($white, [single]14, [single]17.5, [single]4, [single]4)
        }
        else {
            foreach ($cx in 9.5, 16, 22.5) {
                $g.FillEllipse($white, [single]($cx - 2.5), [single]10.5, [single]5, [single]5)
            }
        }
    }
    finally {
        $path.Dispose(); $white.Dispose(); $brush.Dispose(); $g.Dispose()
    }
    $icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
    $bmp.Dispose()
    return $icon
}

$trayIcons = @{
    active = (New-TrayIcon 'active')
    paused = (New-TrayIcon 'paused')
    hold   = (New-TrayIcon 'hold')
}
$script:iconKind = 'active'

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon    = $trayIcons['active']
$tray.Visible = $true

$menu       = New-Object System.Windows.Forms.ContextMenuStrip
$miStatus   = $menu.Items.Add('Excuse saver')
$miStatus.Enabled = $false
$miHold     = $menu.Items.Add('')
$miHold.Enabled = $false
$miHold.Visible = $false
[void]$menu.Items.Add('-')
$miShow     = $menu.Items.Add('Show screensaver now')
$miShow.Font = New-Object System.Drawing.Font($miShow.Font, [System.Drawing.FontStyle]::Bold)
[void]$menu.Items.Add('-')
$miPause1   = $menu.Items.Add('Pause for 1 hour')
$miPauseAll = $menu.Items.Add('Pause until I resume')
$miResume   = $menu.Items.Add('Resume')
[void]$menu.Items.Add('-')
$miLog      = $menu.Items.Add('Open error log')
$miQuit     = $menu.Items.Add('Quit')
$tray.ContextMenuStrip = $menu

$ctx = New-Object System.Windows.Forms.ApplicationContext

# The click only sets a flag; the timer starts the saver a moment later, once the menu has closed.
$miShow.Add_Click({     $script:manualRequest = $true })
$miPause1.Add_Click({   Set-Pause ((Get-Date).AddHours(1)) })
$miPauseAll.Add_Click({ Set-Pause ([datetime]::MaxValue) })
$miResume.Add_Click({   Set-Pause ([datetime]::MinValue) })
$miLog.Add_Click({
    if (Test-Path $errorLog) { Start-Process notepad.exe -ArgumentList ('"' + $errorLog + '"') }
    else { $tray.ShowBalloonTip(2000, 'Excuse saver', 'No errors logged.', [System.Windows.Forms.ToolTipIcon]::Info) }
})
$miQuit.Add_Click({     $ctx.ExitThread() })
$tray.Add_DoubleClick({
    if (Test-Paused) { Set-Pause ([datetime]::MinValue) } else { Set-Pause ([datetime]::MaxValue) }
})

function Update-Tray {
    $kind = 'active'
    if ($script:state -eq 'running') {
        if ($script:manual) { $text = 'Showing excuses (started by hand)' } else { $text = 'Showing excuses' }
    }
    elseif (Test-Paused) {
        $kind = 'paused'
        if ($script:pausedUntil -eq [datetime]::MaxValue) { $text = 'Paused until you resume' }
        else { $text = 'Paused until ' + $script:pausedUntil.ToString('HH:mm') }
    }
    elseif ($script:skipping) { $kind = 'hold'; $text = 'On hold now: ' + $script:lastHold }
    else { $text = 'Active: starts after ' + $IdleMinutes.ToString($inv) + ' min idle' }

    if ($script:iconKind -ne $kind) {
        $tray.Icon = $trayIcons[$kind]
        $script:iconKind = $kind
    }

    $tip = 'Excuse saver - ' + $text
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }      # Windows limit for tray tooltips
    if ($tray.Text -ne $tip) { $tray.Text = $tip }
    if ($miStatus.Text -ne $text) { $miStatus.Text = $text }

    if ($script:lastHold) {
        $h = 'Last held back: ' + $script:lastHold
        if ($miHold.Text -ne $h) { $miHold.Text = $h }
        $miHold.Visible = $true
    }

    $miPause1.Enabled   = -not (Test-Paused)
    $miPauseAll.Enabled = -not (Test-Paused)
    $miResume.Enabled   = (Test-Paused)
}

# ---------- Main step (runs twice a second from a timer) ----------
function Step {
    $idleSec = [Native]::IdleMs() / 1000.0
    $paused  = Test-Paused

    # "Show screensaver now" from the tray: ignores idle time, pause and busy detection
    if ($script:manualRequest) {
        $script:manualRequest = $false
        if ($script:state -ne 'running') {
            Start-SaverSession $true
            Update-Tray
            return
        }
    }

    if ($script:state -eq 'waiting') {
        $script:skipping = $false
        if (-not $paused -and $idleSec -ge ($IdleMinutes * 60) -and (Get-Date) -ge $script:retryAt) {
            $reason = Get-BusyReason $true
            if ($reason) { Set-Hold $reason }
            else { Start-SaverSession $false }
        }
    }
    elseif ($script:state -eq 'running') {
        $elapsed = ((Get-Date) - $script:startedAt).TotalSeconds
        $tick    = [Native]::LastInputTick()

        # "Armed" once the user has let go of mouse/keyboard for a second. From then on,
        # any new input means the user is back. (Auto starts are armed immediately.)
        if ($null -eq $script:baseTick -and $idleSec -ge 1) { $script:baseTick = $tick }

        if (-not $script:manual -and $paused) {
            Stop-Saver
            $script:state = 'waiting'
        }
        elseif ($null -ne $script:baseTick -and $tick -ne $script:baseTick) {
            # user is back
            Stop-Saver
            $script:state = 'waiting'
        }
        else {
            $reason = $null
            if (-not $script:manual) { $reason = Get-BusyReason $false }

            if ($reason) {
                # a call or sound started while the saver was showing
                Stop-Saver
                $script:state = 'waiting'
                Set-Hold $reason
            }
            elseif ($elapsed -ge ($RunMinutes * 60)) {
                Stop-Saver
                if ($NoSleep -or $script:manual) { $script:state = 'waiting' }
                else { $script:state = 'cooldown'; [Native]::Sleep() }
            }
            elseif (((Get-Date) - $script:lastFetch).TotalSeconds -ge $RefreshSeconds) {
                Update-Saver
                $script:lastFetch = Get-Date
            }
        }
    }
    elseif ($script:state -eq 'cooldown') {
        # after wake-up, wait for real activity before re-arming
        if ($idleSec -lt 10) { $script:state = 'waiting' }
    }

    Update-Tray
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({
    try { Step } catch { Write-Err $_ }
})

# ---------- Run ----------
try {
    Update-Tray
    $tray.ShowBalloonTip(3000, 'Excuse saver is running', 'Right-click the tray icon for "Show screensaver now", pause and quit.', [System.Windows.Forms.ToolTipIcon]::Info)
    $timer.Start()
    [System.Windows.Forms.Application]::Run($ctx)
}
finally {
    $timer.Stop()
    Stop-Saver
    $tray.Visible = $false
    $tray.Dispose()
    $mutex.ReleaseMutex()
}
