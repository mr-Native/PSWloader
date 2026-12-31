# PSWUpdateScreen.ps1 v1.4 (PSWloader v1.4) - full-screen update screen, started by the PSWloader Dashboard when "Start
# update now" is clicked: centered modern Console Update card with the PSWloader mark, progress bar with percentage and every
# step of the install live (the lines PSWUpdate.ps1 writes to C:\PSWSetup\Update\progress.txt, done with a check mark, the
# running one highlighted). Keyboard and mouse are blocked while it runs (low-level hooks of this window's thread - no
# administrator rights needed; Ctrl+Alt+Del stays with Windows), the cursor is hidden. The update worker (PSWUpdateRun.ps1,
# task "PSWloader Update") restarts Windows by itself when the install is done. If the install fails, the screen shows why,
# gives keyboard and mouse back and offers "Close".
# It never stays blocked: input comes back when the install has not begun after 75 s, when Windows has not restarted 150 s after
# "restarting", and after -MaxMinutes (45) in any case. -Preview <png> renders a sample.
param([string]$Progress = 'C:\PSWSetup\Update\progress.txt', [string]$Status = "$env:ProgramData\PSWloader\update\status.json",
      [int]$MaxMinutes = 45, [string]$Preview = '', [switch]$PreviewCancel, [switch]$PreviewCancelling, [int]$PreviewEsc = 0, [string]$Lang = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
try { [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly } catch { }   # independent of the GPU driver
foreach ($lp in @((Join-Path $PSScriptRoot 'PSWLang.ps1'), "$env:ProgramFiles\PSWloader\PSWLang.ps1", 'C:\PSWSetup\Update\PSWLang.ps1', (Join-Path (Split-Path -Parent $PSScriptRoot) 'dashboard\PSWLang.ps1'))) {
  if ($lp -and (Test-Path -LiteralPath $lp)) { try { . $lp; Initialize-PswLang $Lang; break } catch { } }
}
if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L([string]$s) { $s } }
if (-not (Get-Command Translate-PswTree -ErrorAction SilentlyContinue)) { function Translate-PswTree($e) { } }

# input block: WH_KEYBOARD_LL / WH_MOUSE_LL on this (UI) thread swallow everything while Block is set;
# KbHook counts 3x VK_ESCAPE (0x1B) directly inside the global hook (independent of WPF focus) without leaking Esc to background apps
if (-not $Preview -and -not ('PswUpdBlock.Hooks' -as [type])) {
  Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Threading;
namespace PswUpdBlock {
  public static class Hooks {
    delegate IntPtr Proc(int code, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, Proc fn, IntPtr mod, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int code, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    [DllImport("kernel32.dll")] static extern ulong GetTickCount64();
    static Proc kp = KbHook, mp = MsHook; static IntPtr kh = IntPtr.Zero, mh = IntPtr.Zero;
    public static volatile bool Block;
    static volatile int escCount = 0;
    static long lastEscTick = 0;
    static volatile bool escHeld = false;
    public static void ResetEsc() {
      escCount = 0; escHeld = false;
      Interlocked.Exchange(ref lastEscTick, 0);
    }
    public static int GetEscCount() {
      int c = escCount;
      if (c > 0 && GetTickCount64() - (ulong)Interlocked.Read(ref lastEscTick) > 5000UL) {
        escCount = 0;
        return 0;
      }
      return c;
    }
    static IntPtr KbHook(int code, IntPtr w, IntPtr l) {
      if (code >= 0 && Block) {
        int vk = Marshal.ReadInt32(l);
        if (vk == 0x1B) {
          int msg = w.ToInt32();
          if (msg == 0x0100 || msg == 0x0104) {
            if (!escHeld) {
              escHeld = true;
              ulong now = GetTickCount64();
              ulong prev = (ulong)Interlocked.Read(ref lastEscTick);
              if (escCount > 0 && now - prev > 5000UL) escCount = 0;
              escCount++;
              Interlocked.Exchange(ref lastEscTick, (long)now);
            }
          } else if (msg == 0x0101 || msg == 0x0105) {
            escHeld = false;
          }
        }
        return (IntPtr)1;
      }
      return CallNextHookEx(IntPtr.Zero, code, w, l);
    }
    static IntPtr MsHook(int code, IntPtr w, IntPtr l) {
      if (code >= 0 && Block) return (IntPtr)1;
      return CallNextHookEx(IntPtr.Zero, code, w, l);
    }
    public static void On() { ResetEsc(); Block = true; IntPtr m = GetModuleHandle(null);
      if (kh == IntPtr.Zero) kh = SetWindowsHookEx(13, kp, m, 0); if (mh == IntPtr.Zero) mh = SetWindowsHookEx(14, mp, m, 0); }
    public static void Off() { Block = false; ResetEsc();
      if (kh != IntPtr.Zero) { UnhookWindowsHookEx(kh); kh = IntPtr.Zero; } if (mh != IntPtr.Zero) { UnhookWindowsHookEx(mh); mh = IntPtr.Zero; } }
  }
}
'@
}

$xaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
      Background="#141518" TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="Grayscale" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="PrimBtn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Height" Value="34"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="20,0"/>
      <Setter Property="Background" Value="#3478D6"/><Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="BorderBrush" Value="#3C82E2"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="6" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#4286E4"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="#2A66BA"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SecBtn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Height" Value="34"/><Setter Property="MinWidth" Value="156"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="20,0"/>
      <Setter Property="Background" Value="#272A31"/><Setter Property="Foreground" Value="#E8ECF2"/>
      <Setter Property="BorderBrush" Value="#343842"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="6" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#30343D"/><Setter TargetName="B" Property="BorderBrush" Value="#424754"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="#22252B"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Grid.Resources>
  <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center" Width="640">
    <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,0,28">
      <Grid Width="34" Height="34">
        <Border CornerRadius="17" Background="#3478D6"/>
        <Path Data="M11.2,10.2 L17.6,17 L11.2,23.8 M18.2,10.2 L24.6,17 L18.2,23.8" Stroke="#141518" StrokeThickness="2.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
      </Grid>
      <TextBlock VerticalAlignment="Center" Margin="12,0,0,0" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="22" FontWeight="SemiBold"><Run Text="PSW" Foreground="#F2F4F7"/><Run Text="loader" Foreground="#3478D6"/></TextBlock>
    </StackPanel>
    <TextBlock x:Name="Head" Text="Updating PSWloader ..." Foreground="#F2F4F7" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="26" Margin="0,0,0,8"/>
    <TextBlock x:Name="Sub" Text="Please do not switch off the console. It restarts by itself when the update is installed." Foreground="#868D9A" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14.5" LineHeight="21" TextWrapping="Wrap" Margin="0,0,0,26"/>
    <Grid Margin="0,0,0,10">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="64"/></Grid.ColumnDefinitions>
      <Border Height="5" CornerRadius="2.5" Background="#252830" VerticalAlignment="Center">
        <Grid x:Name="Track" ClipToBounds="True"><Border x:Name="Bar" HorizontalAlignment="Left" Width="0" CornerRadius="2.5" Background="#3478D6"/></Grid>
      </Border>
      <TextBlock x:Name="Pct" Grid.Column="1" Text="0 %" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#E8ECF2" HorizontalAlignment="Right" VerticalAlignment="Center"/>
    </Grid>
    <Grid Margin="0,0,0,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock x:Name="DetailLine" Text="" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12.5" Foreground="#7E8591" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
      <TextBlock x:Name="TimerText" Grid.Column="1" Text="00:00" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12.5" Foreground="#868D9A" Margin="14,0,0,0" VerticalAlignment="Center"/>
    </Grid>
    <Border Height="1" Background="#262930" Margin="0,0,0,16"/>
    <ScrollViewer x:Name="Scroll" Height="240" VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="Steps"/></ScrollViewer>
    <Border Height="1" Background="#262930" Margin="0,16,0,18"/>
    <Grid MinHeight="56" HorizontalAlignment="Stretch">
      <Button x:Name="CloseBtn" Style="{StaticResource PrimBtn}" Content="Close" Visibility="Collapsed" MinWidth="136" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      <StackPanel x:Name="CancelBox" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">
        <Button x:Name="CancelBtn" Style="{StaticResource SecBtn}" Content="Cancel update" HorizontalAlignment="Center"/>
        <TextBlock x:Name="CancelHint" Text="Restores your previous version" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="11.5" Foreground="#7E8591" HorizontalAlignment="Center" Margin="0,7,0,0"/>
      </StackPanel>
      <TextBlock x:Name="EscHint" Text="Press Esc 3 times to cancel and roll back" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12" Foreground="#6E7684" HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
        <TextBlock.RenderTransform><ScaleTransform x:Name="EscScale" ScaleX="1" ScaleY="1"/></TextBlock.RenderTransform>
      </TextBlock>
    </Grid>
  </StackPanel>
</Grid>
'@
$win = New-Object System.Windows.Window
$win.WindowStyle = 'None'; $win.ResizeMode = 'NoResize'; $win.WindowState = 'Maximized'; $win.Topmost = $true; $win.ShowInTaskbar = $false
$win.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#141518')
$win.Content = [Windows.Markup.XamlReader]::Parse($xaml)
$c = $win.Content
$steps = $c.FindName('Steps'); $bar = $c.FindName('Bar'); $track = $c.FindName('Track'); $pctText = $c.FindName('Pct')
$scroll = $c.FindName('Scroll'); $head = $c.FindName('Head'); $sub = $c.FindName('Sub'); $closeBtn = $c.FindName('CloseBtn')
$detailLine = $c.FindName('DetailLine'); $timerText = $c.FindName('TimerText')
$cancelBox = $c.FindName('CancelBox'); $cancelBtn = $c.FindName('CancelBtn'); $cancelHint = $c.FindName('CancelHint'); $escHint = $c.FindName('EscHint'); $escScale = $c.FindName('EscScale')
$DetailPath = Join-Path (Split-Path -Parent $Progress) 'progress-detail.json'
$script:controlsUnlocked = $false; $script:cancelSent = $false; $script:curPct = 0
$script:escCount = 0; $script:escLastAt = [datetime]::MinValue; $script:lastEscShown = -1
function Set-EscStep([int]$Step, [bool]$Animate = $true) {
  if ($Step -eq $script:lastEscShown) { return }
  $script:lastEscShown = $Step
  if ($Step -le 0) {
    $escHint.Text = L 'Press Esc 3 times to cancel and roll back'
    $escHint.Foreground = '#6E7684'
    $escHint.FontFamily = 'Segoe UI, Microsoft YaHei UI'
    $escHint.FontSize = 12
    return
  }
  if ($Step -eq 1) {
    $escHint.Text = L 'Press Esc 2 more times to cancel and roll back'
    $escHint.Foreground = '#B4BAC5'
    $escHint.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'
    $escHint.FontSize = 12.5
    $from = 1.045; $ms = 140
  } else {
    $escHint.Text = L 'Press Esc 1 more time to cancel and roll back now'
    $escHint.Foreground = '#F2F4F7'
    $escHint.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'
    $escHint.FontSize = 13
    $from = 1.06; $ms = 150
  }
  if ($Animate -and $escScale) {
    try {
      $ease = New-Object System.Windows.Media.Animation.CubicEase
      $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
      $anim = New-Object System.Windows.Media.Animation.DoubleAnimation($from, 1.0, [TimeSpan]::FromMilliseconds($ms))
      $anim.EasingFunction = $ease
      $escScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $anim)
      $escScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $anim)
    } catch { }
  }
}
function Invoke-CancelUpdate {
  if ($script:cancelSent -or $script:released -or $script:restartAt) { return }
  $script:cancelSent = $true
  $script:controlsUnlocked = $true
  try { [PswUpdBlock.Hooks]::Off() } catch { }
  $win.Cursor = $null
  $escHint.Visibility = 'Collapsed'
  $cancelBox.Visibility = 'Visible'
  $cancelBtn.IsEnabled = $false
  $cancelBtn.Content = L 'Cancelling ...'
  $cancelHint.Visibility = 'Collapsed'
  $sub.Text = L 'Cancelling update and restoring your previous version...'
  if (-not $Preview) {
    try {
      $reqDir = "$env:ProgramData\PSWloader\update-req"
      New-Item -ItemType Directory -Force -Path $reqDir -ErrorAction SilentlyContinue | Out-Null
      '{"action":"cancel-running"}' | Set-Content -LiteralPath (Join-Path $reqDir 'request.json') -Encoding UTF8 -Force
      Start-ScheduledTask -TaskName 'PSWloader Update' -ErrorAction SilentlyContinue
    } catch { }
    try { Set-Content -LiteralPath (Join-Path (Split-Path -Parent $Progress) 'cancel.flag') -Value (Get-Date -Format 'o') -Encoding ASCII -Force -ErrorAction SilentlyContinue } catch { }
  }
}
$cancelBtn.Add_Click({ Invoke-CancelUpdate })
Translate-PswTree $c

