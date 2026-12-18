#requires -version 5.1
<#
  护眼 / 久坐提醒（Windows 本地版 · v3）
  分档：40 分钟轻提示（全屏时 25 分钟）→ 90 分钟卡片 → 120 分钟必须手动确认 → 180 分钟全屏遮罩
  特性：空闲不计时 / 全屏用小提示不打断 / 「已休息」后校验是否真离开 / 夜间护眼提示（可选自动暖色）/ 每周复盘 / 近 7 天统计
  用法：
    powershell -NoProfile -ExecutionPolicy Bypass -File .\EyeCareReminder.ps1                  # 后台计时（无窗口）
    powershell -NoProfile -ExecutionPolicy Bypass -File .\EyeCareReminder.ps1 -Status          # 本轮进度
    powershell -NoProfile -ExecutionPolicy Bypass -File .\EyeCareReminder.ps1 -Stats           # 近 7 天
    powershell -NoProfile -ExecutionPolicy Bypass -File .\EyeCareReminder.ps1 -Week            # 本周复盘
    powershell -NoProfile -ExecutionPolicy Bypass -File .\EyeCareReminder.ps1 -Test normal     # 预览 light/quiet/normal/strict/overlay/stats
    powershell -NoProfile -ExecutionPolicy Bypass -File .\EyeCareReminder.ps1 -RestoreScreen   # 手动还原屏幕色温
  配置文件：%LOCALAPPDATA%\EyeCareReminder\config.json（改完重启任务生效）
#>
[CmdletBinding()]
param(
    [switch]$Status,
    [switch]$Stats,
    [switch]$Week,
    [switch]$RestoreScreen,
    [ValidateSet('light', 'quiet', 'normal', 'strict', 'overlay', 'stats')]
    [string]$Test
)

$ErrorActionPreference = 'Stop'

$Dir        = Join-Path $env:LOCALAPPDATA 'EyeCareReminder'
$StateFile  = Join-Path $Dir 'state.json'
$LogFile    = Join-Path $Dir 'reminder.log'
$ConfigFile = Join-Path $Dir 'config.json'

if (-not (Test-Path -LiteralPath $Dir)) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ('Win32Probe' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Windows.Forms', 'System.Drawing' -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

public static class Win32Probe
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MONITORINFO
    {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    [DllImport("gdi32.dll")] public static extern bool SetDeviceGammaRamp(IntPtr hdc, ushort[] lpRamp);
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    public static double GetIdleSeconds()
    {
        LASTINPUTINFO lii = new LASTINPUTINFO();
        lii.cbSize = (uint)Marshal.SizeOf(lii);
        if (!GetLastInputInfo(ref lii)) return 0.0;
        return ((uint)Environment.TickCount - lii.dwTime) / 1000.0;
    }

    public static bool IsForegroundFullscreen()
    {
        IntPtr hwnd = GetForegroundWindow();
        if (hwnd == IntPtr.Zero) return false;

        StringBuilder sb = new StringBuilder(256);
        GetClassName(hwnd, sb, sb.Capacity);
        string cls = sb.ToString();
        if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd")
            return false;

        RECT r;
        if (!GetWindowRect(hwnd, out r)) return false;

        IntPtr mon = MonitorFromWindow(hwnd, 2);
        MONITORINFO mi = new MONITORINFO();
        mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfo(mon, ref mi)) return false;

        RECT m = mi.rcMonitor;
        return r.Left <= m.Left && r.Top <= m.Top && r.Right >= m.Right && r.Bottom >= m.Bottom;
    }

    public static bool ApplyTint(double bright, double r, double g, double b)
    {
        ushort[] ramp = new ushort[768];
        for (int i = 0; i < 256; i++)
        {
            double v = i * 256.0 * bright;
            ramp[i] = (ushort)Math.Min(65535.0, Math.Max(0.0, Math.Round(v * r)));
            ramp[256 + i] = (ushort)Math.Min(65535.0, Math.Max(0.0, Math.Round(v * g)));
            ramp[512 + i] = (ushort)Math.Min(65535.0, Math.Max(0.0, Math.Round(v * b)));
        }
        IntPtr hdc = GetDC(IntPtr.Zero);
        bool ok = SetDeviceGammaRamp(hdc, ramp);
        ReleaseDC(IntPtr.Zero, hdc);
        return ok;
    }

    public static bool ResetTint()
    {
        ushort[] ramp = new ushort[768];
        for (int i = 0; i < 256; i++)
        {
            ramp[i] = (ushort)(i * 256);
            ramp[256 + i] = (ushort)(i * 256);
            ramp[512 + i] = (ushort)(i * 256);
        }
        IntPtr hdc = GetDC(IntPtr.Zero);
        bool ok = SetDeviceGammaRamp(hdc, ramp);
        ReleaseDC(IntPtr.Zero, hdc);
        return ok;
    }
}

public class NoActivateForm : Form
{
    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
            cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
            return cp;
        }
    }
}
'@
}

# ---------------- 配置 ----------------

function Get-Config {
    $defaults = [ordered]@{
        IdleMinutes            = 5
        NightDim               = $false
        NightDimBrightness     = 0.88
        NightDimBlue           = 0.72
        NightStart             = 22
        NightEnd               = 6
        FullscreenFirstMinutes = 25
        RestCheckSeconds       = 40
        RestCheckWindowSeconds = 150
        WeeklyReportDay        = 'Sunday'
        WeeklyReportHour       = 20
        Tiers                  = '40,90,120,180'
        Animation              = $true
        AnimationMs            = 240
        Frosted                = $true
        FrostedAlpha           = 230
    }
    $cfg = [pscustomobject]$defaults

    if (-not (Test-Path -LiteralPath $ConfigFile)) {
        try { $cfg | ConvertTo-Json | Set-Content -LiteralPath $ConfigFile -Encoding UTF8 } catch { }
        return $cfg
    }
    try {
        $raw = Get-Content -LiteralPath $ConfigFile -Raw | ConvertFrom-Json
        foreach ($k in $defaults.Keys) {
            $v = $raw.$k
            if ($null -ne $v) { $cfg.$k = $v }
        }
    } catch { }
    return $cfg
}

$Cfg = Get-Config

$IdleSeconds = [double]([int]$Cfg.IdleMinutes * 60)
$TierMinutes = @(([string]$Cfg.Tiers).Split(',') | ForEach-Object { [int]$_.Trim() } | Where-Object { $_ -gt 0 })
$TierSeconds = @($TierMinutes | ForEach-Object { [double]($_ * 60) })
$TierTotal   = $TierSeconds.Count
$FullscreenFirstSeconds = [double]([int]$Cfg.FullscreenFirstMinutes * 60)

