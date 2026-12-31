# PSWRebootScreen.ps1 v1.4 (PSWloader v1.4) - full-screen "processing updates / restarting" cover matching the modern
# Windows Setup status card (installer/pswui/pswui.c paint_full_status) and PSWUpdateScreen.ps1: dark graphite backdrop,
# centered console update card with PSWloader emblem + wordmark, status badge, heading, live step text and pill activity strip.
# Shown (1) right after "Restart now" is picked, during the shutdown countdown, and (2) on the following boot(s) by the
# per-session logon task while C:\PSWSetup\Update\reboot-pending.txt exists - so a branded screen always shows that the update
# is being applied and the console restarts, instead of a blank desktop between the reboots. It closes itself when the marker
# is gone (the update finished) or after -MaxSeconds.
# Marker reboot-pending.txt (optional, key=value per line): phase=restarting|applying ; step=<text> ; stage=<n>
# -Preview <png> renders a sample into a picture instead of showing the window.
param(
  [string]$Marker   = 'C:\PSWSetup\Update\reboot-pending.txt',
  [string]$Phase    = '',
  [int]   $MaxSeconds = 300,
  [string]$Preview  = '',
  [string]$Lang     = ''
)
$ErrorActionPreference = 'Stop'
# No pending update -> exit at once (the logon task runs this at every sign-in; no window should flash when idle).
if (-not $Preview -and -not (Test-Path -LiteralPath $Marker)) { return }
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
try { [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly } catch { }  # software rendering, independent of the GPU driver
foreach ($lp in @((Join-Path $PSScriptRoot 'PSWLang.ps1'), "$env:ProgramFiles\PSWloader\PSWLang.ps1", 'C:\PSWSetup\Update\PSWLang.ps1', (Join-Path (Split-Path -Parent $PSScriptRoot) 'dashboard\PSWLang.ps1'))) {
  if ($lp -and (Test-Path -LiteralPath $lp)) { try { . $lp; Initialize-PswLang $Lang; break } catch { } }
}
if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L([string]$s) { $s } }