function Set-Line($g, [bool]$Current, [string]$Text) {
  $icon = $g.Children[0]; $t = $g.Children[1]
  $bad = $Text -match 'failed|warning|could not'
  if ($Current) { $icon.Text = [char]0xE91F; $icon.Foreground = '#3478D6'; $t.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $t.Foreground = '#F2F4F7' }
  elseif ($bad) { $icon.Text = [char]0xE7BA; $icon.Foreground = '#DFA34A'; $t.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $t.Foreground = '#F2F4F7' }
  else { $icon.Text = [char]0xE73E; $icon.Foreground = '#4CC37A'; $t.FontFamily = 'Segoe UI, Microsoft YaHei UI'; $t.Foreground = '#868D9A' }
}
function New-Line([string]$Text, [bool]$Current) {
  $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,4,0,4'
  $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = '28'; $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
  $icon = New-Object System.Windows.Controls.TextBlock; $icon.FontFamily = 'Segoe MDL2 Assets'; $icon.FontSize = 13.5; $icon.VerticalAlignment = 'Center'
  $t = New-Object System.Windows.Controls.TextBlock; $t.Text = (L $Text); $t.FontSize = 14.5; $t.VerticalAlignment = 'Center'; $t.TextTrimming = 'CharacterEllipsis'
  [System.Windows.Controls.Grid]::SetColumn($t, 1); [void]$g.Children.Add($icon); [void]$g.Children.Add($t)
  Set-Line $g $Current $Text; $g
}
function Set-Pct([int]$p) {
  $p = [Math]::Max(0, [Math]::Min(100, $p)); $script:curPct = $p; $pctText.Text = "$p %"
  $w = $track.ActualWidth; if ($w -le 0) { $w = 616 }; $bar.Width = [Math]::Max(0, $w * $p / 100)
}
$script:shown = 0
# a progress.txt of an earlier run is not shown: only after the worker wrote it anew (it starts it over at the install)
$script:progOld = try { (Get-Item -LiteralPath $Progress -ErrorAction Stop).LastWriteTimeUtc } catch { [datetime]::MinValue }
function Update-Steps {
  $t = try { (Get-Item -LiteralPath $Progress -ErrorAction Stop).LastWriteTimeUtc } catch { [datetime]::MinValue }
  if ($t -le $script:progOld) { return }
  $lines = @(try { Get-Content -LiteralPath $Progress -Encoding UTF8 -ErrorAction Stop } catch { })
  if ($lines.Count -lt $script:shown) { $steps.Children.Clear(); $script:shown = 0 }   # a new run started over
  for ($i = $script:shown; $i -lt $lines.Count; $i++) {
    $parts = ([string]$lines[$i]) -split "`t", 2; if ($parts.Count -lt 2) { continue }
    if ($steps.Children.Count) { $prev = $steps.Children[$steps.Children.Count - 1]; Set-Line $prev $false $prev.Children[1].Text }
    [void]$steps.Children.Add((New-Line $parts[1] ([int]$parts[0] -lt 100))); Set-Pct ([int]$parts[0])
  }
  $script:shown = $lines.Count; $script:lastProgAt = Get-Date; $scroll.ScrollToEnd()
}
function Release-Input([string]$Head, [string]$Text) {
  try { [PswUpdBlock.Hooks]::Off() } catch { }
  $cancelBox.Visibility = 'Collapsed'; $escHint.Visibility = 'Collapsed'
  $win.Cursor = $null; $head.Text = (L $Head); $sub.Text = (L $Text); $closeBtn.Visibility = 'Visible'; $script:released = $true
}