# ---------------- 通用 ----------------

function Write-Log([string]$Message) {
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 } catch { }
}

function Get-Today { Get-Date -Format 'yyyy-MM-dd' }
function Get-IdleSeconds { [Win32Probe]::GetIdleSeconds() }
function Test-Fullscreen { try { return [Win32Probe]::IsForegroundFullscreen() } catch { return $false } }
function Choose([string[]]$Pool) { $Pool | Get-Random }

function Test-Night {
    $h = (Get-Date).Hour
    $s = [int]$Cfg.NightStart
    $e = [int]$Cfg.NightEnd
    if ($s -eq $e) { return $false }
    if ($s -lt $e) { return ($h -ge $s -and $h -lt $e) }
    return ($h -ge $s -or $h -lt $e)
}

function New-ZeroHours { return @(1..24 | ForEach-Object { 0.0 }) }

function New-State {
    [pscustomobject]@{
        ActiveSeconds    = 0.0
        TierIndex        = 0
        Today            = (Get-Today)
        TodaySeconds     = 0.0
        TodayLongest     = 0.0
        TodayReminders   = 0
        TodayValidRests  = 0
        TodayFakeRests   = 0
        SnoozeUntil      = ''
        RestCheckUntil   = ''
        RestCheckMaxIdle = 0.0
        NightDimmed      = $false
        LastWeekly       = ''
        Hours            = (New-ZeroHours)
        History          = @()
    }
}

function Read-State {
    $st = New-State
    if (Test-Path -LiteralPath $StateFile) {
        try {
            $raw = Get-Content -LiteralPath $StateFile -Raw
            if ($raw) {
                $s = $raw | ConvertFrom-Json
                foreach ($p in @('ActiveSeconds', 'TodaySeconds', 'TodayLongest', 'RestCheckMaxIdle')) {
                    if ($null -ne $s.$p) { $st.$p = [double]$s.$p }
                }
                foreach ($p in @('TierIndex', 'TodayReminders', 'TodayValidRests', 'TodayFakeRests')) {
                    if ($null -ne $s.$p) { $st.$p = [int]$s.$p }
                }
                foreach ($p in @('Today', 'SnoozeUntil', 'RestCheckUntil', 'LastWeekly')) {
                    if ($null -ne $s.$p) { $st.$p = [string]$s.$p }
                }
                if ($null -ne $s.NightDimmed) { $st.NightDimmed = [bool]$s.NightDimmed }
                if ($null -ne $s.Hours) {
                    $h = @($s.Hours)
                    if ($h.Count -ge 24) { $st.Hours = @(0..23 | ForEach-Object { [double]$h[$_] }) }
                }
                if ($null -ne $s.History) { $st.History = @($s.History) }
            }
        } catch { }
    }
    return $st
}

function Save-State($State) {
    try {
        $State | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $StateFile -Encoding UTF8
    } catch { }
}

function Sync-Today($State) {
    $t = Get-Today
    if ($State.Today -ne $t) {
        $State.Today            = $t
        $State.TodaySeconds     = 0.0
        $State.TodayLongest     = 0.0
        $State.TodayReminders   = 0
        $State.TodayValidRests  = 0
        $State.TodayFakeRests   = 0
        $State.ActiveSeconds    = 0.0
        $State.TierIndex        = 0
        $State.SnoozeUntil      = ''
        $State.RestCheckUntil   = ''
        $State.RestCheckMaxIdle = 0.0
        $State.Hours            = New-ZeroHours
    }
    # 用「整条替换」而不是逐字段赋值：老版本 state.json 里的历史条目可能缺字段，
    # 直接 $entry.Valid = ... 会抛「找不到属性 Valid」导致守护进程起不来。
    $hist = @($State.History)
    $newEntry = [pscustomobject]@{
        Date      = $t
        Seconds   = [double]$State.TodaySeconds
        Longest   = [double]$State.TodayLongest
        Reminders = [int]$State.TodayReminders
        Valid     = [int]$State.TodayValidRests
        Fake      = [int]$State.TodayFakeRests
        Hours     = @($State.Hours)
    }
    $idx = -1
    for ($j = 0; $j -lt $hist.Count; $j++) { if ($hist[$j].Date -eq $t) { $idx = $j; break } }
    if ($idx -ge 0) { $hist[$idx] = $newEntry } else { $hist = @($hist) + $newEntry }
    if ($hist.Count -gt 60) { $hist = @($hist | Select-Object -Last 60) }
    $State.History = @($hist)
}

function Format-Minutes([double]$Seconds) {
    $m = [int][math]::Round($Seconds / 60)
    if ($m -ge 60) { return ('{0} 小时 {1} 分' -f [int][math]::Floor($m / 60), ($m % 60)) }
    return ('{0} 分钟' -f $m)
}

function Get-WeekdayCn([string]$Date) {
    $map = @{ 'Monday' = '周一'; 'Tuesday' = '周二'; 'Wednesday' = '周三'; 'Thursday' = '周四'; 'Friday' = '周五'; 'Saturday' = '周六'; 'Sunday' = '周日' }
    try { return $map[[datetime]::Parse($Date).DayOfWeek.ToString()] } catch { return '' }
}

# ---------------- 界面组件（奶油圆角 · 可爱风） ----------------

$script:FontCute = 'ZCOOL KuaiLe'
$script:FontBody = 'Microsoft YaHei UI'
try {
    $probe = New-Object System.Drawing.Font($script:FontCute, 10)
    if ($probe.Name -ne $script:FontCute) { $script:FontCute = 'Microsoft YaHei UI' }
    $probe.Dispose()
} catch { $script:FontCute = 'Microsoft YaHei UI' }

$Cream       = [System.Drawing.Color]::FromArgb(255, 251, 248)
$CreamBorder = [System.Drawing.Color]::FromArgb(255, 227, 236)
$Ink         = [System.Drawing.Color]::FromArgb(88, 76, 98)
$InkSoft     = [System.Drawing.Color]::FromArgb(104, 92, 118)
$InkFaint    = [System.Drawing.Color]::FromArgb(178, 166, 188)
$Mint        = [System.Drawing.Color]::FromArgb(124, 214, 199)
$Peach       = [System.Drawing.Color]::FromArgb(255, 194, 138)
$Pink        = [System.Drawing.Color]::FromArgb(255, 152, 183)
$Orange      = [System.Drawing.Color]::FromArgb(255, 167, 107)
$SoftGray    = [System.Drawing.Color]::FromArgb(247, 236, 242)