# v1.2: block keyboard and mouse while the fullscreen reboot cover is active (Ctrl+Alt+Del stays with Windows)
if (-not $Preview -and -not ('PswUpdBlock.Hooks' -as [type])) {
  Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
namespace PswUpdBlock {
  public static class Hooks {
    delegate IntPtr Proc(int code, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, Proc fn, IntPtr mod, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int code, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    static Proc kp = Hook, mp = Hook; static IntPtr kh = IntPtr.Zero, mh = IntPtr.Zero;
    public static volatile bool Block;
    static IntPtr Hook(int code, IntPtr w, IntPtr l) { if (code >= 0 && Block) return (IntPtr)1; return CallNextHookEx(IntPtr.Zero, code, w, l); }
    public static void On() { Block = true; IntPtr m = GetModuleHandle(null);
      if (kh == IntPtr.Zero) kh = SetWindowsHookEx(13, kp, m, 0); if (mh == IntPtr.Zero) mh = SetWindowsHookEx(14, mp, m, 0); }
    public static void Off() { Block = false;
      if (kh != IntPtr.Zero) { UnhookWindowsHookEx(kh); kh = IntPtr.Zero; } if (mh != IntPtr.Zero) { UnhookWindowsHookEx(mh); mh = IntPtr.Zero; } }
  }
}
'@
}

$ph = if ($Phase) { $Phase } else { 'restarting' }
if (Test-Path -LiteralPath $Marker) {
  foreach ($ln in (Get-Content -LiteralPath $Marker -ErrorAction SilentlyContinue)) {
    if ($ln -match '^\s*phase\s*=\s*(.+)$' -and -not $Phase) { $ph = $Matches[1].Trim() }
  }
}
if ($ph -eq 'applying') {
  $sub = L 'PSWloader is finishing driver setup and restarts once more. Please do not switch it off.'
} else {
  $sub = L 'PSWloader is verifying and applying the update. Please do not switch it off.'
}
$headText  = [Security.SecurityElement]::Escape((L 'Processing updates ...'))
$subEsc    = [Security.SecurityElement]::Escape($sub)
$noteText  = [Security.SecurityElement]::Escape((L 'Please keep the console switched on'))

$xaml = @"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
      Background="#141518" TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="Grayscale" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center" Width="580">
    <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,0,28">
      <Grid Width="34" Height="34">
        <Border CornerRadius="17" Background="#3478D6"/>
        <Path Data="M11.2,10.2 L17.6,17 L11.2,23.8 M18.2,10.2 L24.6,17 L18.2,23.8" Stroke="#141518" StrokeThickness="2.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
      </Grid>
      <TextBlock VerticalAlignment="Center" Margin="12,0,0,0" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="22" FontWeight="SemiBold">
        <Run Text="PSW" Foreground="#F2F4F7"/><Run Text="loader" Foreground="#3478D6"/>
      </TextBlock>
    </StackPanel>
    <TextBlock Text="$headText" Foreground="#F2F4F7" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="26" HorizontalAlignment="Left" Margin="0,0,0,10"/>
    <TextBlock x:Name="Sub" Text="$subEsc" Foreground="#868D9A" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14.5" LineHeight="21" HorizontalAlignment="Left" TextWrapping="Wrap" Margin="0,0,0,28"/>
    <Border Height="1" Background="#262930" Margin="0,0,0,20"/>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Border x:Name="D0" Width="7" Height="7" CornerRadius="3.5" Margin="0,0,8,0" Background="#2A2E37"/>
        <Border x:Name="D1" Width="7" Height="7" CornerRadius="3.5" Margin="0,0,8,0" Background="#2A2E37"/>
        <Border x:Name="D2" Width="7" Height="7" CornerRadius="3.5" Background="#2A2E37"/>
      </StackPanel>
      <TextBlock Grid.Column="1" Text="$noteText" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12.5" Foreground="#7E8591" HorizontalAlignment="Right" VerticalAlignment="Center"/>
    </Grid>
  </StackPanel>
</Grid>
"@

$win = New-Object System.Windows.Window
$win.WindowStyle = 'None'
$win.ResizeMode = 'NoResize'
$win.WindowState = 'Maximized'
$win.Topmost = $true
$win.ShowInTaskbar = $false
$win.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#141518')
$win.Cursor = [System.Windows.Input.Cursors]::None
$win.Content = [Windows.Markup.XamlReader]::Parse($xaml)

$blue = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#3478D6')
$off  = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#2A2E37')
$dots = @($win.Content.FindName('D0'), $win.Content.FindName('D1'), $win.Content.FindName('D2'))

if ($Preview) {
  for ($i = 0; $i -lt 3; $i++) { if ($i -lt 2) { $dots[$i].Background = $blue } }   # a lit sample
  $c = $win.Content; $c.Width = 1280; $c.Height = 720
  $c.Measure([System.Windows.Size]::new(1280, 720)); $c.Arrange([System.Windows.Rect]::new(0, 0, 1280, 720)); $c.UpdateLayout()
  $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap 1280, 720, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
  $rtb.Render($c)
  $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
  $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  $fs = [IO.File]::Open($Preview, 'Create'); $enc.Save($fs); $fs.Close(); return
}

$subCtrl = $win.Content.FindName('Sub')
try {
  if (-not ('PswCoverTop.Native' -as [type])) {
    Add-Type -Namespace PswCoverTop -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetWindowPos(System.IntPtr hWnd, System.IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
'@
  }
} catch { }
$win.Add_PreviewKeyDown({ $_.Handled = $true })
$win.Add_KeyDown({ $_.Handled = $true })
$win.Add_Deactivated({ try { $this.Topmost = $true; $this.Activate() | Out-Null } catch { } })
$script:elapsed = 0
$script:ticks = 0
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(400)
$timer.Add_Tick({
  $script:elapsed += 0.4; $script:ticks++
  if ($script:elapsed -ge $MaxSeconds -or -not (Test-Path -LiteralPath $Marker)) { $timer.Stop(); $win.Close(); return }
  try {
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
    if ($h -ne [IntPtr]::Zero) { [void][PswCoverTop.Native]::SetWindowPos($h, [IntPtr](-1), 0, 0, 0, 0, 0x0013) }
  } catch { }
  if ($script:ticks % 5 -eq 0) {
    try {
      foreach ($ln in (Get-Content -LiteralPath $Marker -ErrorAction SilentlyContinue)) {
        if ($ln -match '^\s*step\s*=\s*(.+)$') { $st = $Matches[1].Trim(); if ($st) { $subCtrl.Text = (L "$st. Please do not switch it off.") } }
      }
    } catch { }
  }
  $lit = [int]([math]::Floor($script:elapsed / 0.4)) % 4       # same activity mark as pswui: (tick/400)%4
  for ($i = 0; $i -lt 3; $i++) { $dots[$i].Background = $(if ($i -lt $lit) { $blue } else { $off }) }
})
$win.Add_ContentRendered({ try { [PswUpdBlock.Hooks]::On() } catch { }; $timer.Start(); $win.Activate() | Out-Null })
try { [void]$win.ShowDialog() } finally { try { [PswUpdBlock.Hooks]::Off() } catch { } }