if ($Preview) {
  foreach ($s in 'Checking the installation', 'Installing the drivers', 'Updating the tools') { [void]$steps.Children.Add((New-Line $s $false)) }
  [void]$steps.Children.Add((New-Line 'Placing the firmware for the next start' $true))
  $detailLine.Text = 'bc250kmd.inf'; $timerText.Text = '00:42'
  if ($PreviewCancelling) {
    $cancelBox.Visibility = 'Visible'
    $cancelBtn.IsEnabled = $false
    $cancelBtn.Content = L 'Cancelling ...'
    $cancelHint.Visibility = 'Collapsed'
    $escHint.Visibility = 'Collapsed'
    $sub.Text = L 'Cancelling update and restoring your previous version...'
  }
  elseif ($PreviewCancel) { $cancelBox.Visibility = 'Visible'; $escHint.Visibility = 'Collapsed' }
  elseif ($PreviewEsc -in 1, 2) { Set-EscStep $PreviewEsc $false }
  else { Set-EscStep 0 $false }
  $c.Width = 1280; $c.Height = 720
  $c.Measure([System.Windows.Size]::new(1280, 720)); $c.Arrange([System.Windows.Rect]::new(0, 0, 1280, 720)); $c.UpdateLayout()
  Set-Pct 72; $c.UpdateLayout()
  $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap 1280, 720, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32); $rtb.Render($c)
  $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  $fs = [IO.File]::Open($Preview, 'Create'); $enc.Save($fs); $fs.Close(); return
}