function Get-RoundPath([single]$W, [single]$H, [single]$R) {
    $d = [single]($R * 2)
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddArc(0, 0, $d, $d, 180, 90)
    $p.AddArc(($W - $d), 0, $d, $d, 270, 90)
    $p.AddArc(($W - $d), ($H - $d), $d, $d, 0, 90)
    $p.AddArc(0, ($H - $d), $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function Set-RoundRegion($Ctrl, [int]$R) {
    $path = Get-RoundPath $Ctrl.Width $Ctrl.Height $R
    $Ctrl.Region = New-Object System.Drawing.Region($path)
    $path.Dispose()
}

# 毛玻璃底：抓一张弹窗将要盖住的那块桌面 → 缩到 1/12 再两级放大回来 = 廉价高斯模糊
# → 再按奶油色半透明罩一层。不用 DWM Acrylic，所以不会黑底、不会掉帧，动效也照常淡入。
function Set-FrostedBack($Form, [System.Drawing.Color]$Tint, [int]$TintAlpha = 0) {
    try { if (-not $Cfg.Frosted) { return } } catch { return }
    if ($TintAlpha -le 0) {
        try { $TintAlpha = [int]$Cfg.FrostedAlpha } catch { $TintAlpha = 216 }
        if ($TintAlpha -le 0) { $TintAlpha = 216 }
    }
    try {
        $w = $Form.Width; $h = $Form.Height
        if ($w -lt 40 -or $h -lt 20) { return }

        $shot = New-Object System.Drawing.Bitmap($w, $h)
        $g1 = [System.Drawing.Graphics]::FromImage($shot)
        $g1.CopyFromScreen($Form.Location, [System.Drawing.Point]::Empty, (New-Object System.Drawing.Size($w, $h)))
        $g1.Dispose()

        $sw1 = [int][math]::Max(6, [math]::Round($w / 12))
        $sh1 = [int][math]::Max(4, [math]::Round($h / 12))
        $small = New-Object System.Drawing.Bitmap($sw1, $sh1)
        $g2 = [System.Drawing.Graphics]::FromImage($small)
        $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g2.DrawImage($shot, 0, 0, $sw1, $sh1)
        $g2.Dispose()

        $mw = [int][math]::Max(20, [math]::Round($w / 4))
        $mh = [int][math]::Max(12, [math]::Round($h / 4))
        $mid = New-Object System.Drawing.Bitmap($mw, $mh)
        $g3 = [System.Drawing.Graphics]::FromImage($mid)
        $g3.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g3.DrawImage($small, 0, 0, $mw, $mh)
        $g3.Dispose()

        $frost = New-Object System.Drawing.Bitmap($w, $h)
        $g4 = [System.Drawing.Graphics]::FromImage($frost)
        $g4.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g4.PixelOffsetMode    = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g4.DrawImage($mid, (New-Object System.Drawing.Rectangle(0, 0, $w, $h)))
        $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($TintAlpha, $Tint.R, $Tint.G, $Tint.B))
        $g4.FillRectangle($brush, 0, 0, $w, $h)
        $g4.Dispose(); $brush.Dispose()

        $mid.Dispose(); $small.Dispose(); $shot.Dispose()

        $Form.BackColor = $Tint
        $Form.BackgroundImageLayout = [System.Windows.Forms.ImageLayout]::None
        $Form.BackgroundImage = $frost
    } catch { }
}

function New-CuteCard([int]$W, [int]$H, [System.Drawing.Color]$Bg, [System.Drawing.Color]$Border, [int]$Radius) {
    $form = New-Object System.Windows.Forms.Form
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $form.StartPosition   = [System.Windows.Forms.FormStartPosition]::Manual
    $form.TopMost         = $true
    $form.ShowInTaskbar   = $false
    $form.BackColor       = $Bg
    $form.Size            = New-Object System.Drawing.Size($W, $H)
    Set-RoundRegion $form $Radius

    $form.Add_Paint({
        param($sender, $e)
        $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $e.Graphics.TranslateTransform(1, 1)
        $pen = New-Object System.Drawing.Pen($Border, 2)
        $path = Get-RoundPath ([single]($form.Width - 2)) ([single]($form.Height - 2)) $Radius
        $e.Graphics.DrawPath($pen, $path)
        $pen.Dispose()
        $path.Dispose()
        $e.Graphics.ResetTransform()
    }.GetNewClosure())

    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Location = New-Object System.Drawing.Point([int]($wa.Right - $W - 22), [int]($wa.Bottom - $H - 22))
    Set-FrostedBack $form $Bg 216
    return $form
}

function Add-CuteLabel($Form, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [single]$Size, [string]$Family, [System.Drawing.FontStyle]$Style, [System.Drawing.Color]$Color) {
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text      = $Text
    $lbl.Font      = New-Object System.Drawing.Font($Family, $Size, $Style)
    $lbl.ForeColor = $Color
    $lbl.BackColor = [System.Drawing.Color]::Transparent
    $lbl.SetBounds($X, $Y, $W, $H)
    $Form.Controls.Add($lbl)
    return $lbl
}

function Add-CuteEmoji($Form, [string]$Char, [int]$X, [int]$Y, [int]$BoxW, [int]$BoxH, [single]$Size) {
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text      = $Char
    $lbl.Font      = New-Object System.Drawing.Font('Segoe UI Emoji', $Size)
    $lbl.BackColor = [System.Drawing.Color]::Transparent
    $lbl.SetBounds($X, $Y, $BoxW, $BoxH)
    $lbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $Form.Controls.Add($lbl)
    return $lbl
}

function Add-CuteButton($Form, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [System.Drawing.Color]$Back, [System.Drawing.Color]$Fore, [int]$Radius, [scriptblock]$OnClick, [single]$Size = 12.5) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text      = $Text
    $b.Font      = New-Object System.Drawing.Font($script:FontCute, $Size)
    $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $b.FlatAppearance.BorderSize = 0
    $b.BackColor = $Back
    $b.ForeColor = $Fore
    $b.Cursor    = [System.Windows.Forms.Cursors]::Hand
    $b.SetBounds($X, $Y, $W, $H)
    Set-RoundRegion $b $Radius

    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb([math]::Max(0, $Back.R - 14), [math]::Max(0, $Back.G - 14), [math]::Max(0, $Back.B - 14))
    $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb([math]::Max(0, $Back.R - 26), [math]::Max(0, $Back.G - 26), [math]::Max(0, $Back.B - 26))

    $b.Add_Click($OnClick)
    $Form.Controls.Add($b)
    return $b
}

$script:CardResult = 'timeout'

# ---------------- 动效（果冻弹出） ----------------
# 欠阻尼弹簧：1 - e^(-5p)·cos(14p)
# 第一次过冲约 30%，之后二次、三次回弹越来越小，弹到位像果冻晃两下才停。

