# PSWUpdateScreen.ps1 v1.0 (PSWloader v1.3.2) - full-screen update screen, started by the PSWloader Dashboard when "Start
# update now" is clicked: the PSWloader logo, a progress bar with the percentage and every step of the install live (the lines
# PSWUpdate.ps1 writes to C:\PSWSetup\Update\progress.txt, done with a check mark, the running one bold). Keyboard and mouse are
# blocked while it runs (low-level hooks of this window's thread - no administrator rights needed; Ctrl+Alt+Del stays with
# Windows), the cursor is hidden. The update worker (PSWUpdateRun.ps1, task "PSWloader Update") restarts Windows by itself when
# the install is done. If the install fails, the screen shows why, gives keyboard and mouse back and offers "Close".
# It never stays blocked: input comes back when the install has not begun after 75 s, when Windows has not restarted 150 s after
# "restarting", and after -MaxMinutes (45) in any case. -Preview <png> renders a sample.
param([string]$Progress = 'C:\PSWSetup\Update\progress.txt', [string]$Status = "$env:ProgramData\PSWloader\update\status.json",
      [int]$MaxMinutes = 45, [string]$Preview = '', [string]$Lang = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
try { [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly } catch { }   # independent of the GPU driver
foreach ($lp in @((Join-Path $PSScriptRoot 'PSWLang.ps1'), "$env:ProgramFiles\PSWloader\PSWLang.ps1", 'C:\PSWSetup\Update\PSWLang.ps1', (Join-Path (Split-Path -Parent $PSScriptRoot) 'dashboard\PSWLang.ps1'))) {
  if ($lp -and (Test-Path -LiteralPath $lp)) { try { . $lp; Initialize-PswLang $Lang; break } catch { } }
}
if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L([string]$s) { $s } }
if (-not (Get-Command Translate-PswTree -ErrorAction SilentlyContinue)) { function Translate-PswTree($e) { } }
$LOGO = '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'

# input block: WH_KEYBOARD_LL / WH_MOUSE_LL on this (UI) thread swallow everything while Block is set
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

$xaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
      Background="#1B1B1B" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center" Width="720">
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" Margin="0,0,0,26">
      <Image x:Name="Logo" Width="52" Height="52" VerticalAlignment="Center"/>
      <TextBlock VerticalAlignment="Center" Margin="16,0,0,0" FontFamily="Tahoma" FontSize="34" FontWeight="Bold"><Run Text="PSW" Foreground="#F2F2F0"/><Run Text="loader" Foreground="#3A86E0"/></TextBlock>
    </StackPanel>
    <TextBlock x:Name="Head" Text="Updating PSWloader ..." Foreground="#F2F2F0" FontFamily="Segoe UI Semibold" FontSize="30" Margin="0,0,0,10"/>
    <TextBlock x:Name="Sub" Text="Please do not switch off the console. It restarts by itself when the update is installed." Foreground="#B4B4AE" FontFamily="Segoe UI" FontSize="17" TextWrapping="Wrap" Margin="0,0,0,26"/>
    <Grid Margin="0,0,0,20">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="72"/></Grid.ColumnDefinitions>
      <Border Height="12" CornerRadius="6" Background="#2E2E2E" VerticalAlignment="Center">
        <Grid x:Name="Track" ClipToBounds="True"><Border x:Name="Bar" HorizontalAlignment="Left" Width="0" CornerRadius="6" Background="#3A86E0"/></Grid>
      </Border>
      <TextBlock x:Name="Pct" Grid.Column="1" Text="0 %" FontFamily="Segoe UI Semibold" FontSize="18" Foreground="#F2F2F0" HorizontalAlignment="Right" VerticalAlignment="Center"/>
    </Grid>
    <Border Background="#242424" BorderBrush="#333333" BorderThickness="1" CornerRadius="10" Padding="18,14" Height="300">
      <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="Steps"/></ScrollViewer>
    </Border>
    <Button x:Name="CloseBtn" Content="Close" Visibility="Collapsed" HorizontalAlignment="Left" Margin="0,22,0,0" Padding="26,8" FontFamily="Segoe UI Semibold" FontSize="14" Foreground="#FFFFFF" Background="#3A86E0" BorderThickness="0"/>
  </StackPanel>
</Grid>
'@
$win = New-Object System.Windows.Window
$win.WindowStyle = 'None'; $win.ResizeMode = 'NoResize'; $win.WindowState = 'Maximized'; $win.Topmost = $true; $win.ShowInTaskbar = $false
$win.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#1B1B1B')
$win.Content = [Windows.Markup.XamlReader]::Parse($xaml)
$c = $win.Content
try { $c.FindName('Logo').Source = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream(, [Convert]::FromBase64String($LOGO))), [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad) } catch { }
$steps = $c.FindName('Steps'); $bar = $c.FindName('Bar'); $track = $c.FindName('Track'); $pctText = $c.FindName('Pct')
$scroll = $c.FindName('Scroll'); $head = $c.FindName('Head'); $sub = $c.FindName('Sub'); $closeBtn = $c.FindName('CloseBtn')
Translate-PswTree $c