$script:released = $false; $script:start = Get-Date; $script:lastProgAt = Get-Date; $script:begun = $false; $script:restartAt = $null
function Unlock-Controls {
  if ($script:controlsUnlocked) { return }
  $script:controlsUnlocked = $true
  try { [PswUpdBlock.Hooks]::Off() } catch { }
  $win.Cursor = $null
  if (-not $script:released -and -not $script:restartAt) {
    $cancelBox.Visibility = 'Visible'
    $escHint.Visibility = 'Collapsed'
    if (-not $Preview) {
      try {
        $ease = New-Object System.Windows.Media.Animation.CubicEase
        $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $fade = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, 1.0, [TimeSpan]::FromMilliseconds(160))
        $fade.EasingFunction = $ease
        $cancelBox.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
      } catch { }
    }
  }
}
$win.Cursor = [System.Windows.Input.Cursors]::None
$win.Add_PreviewKeyDown({
  if ($_.Key -eq 'Escape' -and -not $script:released -and -not $script:controlsUnlocked) {
    $_.Handled = $true
    if ($_.IsRepeat) { return }
    $now = Get-Date
    if (($now - $script:escLastAt).TotalSeconds -gt 5) { $script:escCount = 0 }
    $script:escCount++
    $script:escLastAt = $now
    if ($script:escCount -ge 3) {
      Invoke-CancelUpdate
    } else {
      Set-EscStep $script:escCount $true
    }
    return
  }
  if (-not $script:released -and -not $script:controlsUnlocked) { $_.Handled = $true }
})
$win.Add_Closing({ param($s, $e) if (-not $script:released) { $e.Cancel = $true } })
$win.Add_Deactivated({ if (-not $script:released -and -not $script:controlsUnlocked) { try { $this.Topmost = $true; $this.Activate() | Out-Null } catch { } } })
$closeBtn.Add_Click({ $win.Close() })
$timer = New-Object System.Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(150)
$timer.Add_Tick({
  try {
    if (-not $script:released -and -not $script:controlsUnlocked) {
      if ($script:escCount -gt 0 -and ((Get-Date) - $script:escLastAt).TotalSeconds -gt 5) {
        $script:escCount = 0
      }
      $hc = try { [PswUpdBlock.Hooks]::GetEscCount() } catch { 0 }
      $ec = [Math]::Max($hc, $script:escCount)
      if ($ec -ge 3) {
        Invoke-CancelUpdate
      } else {
        Set-EscStep $ec $true
      }
    }
    Update-Steps
    $el = (Get-Date) - $script:start
    $timerText.Text = ('{0:00}:{1:00}' -f [int][Math]::Floor($el.TotalMinutes), $el.Seconds)
    if ($script:released) { return }
    # Read live detail/timer/slow-disk telemetry directly when available
    if (Test-Path -LiteralPath $DetailPath) {
      try {
        $pd = Get-Content -LiteralPath $DetailPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($pd) {
          if ($null -ne $pd.percent -and ([int]$pd.percent -gt $script:curPct -or $pd.phase -in 'rolling_back','cancelled')) {
            Set-Pct ([int]$pd.percent)
          }
          $parts = @()
          if ($pd.step) { $parts += (L ([string]$pd.step)) }
          if ($pd.detail -and ([string]$pd.detail -ne [string]$pd.step)) { $parts += [string]$pd.detail }
          $detailLine.Text = ($parts -join ' · ')
          $script:lastProgAt = Get-Date
        }
      } catch { }
    }
    $st = try { Get-Content -LiteralPath $Status -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
    if ($st -and $st.version -and $head.Text -eq (L 'Updating PSWloader ...')) { $head.Text = (L "Updating PSWloader $($st.version) ...") }
    $fresh = $st -and ([datetime]$st.at) -ge $script:start.AddSeconds(-60)   # wide window so fast failures while WPF starts still release input immediately
    if ($fresh -and @('installing', 'rolling_back', 'cancelled', 'restarting', 'failed') -contains [string]$st.phase) { $script:begun = $true }
    if ($fresh -and $st.phase -eq 'installing') {
      if ($null -ne $st.percent -and [int]$st.percent -gt $script:curPct) { Set-Pct ([int]$st.percent) }
      if ($st.detail -and -not $detailLine.Text) { $detailLine.Text = [string]$st.detail }
    }
    if ($fresh -and $st.phase -eq 'rolling_back') {
      Unlock-Controls
      $cancelBtn.IsEnabled = $false; $cancelBtn.Content = L 'Cancelling ...'; $cancelHint.Visibility = 'Collapsed'
      $sub.Text = L 'Cancelling update and restoring your previous version...'
    }
    elseif ($fresh -and $st.phase -eq 'cancelled') {
      $cancelBox.Visibility = 'Collapsed'; $escHint.Visibility = 'Collapsed'
      Release-Input 'Update cancelled' 'The update was cancelled and rolled back. Your previous version is still installed.'
    }
    elseif ($fresh -and $st.phase -eq 'restarting') {
      $cancelBox.Visibility = 'Collapsed'; $escHint.Visibility = 'Collapsed'
      $head.Text = L 'Restarting ...'; $sub.Text = L 'The update is installed. The console restarts now and finishes the update.'
      if (-not $script:restartAt) { $script:restartAt = Get-Date }
      elseif (((Get-Date) - $script:restartAt).TotalSeconds -ge 150) { Release-Input 'Windows did not restart' 'The update is installed. Keyboard and mouse work again - restart the console from the Start menu.' }
    }
    elseif ($fresh -and $st.phase -eq 'failed') { $cancelBox.Visibility = 'Collapsed'; $escHint.Visibility = 'Collapsed'; Release-Input 'The update could not be installed' ((L ([string]$st.text)) + ' ' + (L 'The log is in C:\PSWSetup\Update.')) }
    elseif (-not $script:begun -and ((Get-Date) - $script:start).TotalSeconds -ge 75) { Release-Input 'The update did not start' 'Keyboard and mouse work again. Open the Updates page of the PSWloader Dashboard and try again.' }
    elseif ($script:begun -and -not $script:restartAt -and ((Get-Date) - $script:lastProgAt).TotalSeconds -ge 45 -and -not $script:controlsUnlocked) {
      Unlock-Controls
    }
    elseif ($script:begun -and -not $script:restartAt -and ((Get-Date) - $script:lastProgAt).TotalSeconds -ge 360) { Release-Input 'The update stopped responding' 'Keyboard and mouse work again. Check C:\PSWSetup\Update for the log or restart the console.' }
    elseif (((Get-Date) - $script:start).TotalMinutes -ge $MaxMinutes) { Release-Input 'The update takes unusually long' 'Keyboard and mouse work again. Check the Updates page of the PSWloader Dashboard.' }
  } catch { }
})
$win.Add_ContentRendered({ try { [PswUpdBlock.Hooks]::On() } catch { }; Update-Steps; $timer.Start(); [void]$win.Activate() })
try { [void]$win.ShowDialog() } finally { try { [PswUpdBlock.Hooks]::Off() } catch { } }