function Get-AnimationMs([int]$Default = 420) {
    try { if ($Cfg.AnimationMs) { return [int]$Cfg.AnimationMs } } catch { }
    return $Default
}

function Test-Animation {
    try { return [bool]$Cfg.Animation } catch { return $true }
}

function Get-Jelly([double]$P) {
    if ($P -lt 0) { $P = 0 }
    return (1 - [math]::Exp(-5 * $P) * [math]::Cos(14 * $P))
}

function Invoke-SlideIn($Form, [int]$Tx, [int]$Ty, [int]$Dx, [int]$Dy, [int]$Ms = 0) {
    if (-not (Test-Animation)) {
        $Form.Location = New-Object System.Drawing.Point($Tx, $Ty)
        $Form.Opacity = 1.0
        return
    }
    if ($Ms -le 0) { $Ms = Get-AnimationMs 420 }

    $sx = $Tx + $Dx
    $sy = $Ty + $Dy
    $Form.Location = New-Object System.Drawing.Point($sx, $sy)
    $Form.Opacity  = 0.0

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $Ms) {
        $p = [double]$sw.ElapsedMilliseconds / $Ms
        if ($p -gt 1) { $p = 1 }
        $e = Get-Jelly $p
        $Form.Left    = [int]($sx + ($Tx - $sx) * $e)
        $Form.Top     = [int]($sy + ($Ty - $sy) * $e)
        $Form.Opacity = [math]::Min(1.0, $p * 2.8)
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 9
    }
    $Form.Location = New-Object System.Drawing.Point($Tx, $Ty)
    $Form.Opacity  = 1.0
    $sw.Stop()
}

# 收回也带果冻：先被「弹」出去（过冲），再淡掉
function Invoke-FadeOut($Form, [int]$Dy = 0, [int]$Ms = 320) {
    if (-not (Test-Animation)) { return }
    $o  = $Form.Opacity
    $y0 = $Form.Top
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $Ms) {
        $p = [double]$sw.ElapsedMilliseconds / $Ms
        if ($p -gt 1) { $p = 1 }
        $e = Get-Jelly $p
        $Form.Opacity = [math]::Max(0.0, $o * (1 - [math]::Pow($p, 1.35)))
        if ($Dy -ne 0) { $Form.Top = [int]($y0 + $Dy * $e) }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 9
    }
    $Form.Opacity = 0.0
    $sw.Stop()
}

function Show-LightToast([string]$Message) {
    # 按字数估算宽度：短句也只是一枚小胶囊，不拉出一大片空白
    $txtW = 0
    foreach ($ch in $Message.ToCharArray()) {
        if ([int]$ch -lt 128) { $txtW += 9 } else { $txtW += 21 }
    }
    $w = [int]($txtW + 100)
    if ($w -lt 300) { $w = 300 }
    if ($w -gt 600) { $w = 600 }

    $form = New-Object NoActivateForm
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $form.StartPosition   = [System.Windows.Forms.FormStartPosition]::Manual
    $form.TopMost         = $true
    $form.ShowInTaskbar   = $false
    $form.BackColor       = $Cream
    $form.Size            = New-Object System.Drawing.Size($w, 86)
    Set-RoundRegion $form 22

    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $tx = [int]($wa.Right - $w - 22)
    $ty = [int]($wa.Bottom - 108)
    $form.Location = New-Object System.Drawing.Point($tx, $ty)
    Set-FrostedBack $form $Cream 240

    [void](Add-CuteEmoji $form '👀' 12 10 56 64 22)
    $lbl = Add-CuteLabel $form $Message 74 12 ($w - 96) 60 14 $script:FontCute ([System.Drawing.FontStyle]::Regular) $Ink
    $lbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft

    try {
        $form.Show()
        Invoke-SlideIn $form $tx $ty 56 0
        $end = (Get-Date).AddSeconds(5.0)
        while ((Get-Date) -lt $end) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 50
        }
        Invoke-FadeOut $form 22
    } finally {
        try { $form.Close() } catch { }
        try { $form.Dispose() } catch { }
    }
}

function Show-QuietCard([string]$Title, [string]$Body, [int]$Seconds) {
    $form = New-Object NoActivateForm
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $form.StartPosition   = [System.Windows.Forms.FormStartPosition]::Manual
    $form.TopMost         = $true
    $form.ShowInTaskbar   = $false
    $form.BackColor       = $Cream
    $form.Size            = New-Object System.Drawing.Size(520, 98)
    Set-RoundRegion $form 22

    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $tx = [int]($wa.Right - 542)
    $ty = [int]($wa.Bottom - 120)
    $form.Location = New-Object System.Drawing.Point($tx, $ty)
    Set-FrostedBack $form $Cream 232

    [void](Add-CuteEmoji $form '🍵' 14 8 46 46 20)
    [void](Add-CuteLabel $form $Title 74 10 430 34 14 $script:FontCute ([System.Drawing.FontStyle]::Regular) $Ink)
    [void](Add-CuteLabel $form $Body  74 46 430 46 12 $script:FontBody ([System.Drawing.FontStyle]::Regular) $InkSoft)

    try {
        $form.Show()
        Invoke-SlideIn $form $tx $ty 64 0
        $end = (Get-Date).AddSeconds($Seconds)
        while ((Get-Date) -lt $end) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 50
        }
        Invoke-FadeOut $form 24
    } finally {
        try { $form.Close() } catch { }
        try { $form.Dispose() } catch { }
    }
}