function Set-Line($g, [bool]$Current, [string]$Text) {
  $icon = $g.Children[0]; $t = $g.Children[1]
  $bad = $Text -match 'failed|warning|could not'
  if ($Current) { $icon.Text = [char]0xE91F; $icon.Foreground = '#3A86E0'; $t.FontFamily = 'Segoe UI Semibold'; $t.Foreground = '#F2F2F0' }
  elseif ($bad) { $icon.Text = [char]0xE7BA; $icon.Foreground = '#E8A33D'; $t.FontFamily = 'Segoe UI Semibold'; $t.Foreground = '#F2F2F0' }
  else { $icon.Text = [char]0xE73E; $icon.Foreground = '#7BC67E'; $t.FontFamily = 'Segoe UI'; $t.Foreground = '#B4B4AE' }
}
function New-Line([string]$Text, [bool]$Current) {
  $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,4,0,4'
  $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = '30'; $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
  $icon = New-Object System.Windows.Controls.TextBlock; $icon.FontFamily = 'Segoe MDL2 Assets'; $icon.FontSize = 14; $icon.VerticalAlignment = 'Center'
  $t = New-Object System.Windows.Controls.TextBlock; $t.Text = (L $Text); $t.FontSize = 15; $t.VerticalAlignment = 'Center'; $t.TextTrimming = 'CharacterEllipsis'
  [System.Windows.Controls.Grid]::SetColumn($t, 1); [void]$g.Children.Add($icon); [void]$g.Children.Add($t)
  Set-Line $g $Current $Text; $g
}
function Set-Pct([int]$p) {
  $p = [Math]::Max(0, [Math]::Min(100, $p)); $pctText.Text = "$p %"
  $w = $track.ActualWidth; if ($w -le 0) { $w = 648 }; $bar.Width = [Math]::Max(0, $w * $p / 100)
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
  $win.Cursor = $null; $head.Text = (L $Head); $sub.Text = (L $Text); $closeBtn.Visibility = 'Visible'; $script:released = $true
}

if ($Preview) {
  foreach ($s in 'Checking the installation', 'Installing the drivers', 'Updating the tools') { [void]$steps.Children.Add((New-Line $s $false)) }
  [void]$steps.Children.Add((New-Line 'Placing the firmware for the next start' $true))
  $win.Width = 1280; $win.Height = 720; $win.WindowState = 'Normal'; $win.Show(); $win.Dispatcher.Invoke([action] {}, 'Background'); Set-Pct 72
  $win.Dispatcher.Invoke([action] {}, 'Background'); Start-Sleep -Milliseconds 400
  $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap 1280, 720, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32); $rtb.Render($win)
  $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  $fs = [IO.File]::Open($Preview, 'Create'); $enc.Save($fs); $fs.Close(); $win.Close(); return
}

$script:released = $false; $script:start = Get-Date; $script:lastProgAt = Get-Date; $script:begun = $false; $script:restartAt = $null
$win.Cursor = [System.Windows.Input.Cursors]::None
$win.Add_PreviewKeyDown({ if (-not $script:released) { $_.Handled = $true } })
$win.Add_Closing({ param($s, $e) if (-not $script:released) { $e.Cancel = $true } })
$win.Add_Deactivated({ if (-not $script:released) { try { $this.Topmost = $true; $this.Activate() | Out-Null } catch { } } })
$closeBtn.Add_Click({ $win.Close() })
$timer = New-Object System.Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(400)
$timer.Add_Tick({
  try {
    Update-Steps
    if ($script:released) { return }
    $st = try { Get-Content -LiteralPath $Status -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
    if ($st -and $st.version -and $head.Text -eq (L 'Updating PSWloader ...')) { $head.Text = (L "Updating PSWloader $($st.version) ...") }
    $fresh = $st -and ([datetime]$st.at) -ge $script:start.AddSeconds(-60)   # wide window so fast failures while WPF starts still release input immediately
    if ($fresh -and @('installing', 'restarting', 'failed') -contains [string]$st.phase) { $script:begun = $true }
    if ($fresh -and $st.phase -eq 'restarting') {
      $head.Text = L 'Restarting ...'; $sub.Text = L 'The update is installed. The console restarts now and finishes the update.'
      if (-not $script:restartAt) { $script:restartAt = Get-Date }
      elseif (((Get-Date) - $script:restartAt).TotalSeconds -ge 150) { Release-Input 'Windows did not restart' 'The update is installed. Keyboard and mouse work again - restart the console from the Start menu.' }
    }
    elseif ($fresh -and $st.phase -eq 'failed') { Release-Input 'The update could not be installed' ((L ([string]$st.text)) + ' ' + (L 'The log is in C:\PSWSetup\Update.')) }
    elseif (-not $script:begun -and ((Get-Date) - $script:start).TotalSeconds -ge 75) { Release-Input 'The update did not start' 'Keyboard and mouse work again. Open the Updates page of the PSWloader Dashboard and try again.' }
    elseif ($script:begun -and -not $script:restartAt -and ((Get-Date) - $script:lastProgAt).TotalSeconds -ge 240) { Release-Input 'The update stopped responding' 'Keyboard and mouse work again. Check C:\PSWSetup\Update for the log or restart the console.' }
    elseif (((Get-Date) - $script:start).TotalMinutes -ge $MaxMinutes) { Release-Input 'The update takes unusually long' 'Keyboard and mouse work again. Check the Updates page of the PSWloader Dashboard.' }
  } catch { }
})
$win.Add_ContentRendered({ try { [PswUpdBlock.Hooks]::On() } catch { }; Update-Steps; $timer.Start(); [void]$win.Activate() })
try { [void]$win.ShowDialog() } finally { try { [PswUpdBlock.Hooks]::Off() } catch { } }