# 90 分钟档
function Show-NormalCard([string]$Title, [string]$Body, [int]$SnoozeMinutes, [string]$NightNote) {
    $script:CardResult = 'timeout'
    $timerMs = 40000

    # 高度跟着内容走：没有夜间提示时不留那块空白
    $btnY = 116
    $h    = 184
    if ($NightNote) { $btnY = 146; $h = 214 }

    $form = New-CuteCard 500 $h $Cream $CreamBorder 26

    [void](Add-CuteEmoji $form '🧘' 16 10 46 46 20)
    [void](Add-CuteLabel $form $Title 74 14 410 36 17 $script:FontCute ([System.Drawing.FontStyle]::Regular) $Ink)
    [void](Add-CuteLabel $form $Body  26 56 448 30 13 $script:FontBody ([System.Drawing.FontStyle]::Regular) $InkSoft)
    if ($NightNote) {
        [void](Add-CuteLabel $form $NightNote 26 88 448 26 11 $script:FontBody ([System.Drawing.FontStyle]::Regular) ([System.Drawing.Color]::FromArgb(150, 138, 164)))
    }

    $resetSb  = { $script:CardResult = 'reset';  Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure()
    $snoozeSb = { $script:CardResult = 'snooze'; Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure()

    [void](Add-CuteButton $form '我休息好了' 26 $btnY 212 50 $Pink ([System.Drawing.Color]::White) 25 $resetSb)
    [void](Add-CuteButton $form ('再玩 {0} 分钟' -f $SnoozeMinutes) 246 $btnY 228 50 $SoftGray $InkSoft 25 $snoozeSb)

    $form.Add_Shown({ Invoke-SlideIn $form $form.Left $form.Top 0 46 }.GetNewClosure())

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = $timerMs
    $timer.Add_Tick({ $timer.Stop(); Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure())

    try {
        $timer.Start()
        [void]$form.ShowDialog()
    } finally {
        $timer.Dispose()
        $form.Dispose()
    }
    if ($script:CardResult -eq 'snooze') { return ('snooze:' + $SnoozeMinutes) }
    return $script:CardResult
}

# 120 分钟档
function Show-StrictCard([string]$Title, [string]$Body, [int]$SnoozeMinutes, [string]$NightNote) {
    $script:CardResult = 'timeout'
    # 夜间提示和「先站起来」共用同一行，不额外占高度
    if (-not $NightNote) { $NightNote = '先站起来，再点它' }

    $form = New-CuteCard 512 214 $Cream ([System.Drawing.Color]::FromArgb(255, 224, 208)) 26

    [void](Add-CuteEmoji $form '🚶' 16 10 46 46 20)
    [void](Add-CuteLabel $form $Title 74 14 420 36 17 $script:FontCute ([System.Drawing.FontStyle]::Regular) $Ink)
    [void](Add-CuteLabel $form $Body  26 56 460 30 13 $script:FontBody ([System.Drawing.FontStyle]::Regular) $InkSoft)
    [void](Add-CuteLabel $form $NightNote 26 88 460 26 11 $script:FontBody ([System.Drawing.FontStyle]::Regular) ([System.Drawing.Color]::FromArgb(150, 138, 164)))

    $resetSb  = { $script:CardResult = 'reset';  Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure()
    $snoozeSb = { $script:CardResult = 'snooze'; Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure()

    [void](Add-CuteButton $form '我休息好了' 26 146 218 50 $Orange ([System.Drawing.Color]::White) 25 $resetSb)
    [void](Add-CuteButton $form ('再撑 {0} 分钟' -f $SnoozeMinutes) 256 146 230 50 $SoftGray $InkSoft 25 $snoozeSb)

    $form.Add_Shown({ Invoke-SlideIn $form $form.Left $form.Top 0 48 }.GetNewClosure())

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 600000
    $timer.Add_Tick({ $timer.Stop(); Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure())

    try {
        [System.Media.SystemSounds]::Exclamation.Play()
        $timer.Start()
        [void]$form.ShowDialog()
    } finally {
        $timer.Dispose()
        $form.Dispose()
    }
    if ($script:CardResult -eq 'snooze') { return ('snooze:' + $SnoozeMinutes) }
    return $script:CardResult
}

# 180 分钟档
function Show-OverlayCard([string]$Title, [string]$Body, [int]$Seconds, [string]$NightNote) {
    $script:CardResult = 'timeout'
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds

    # 底层：半透明深色纱（只负责压暗，不含控件，避免文字/按钮跟着变透明）
    $dim = New-Object System.Windows.Forms.Form
    $dim.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $dim.StartPosition   = [System.Windows.Forms.FormStartPosition]::Manual
    $dim.TopMost         = $true
    $dim.ShowInTaskbar   = $false
    $dim.BackColor       = [System.Drawing.Color]::FromArgb(12, 9, 18)
    $dim.Opacity         = 0.82
    $dim.Bounds          = $bounds

    # 上层：100% 不透明，靠 TransparencyKey 做镂空，文字和按钮才是实心的
    $form = New-Object System.Windows.Forms.Form
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $form.StartPosition   = [System.Windows.Forms.FormStartPosition]::Manual
    $form.TopMost         = $true
    $form.ShowInTaskbar   = $false
    $form.BackColor       = [System.Drawing.Color]::FromArgb(1, 2, 3)
    $form.TransparencyKey = [System.Drawing.Color]::FromArgb(1, 2, 3)
    $form.Bounds          = $bounds

    $cx = [int]($bounds.Width / 2)
    $cy = [int]($bounds.Height / 2)

    $count = Add-CuteLabel $form ([string]$Seconds) 0 ($cy - 306) $bounds.Width 180 106 $script:FontCute ([System.Drawing.FontStyle]::Regular) ([System.Drawing.Color]::FromArgb(255, 217, 230))
    $count.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter

    $t = Add-CuteLabel $form $Title 0 ($cy - 108) $bounds.Width 64 32 $script:FontCute ([System.Drawing.FontStyle]::Regular) ([System.Drawing.Color]::FromArgb(255, 246, 250))
    $t.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter

    $b = Add-CuteLabel $form $Body 0 ($cy - 34) $bounds.Width 46 17 $script:FontBody ([System.Drawing.FontStyle]::Regular) ([System.Drawing.Color]::FromArgb(226, 219, 236))
    $b.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter

    if ($NightNote) {
        $nn = Add-CuteLabel $form $NightNote 0 ($cy + 22) $bounds.Width 38 13.5 $script:FontBody ([System.Drawing.FontStyle]::Regular) ([System.Drawing.Color]::FromArgb(200, 190, 216))
        $nn.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    }

    $resetSb  = { $script:CardResult = 'reset';  $form.Close() }.GetNewClosure()
    $snoozeSb = { $script:CardResult = 'snooze'; $form.Close() }.GetNewClosure()

    $bw = 264
    [void](Add-CuteButton $form '我休息好了' ($cx - $bw - 16) ($cy + 78) $bw 58 $Pink ([System.Drawing.Color]::White) 29 $resetSb 15)
    [void](Add-CuteButton $form '稍后再说' ($cx + 16) ($cy + 78) $bw 58 ([System.Drawing.Color]::FromArgb(88, 82, 104)) ([System.Drawing.Color]::FromArgb(240, 236, 246)) 29 $snoozeSb 15)

    $left = $Seconds
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 1000
    $timer.Add_Tick({
        $left = $left - 1
        if ($left -le 0) { $timer.Stop(); $form.Close(); return }
        $count.Text = [string]$left
    }.GetNewClosure())

    try {
        [System.Media.SystemSounds]::Hand.Play()
        $dim.Opacity = 0.0
        $dim.Show()
        # 压暗层缓缓上来，文字层再出现 —— 不会「啪」一下黑屏
        if (Test-Animation) {
            $ms = [int][math]::Max(160, (Get-AnimationMs 240) + 20)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($sw.ElapsedMilliseconds -lt $ms) {
                $pp = [double]$sw.ElapsedMilliseconds / $ms
                if ($pp -gt 1) { $pp = 1 }
                $dim.Opacity = 0.82 * (1 - [math]::Pow(1 - $pp, 3))
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 10
            }
            $sw.Stop()
        }
        $dim.Opacity = 0.82
        $timer.Start()
        [void]$form.ShowDialog()
    } finally {
        $timer.Dispose()
        $form.Dispose()
        if (Test-Animation) {
            try {
                $sw2 = [System.Diagnostics.Stopwatch]::StartNew()
                while ($sw2.ElapsedMilliseconds -lt 220) {
                    $pp2 = [double]$sw2.ElapsedMilliseconds / 220
                    if ($pp2 -gt 1) { $pp2 = 1 }
                    $dim.Opacity = 0.82 * (1 - $pp2 * $pp2)
                    [System.Windows.Forms.Application]::DoEvents()
                    Start-Sleep -Milliseconds 10
                }
                $sw2.Stop()
            } catch { }
        }
        try { $dim.Close() } catch { }
        try { $dim.Dispose() } catch { }
    }
    return $script:CardResult
}

# 通用文字卡片（周报等）
function Show-TextCard([string]$Title, [string]$Emoji, [string[]]$Lines, [int]$Width) {
    $script:CardResult = 'timeout'
    $bodyText = ($Lines -join [Environment]::NewLine)
    $h = 138 + ($Lines.Count * 30)
    if ($h -lt 208) { $h = 208 }

    $form = New-CuteCard $Width $h $Cream $CreamBorder 28

    [void](Add-CuteEmoji $form $Emoji 16 8 46 46 20)
    [void](Add-CuteLabel $form $Title 74 12 ($Width - 96) 36 17 $script:FontCute ([System.Drawing.FontStyle]::Regular) $Ink)
    [void](Add-CuteLabel $form $bodyText 26 54 ($Width - 52) ($Lines.Count * 30 + 8) 12.5 $script:FontBody ([System.Drawing.FontStyle]::Regular) $InkSoft)

    $closeSb = { $script:CardResult = 'ok'; Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure()
    [void](Add-CuteButton $form '知道啦' 26 ($h - 66) 196 50 $Pink ([System.Drawing.Color]::White) 25 $closeSb 13.5)

    $form.Add_Shown({ Invoke-SlideIn $form $form.Left $form.Top 0 50 }.GetNewClosure())

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 60000
    $timer.Add_Tick({ $timer.Stop(); Invoke-FadeOut $form 24 340; $form.Close() }.GetNewClosure())

    try {
        $timer.Start()
        [void]$form.ShowDialog()
    } finally {
        $timer.Dispose()
        $form.Dispose()
    }
    return $script:CardResult
}

# ---------------- 文案 ----------------

$MsgLight = @(
    '眨眼 20 次',
    '看远处 20 秒',
    '坐直，松肩',
    '喝口水吧'
)
$MsgNormalTitle = '起来走两步'
$MsgNormal = @(
    '已坐 {0} 分钟，接杯水去。',
    '站起来，伸个懒腰。',
    '去窗边看看远处。'
)
$MsgStrictTitle = '眼睛在抗议了'
$MsgStrict = @(
    '已连续 {0} 分钟，走 5 分钟。',
    '离开椅子 5 分钟再回来。'
)
$MsgOverlayTitle = '起来，歇 20 秒'
$MsgOverlay = @(
    '已盯屏幕 {0} 分钟。站起来，看远处。',
    '现在离开椅子，眼睛歇一下。'
)

function Get-NightNote {
    if (-not (Test-Night)) { return '' }
    $t = (Get-Date).ToString('HH:mm')
    if ($Cfg.NightDim) { return ('现在 {0}，屏幕已自动压暗。' -f $t) }
    return ('现在 {0}，屏幕亮度调低些。' -f $t)
}

# ---------------- 周报 ----------------

function Get-WeekLines {
    $st = Read-State
    $rows = @(@($st.History) | Sort-Object Date | Select-Object -Last 7)
    if ($rows.Count -eq 0) { return @('还没有数据，先正常用几天再来看看。') }

    $total = ($rows | Measure-Object -Property Seconds -Sum).Sum
    $avg = [double]$total / [double]$rows.Count
    $valid = 0; $fake = 0
    foreach ($r in $rows) {
        if ($null -ne $r.Valid) { $valid += [int]$r.Valid }
        if ($null -ne $r.Fake) { $fake += [int]$r.Fake }
    }

    $maxRow = $rows | Sort-Object { [double]$_.Longest } -Descending | Select-Object -First 1
    $hours = New-Object 'double[]' 24
    foreach ($r in $rows) {
        $hh = @($r.Hours)
        for ($k = 0; $k -lt 24 -and $k -lt $hh.Count; $k++) { $hours[$k] += [double]$hh[$k] }
    }
    $peak = 0
    for ($k = 1; $k -lt 24; $k++) { if ($hours[$k] -gt $hours[$peak]) { $peak = $k } }

    $lines = @()
    $lines += ('本周 {0} · 日均 {1}' -f (Format-Minutes ([double]$total)), (Format-Minutes $avg))
    $lines += ('最长一口气 {0}（{1}）' -f (Format-Minutes ([double]$maxRow.Longest)), (Get-WeekdayCn $maxRow.Date))
    $lines += ('真休 {0} 次 · 假休 {1} 次' -f $valid, $fake)
    if ($hours[$peak] -gt 0) { $lines += ('最集中在 {0:D2}:00-{1:D2}:00' -f $peak, (($peak + 1) % 24)) } else { $lines += '时段数据还不够' }

    $advice = '节奏不错，继续保持。'
    if ([double]$total -le 0) { $advice = '刚装上，用两天再看。' }
    elseif ($fake -gt $valid) { $advice = '假休息偏多，起身别省。' }
    elseif ($avg -gt 21600) { $advice = '每天超 6 小时，晚上少看屏幕。' }
    elseif (($peak -ge 22 -or $peak -le 2) -and $hours[$peak] -gt 0) { $advice = '深夜用得最多，尽量往前挪。' }
    $lines += ('小结：' + $advice)
    return $lines
}

function Show-WeeklyCard {
    [void](Show-TextCard '本周护眼小报告' '🍀' (Get-WeekLines) 520)
}

# ---------------- 预览 ----------------

if ($Test) {
    $n = $TierTotal
    switch ($Test) {
        'light'   { Show-LightToast (Choose $MsgLight) }
        'quiet'   { Show-QuietCard $MsgNormalTitle ((Choose $MsgNormal) -f $TierMinutes[[math]::Min(1, $n - 1)]) 14 }
        'normal'  { [void](Show-NormalCard $MsgNormalTitle ((Choose $MsgNormal) -f $TierMinutes[[math]::Min(1, $n - 1)]) 5 (Get-NightNote)) }
        'strict'  { [void](Show-StrictCard $MsgStrictTitle ((Choose $MsgStrict) -f $TierMinutes[[math]::Min(2, $n - 1)]) 10 (Get-NightNote)) }
        'overlay' { [void](Show-OverlayCard $MsgOverlayTitle ((Choose $MsgOverlay) -f $TierMinutes[[math]::Min(3, $n - 1)]) 20 (Get-NightNote)) }
        'stats'   { Show-WeeklyCard }
    }
    Write-Host '预览结束。'
    return
}

# ---------------- 查询 ----------------

if ($RestoreScreen) {
    $ok = [Win32Probe]::ResetTint()
    Write-Host ('屏幕色温已还原：' + $(if ($ok) { '成功' } else { '失败（驱动可能不支持）' }))
    return
}

if ($Week) {
    Write-Host ''
    Write-Host '护眼提醒 · 本周复盘' -ForegroundColor Cyan
    foreach ($l in (Get-WeekLines)) { Write-Host ('  ' + $l) }
    Write-Host ''
    return
}

if ($Status) {
    $state = Read-State
    $isRunning = $false
    try {
        $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
            Where-Object { $_.CommandLine -like '*EyeCareReminder.ps1*' -and $_.CommandLine -notlike '*-Status*' })
        $isRunning = ($procs.Count -gt 0)
    } catch { }

    Write-Host ''
    Write-Host '护眼提醒 · 当前状态' -ForegroundColor Cyan
    Write-Host ('  后台计时   ：' + $(if ($isRunning) { '运行中' } else { '未运行 / 已停止' }))
    Write-Host ('  本轮已连续 ：{0} 分钟' -f [int][math]::Round($state.ActiveSeconds / 60))
    if ($state.TierIndex -lt $TierTotal) {
        $left = [int][math]::Round(($TierSeconds[$state.TierIndex] - $state.ActiveSeconds) / 60)
        if ($left -lt 0) { $left = 0 }
        Write-Host ('  下一档     ：{0} 分钟（还差 {1} 分钟；全屏时首档 {2} 分钟）' -f $TierMinutes[$state.TierIndex], $left, $Cfg.FullscreenFirstMinutes)
    } else {
        Write-Host '  下一档     ：本轮到顶，休息后自动开新一轮'
    }
    if ($state.SnoozeUntil) {
        try { if ([datetime]::Parse($state.SnoozeUntil) -gt (Get-Date)) { Write-Host ('  延后中     ：{0} 再提醒' -f ([datetime]::Parse($state.SnoozeUntil)).ToString('HH:mm:ss')) } } catch { }
    }
    Write-Host ('  今天累计   ：{0}，最长连续 {1}' -f (Format-Minutes $state.TodaySeconds), (Format-Minutes $state.TodayLongest))
    Write-Host ('  休息质量   ：有效 {0} 次，假休息 {1} 次，已提醒 {2} 次' -f $state.TodayValidRests, $state.TodayFakeRests, $state.TodayReminders)
    Write-Host ('  分档       ：{0}' -f (($TierMinutes | ForEach-Object { "$_ 分钟" }) -join ' → '))
    if ($Cfg.NightDim) {
        Write-Host ('  夜间       ：已开启自动压亮度/蓝光（{0} 点 - {1} 点）' -f $Cfg.NightStart, $Cfg.NightEnd)
    } else {
        Write-Host '  夜间       ：只提示，不自动改屏幕（要自动改：把 config.json 里 NightDim 设为 true）'
    }
    Write-Host ('  空闲判定   ：连续 {0} 分钟无操作视为休息，不计时' -f $Cfg.IdleMinutes)
    Write-Host ''
    return
}

if ($Stats) {
    $state = Read-State
    $rows = @(@($state.History) | Sort-Object Date | Select-Object -Last 7)
    Write-Host ''
    Write-Host '护眼提醒 · 近 7 天' -ForegroundColor Cyan
    if ($rows.Count -eq 0) {
        Write-Host '  还没有统计数据，用几天再来看。'
    } else {
        foreach ($row in $rows) {
            $v = 0; $f = 0
            if ($null -ne $row.Valid) { $v = [int]$row.Valid }
            if ($null -ne $row.Fake) { $f = [int]$row.Fake }
            Write-Host ('  {0}   用电脑 {1,-14} 最长连续 {2,-14} 真休 {3,-3} 假休 {4,-3} 提醒 {5}' -f $row.Date, (Format-Minutes ([double]$row.Seconds)), (Format-Minutes ([double]$row.Longest)), $v, $f, $row.Reminders)
        }
    }
    Write-Host ''
    return
}

# ---------------- 后台计时主循环 ----------------

$mutex = New-Object System.Threading.Mutex($false, 'Local\EyeCareReminder_SingleInstance')
$hasLock = $false
try { $hasLock = $mutex.WaitOne(0) } catch { $hasLock = $false }
if (-not $hasLock) { return }

$state = Read-State
Sync-Today $state
Save-State $state

try { [void][Win32Probe]::ResetTint() } catch { }

Write-Log ('启动计时：分档 {0} 分钟，全屏首档 {1} 分钟，空闲阈值 {2} 分钟，夜间自动压光 {3}' -f ($TierMinutes -join '/'), $Cfg.FullscreenFirstMinutes, $Cfg.IdleMinutes, $Cfg.NightDim)

$lastTick = Get-Date
$ticksSinceSave = 0

try {
    while ($true) {
        try {
            # 休息校验期间 5 秒轮询，其它时候 30 秒
            $sleepSeconds = 30
            if ($state.RestCheckUntil) {
                try { if ([datetime]::Parse($state.RestCheckUntil) -gt (Get-Date)) { $sleepSeconds = 5 } } catch { }
            }
            Start-Sleep -Seconds $sleepSeconds

            $now = Get-Date
            $delta = ($now - $lastTick).TotalSeconds
            $lastTick = $now
            if ($delta -lt 0 -or $delta -gt 90) { $delta = 0 }

            if ((Get-Today) -ne $state.Today) {
                Write-Log ('跨天收尾 {0}：累计 {1} 分钟，最长 {2} 分钟，真休 {3}，假休 {4}' -f $state.Today, [int][math]::Round($state.TodaySeconds / 60), [int][math]::Round($state.TodayLongest / 60), $state.TodayValidRests, $state.TodayFakeRests)
                Sync-Today $state
            }

            $idle = Get-IdleSeconds

            # 计时
            if ($idle -lt $IdleSeconds) {
                $state.ActiveSeconds += $delta
                $state.TodaySeconds  += $delta
                $state.Hours[$now.Hour] = [double]$state.Hours[$now.Hour] + $delta
                if ($state.ActiveSeconds -gt $state.TodayLongest) { $state.TodayLongest = $state.ActiveSeconds }
            }

            # 「我已休息」后的离开校验
            if ($state.RestCheckUntil) {
                $until = $null
                try { $until = [datetime]::Parse($state.RestCheckUntil) } catch { }
                if ($until -and $now -le $until) {
                    if ($idle -gt $state.RestCheckMaxIdle) { $state.RestCheckMaxIdle = $idle }
                    if ($state.RestCheckMaxIdle -ge [double]$Cfg.RestCheckSeconds) {
                        $state.TodayValidRests += 1
                        Write-Log ('休息校验通过：离开 {0} 秒' -f [int]$state.RestCheckMaxIdle)
                        $state.RestCheckUntil = ''
                        $state.RestCheckMaxIdle = 0.0
                        Show-LightToast '休息有效，眼睛记你一功 ✓'
                    }
                } else {
                    if ($state.RestCheckMaxIdle -lt [double]$Cfg.RestCheckSeconds) {
                        $state.TodayFakeRests += 1
                        Write-Log '休息校验未通过：只点了按钮，人没离开'
                    } else {
                        $state.TodayValidRests += 1
                        Write-Log ('休息校验通过（延时采样）：离开 {0} 秒' -f [int]$state.RestCheckMaxIdle)
                    }
                    $state.RestCheckUntil = ''
                    $state.RestCheckMaxIdle = 0.0
                }
            }

            # 夜间自动压亮度 / 蓝光（默认关闭）
            $night = Test-Night
            if ($Cfg.NightDim -and $night -and -not $state.NightDimmed) {
                $ok = $false
                try { $ok = [Win32Probe]::ApplyTint([double]$Cfg.NightDimBrightness, 1.0, 0.95, [double]$Cfg.NightDimBlue) } catch { }
                $state.NightDimmed = $true
                Write-Log ('夜间压光已开启（{0}）' -f $(if ($ok) { '成功' } else { '驱动不支持' }))
            }
            elseif ((-not $night) -and $state.NightDimmed) {
                try { [void][Win32Probe]::ResetTint() } catch { }
                $state.NightDimmed = $false
                Write-Log '白天到了，已还原屏幕色温'
            }

            # 到档判断（全屏时首档提前）
            $fs = Test-Fullscreen
            if ($state.TierIndex -lt $TierTotal) {
                $threshold = $TierSeconds[$state.TierIndex]
                if ($fs -and $state.TierIndex -eq 0 -and $FullscreenFirstSeconds -lt $threshold) { $threshold = $FullscreenFirstSeconds }

                if ($state.ActiveSeconds -ge $threshold) {
                    $i = $state.TierIndex
                    $snoozing = $false
                    if ($state.SnoozeUntil) {
                        try { if ([datetime]::Parse($state.SnoozeUntil) -gt (Get-Date)) { $snoozing = $true } } catch { }
                    }

                    if ($snoozing) {
                        # 延后中，等时间到了再触发
                    }
                    else {
                        $state.SnoozeUntil = ''
                        $result = 'timeout'
                        if ($fs -and $i -lt 2) {
                            if ($i -eq 0) { Show-QuietCard '眨眼 / 远眺一下' (Choose $MsgLight) 10 }
                            else { Show-QuietCard $MsgNormalTitle ((Choose $MsgNormal) -f $TierMinutes[$i]) 14 }
                            $result = 'quiet'
                        }
                        else {
                            $nightNote = Get-NightNote
                            switch ($i) {
                                0 { Show-LightToast (Choose $MsgLight); $result = 'light' }
                                1 { $result = Show-NormalCard $MsgNormalTitle ((Choose $MsgNormal) -f $TierMinutes[$i]) 5 $nightNote }
                                2 { $result = Show-StrictCard $MsgStrictTitle ((Choose $MsgStrict) -f $TierMinutes[$i]) 10 $nightNote }
                                3 { $result = Show-OverlayCard $MsgOverlayTitle ((Choose $MsgOverlay) -f $TierMinutes[$i]) 20 $nightNote }
                                default { $result = Show-NormalCard $MsgNormalTitle ((Choose $MsgNormal) -f $TierMinutes[$i]) 5 $nightNote }
                            }
                        }
                        if ($i -gt 0) { $state.TodayReminders += 1 }
                        Write-Log ('第 {0} 档提醒（{1} 分钟）已显示，结果：{2}' -f ($i + 1), $TierMinutes[$i], $result)

                        if ($result -eq 'reset') {
                            $state.ActiveSeconds = 0.0
                            $state.TierIndex = 0
                            $state.RestCheckUntil = (Get-Date).AddSeconds([double]$Cfg.RestCheckWindowSeconds).ToString('o')
                            $state.RestCheckMaxIdle = 0.0
                            Write-Log ('用户点了「我已休息」，开始 {0} 秒离开校验' -f $Cfg.RestCheckWindowSeconds)
                        }
                        elseif ($result -like 'snooze:*') {
                            $mins = [int]$result.Split(':')[1]
                            $state.SnoozeUntil = (Get-Date).AddMinutes($mins).ToString('o')
                            Write-Log ('用户选择延后 {0} 分钟' -f $mins)
                        }
                        else {
                            $state.TierIndex = $i + 1
                            if ($state.TierIndex -ge $TierTotal) {
                                $state.ActiveSeconds = 0.0
                                $state.TierIndex = 0
                                Write-Log '本轮分档走完，重置为新一轮'
                            }
                        }
                        $lastTick = Get-Date
                    }
                }
            }

            # 每周复盘
            $dw = (Get-Date).DayOfWeek.ToString()
            if ($dw -eq [string]$Cfg.WeeklyReportDay -and (Get-Date).Hour -ge [int]$Cfg.WeeklyReportHour -and $state.LastWeekly -ne (Get-Today)) {
                Sync-Today $state
                Save-State $state
                Write-Log '生成本周护眼报告'
                Show-WeeklyCard
                $state.LastWeekly = (Get-Today)
                $lastTick = Get-Date
            }

            $ticksSinceSave += 1
            if ($ticksSinceSave -ge 2) {
                Sync-Today $state
                Save-State $state
                $ticksSinceSave = 0
            }
        } catch {
            Write-Log ('异常：' + $_.Exception.Message)
            Start-Sleep -Seconds 30
        }
    }
}
finally {
    try { [void][Win32Probe]::ResetTint() } catch { }
    try { Save-State $state } catch { }
    Write-Log '计时进程退出，已还原屏幕色温'
}
