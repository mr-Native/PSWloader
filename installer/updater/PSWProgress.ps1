# PSWProgress.ps1 v1.4 (PSWloader v1.4) - standalone progress window of the updater in the modern PSWloader window look:
# rounded-square brand mark, heading, progress bar with percentage, and every step on its own line (done with a check mark,
# the running one highlighted). PSWUpdate.ps1 appends "<percent><TAB><text>" lines to the progress file; PSWUpdater.exe
# appends "END" when the update process has ended, the window then closes by itself.
# -Preview <png> renders a sample state into a picture.
param([string]$Path = 'C:\PSWSetup\Update\progress.txt', [string]$Version = '', [string]$Preview = '', [string]$Lang = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
try { [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly } catch { }   # software rendering, independent of the GPU driver
foreach ($lp in @((Join-Path $PSScriptRoot 'PSWLang.ps1'), "$env:ProgramFiles\PSWloader\PSWLang.ps1", 'C:\PSWSetup\Update\PSWLang.ps1', (Join-Path (Split-Path -Parent $PSScriptRoot) 'dashboard\PSWLang.ps1'))) {
  if ($lp -and (Test-Path -LiteralPath $lp)) { try { . $lp; Initialize-PswLang $Lang; break } catch { } }
}
if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L([string]$s) { $s } }
if (-not (Get-Command Translate-PswTree -ErrorAction SilentlyContinue)) { function Translate-PswTree($e) { } }
function Set-PswDarkTitle($Window) {
  try { $pre = "$env:ProgramFiles\PSWloader\PswDwm.dll"
        if (-not ('PswDwm.Native' -as [type]) -and (Test-Path -LiteralPath $pre)) { try { Add-Type -Path $pre } catch { } }
        if (-not ('PswDwm.Native' -as [type])) { Add-Type -Namespace PswDwm -Name Native -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[DllImport("user32.dll")] public static extern bool BringWindowToTop(System.IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h, int c);
[DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, System.UIntPtr e);
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
'@ } } catch { }
  try { [void][PswDwm.Native]::SetCurrentProcessExplicitAppUserModelID('PSWloader.Windows')
        if ($null -eq $Window.Icon) {
          $png = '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'
          $Window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream(, [Convert]::FromBase64String($png))), [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad) } } catch { }
  try {
    $min = ($Window.ResizeMode -ne 'NoResize')
    $Window.WindowStyle = 'None'; $Window.ResizeMode = $(if ($min) { 'CanMinimize' } else { 'NoResize' })
    $inner = $Window.Content; $Window.Content = $null
    $g = New-Object System.Windows.Controls.Grid; [void]$g.Children.Add($inner)
    $bar = New-Object System.Windows.Controls.StackPanel; $bar.Orientation = 'Horizontal'; $bar.HorizontalAlignment = 'Right'; $bar.VerticalAlignment = 'Top'
    foreach ($d in @(@('min', 0xE921), @('close', 0xE8BB))) {
      if ($d[0] -eq 'min' -and -not $min) { continue }
      $b = New-Object System.Windows.Controls.Border; $b.Width = 44; $b.Height = 30; $b.Background = [System.Windows.Media.Brushes]::Transparent; $b.Tag = $d[0]
      $t = New-Object System.Windows.Controls.TextBlock; $t.Text = [string][char]$d[1]; $t.FontFamily = 'Segoe MDL2 Assets'; $t.FontSize = 10
      $t.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#C8CFD9'); $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $b.Child = $t
      $b.Add_MouseEnter({ $this.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($(if ($this.Tag -eq 'close') { '#C42B1C' } else { '#2E2E2E' })) })
      $b.Add_MouseLeave({ $this.Background = [System.Windows.Media.Brushes]::Transparent })
      $b.Add_MouseLeftButtonDown({ $_.Handled = $true })
      $b.Add_MouseLeftButtonUp({ $pw = [System.Windows.Window]::GetWindow($this); if ($this.Tag -eq 'min') { $pw.WindowState = 'Minimized' } else { $pw.Close() } })
      [void]$bar.Children.Add($b) }
    [void]$g.Children.Add($bar); $Window.Content = $g
    $Window.Add_MouseLeftButtonDown({ try { $this.DragMove() } catch { } })
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
    $v = 1; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)
    $v = 2; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)
    $v = 0x002C2C2C; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 34, [ref]$v, 4)
  } catch { }
  $Window.Add_ContentRendered({
    try { $h = (New-Object System.Windows.Interop.WindowInteropHelper $this).Handle
          [PswDwm.Native]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [PswDwm.Native]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
          [void][PswDwm.Native]::ShowWindow($h, 9); [void][PswDwm.Native]::SetForegroundWindow($h); [void][PswDwm.Native]::BringWindowToTop($h) } catch { }
    $this.Activate() | Out-Null })
}
$head = if ($Version) { L "Updating PSWloader to $Version" } else { L 'Updating PSWloader' }
$root = [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#1E1E1E" Width="740" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Grid.Row="0" Margin="34,28,34,24">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,16"><Grid Width="28" Height="28"><Border CornerRadius="14" Background="#3B86E0"/><Path Data="M9.2,8.4 L14.5,14 L9.2,19.6 M15.0,8.4 L20.3,14 L15.0,19.6" Stroke="#1E1E1E" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid><TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" FontSize="18"><Run Text="PSW" Foreground="#F3F3F3"/><Run Text="loader" Foreground="#3B86E0"/></TextBlock></StackPanel>
    <TextBlock Text="$([Security.SecurityElement]::Escape($head))" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="22" Foreground="#F3F3F3" Margin="0,0,0,6"/>
    <TextBlock x:Name="Sub" Text="Please wait, this takes a few minutes. Do not switch off the console." FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" Foreground="#9A9A9A" Margin="0,0,0,20"/>
    <Grid Margin="0,0,0,10">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="64"/></Grid.ColumnDefinitions>
      <Border Height="5" CornerRadius="2.5" Background="#2C2C2C" VerticalAlignment="Center">
        <Grid x:Name="Track" ClipToBounds="True">
          <Border x:Name="Bar" HorizontalAlignment="Left" Width="0" CornerRadius="2.5" Background="#3B86E0"/>
        </Grid>
      </Border>
      <TextBlock x:Name="Pct" Grid.Column="1" Text="0 %" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14.5" Foreground="#E5E5E5" HorizontalAlignment="Right" VerticalAlignment="Center"/>
    </Grid>
    <Grid Margin="0,0,0,10">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock x:Name="DetailLine" Text="" FontFamily="Consolas, Segoe UI, Microsoft YaHei UI" FontSize="11.5" Foreground="#8E96A4" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
      <TextBlock x:Name="TimerText" Grid.Column="1" Text="00:00" FontFamily="Consolas, Segoe UI" FontSize="12" Foreground="#9A9A9A" Margin="14,0,0,0" VerticalAlignment="Center"/>
    </Grid>
    <Border x:Name="SlowBanner" Visibility="Collapsed" Background="#2A2418" BorderBrush="#6B5326" BorderThickness="1" CornerRadius="6" Padding="10,7" Margin="0,0,0,10">
      <TextBlock x:Name="SlowText" Text="Slow storage detected - this step can take longer, please wait." FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12" Foreground="#F0C46D" TextWrapping="Wrap"/>
    </Border>
    <Border Height="1" Background="#2A2A2A" Margin="0,0,0,12"/>
    <ScrollViewer x:Name="Scroll" Height="224" VerticalScrollBarVisibility="Hidden">
      <StackPanel x:Name="Steps"/>
    </ScrollViewer>
  </StackPanel>
  <Border Grid.Row="1" Background="#171717" BorderBrush="#2A2A2A" BorderThickness="0,1,0,0" Padding="34,12,34,14">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock x:Name="Foot" Text="The log is written to C:\PSWSetup\Update." FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12" Foreground="#888888" VerticalAlignment="Center"/>
      <StackPanel Grid.Column="1" Orientation="Horizontal">
        <Button x:Name="DetailToggleBtn" Content="Details" Padding="10,4" Margin="0,0,8,0" Background="#262626" Foreground="#D0D0D0" BorderBrush="#3A3A3A" BorderThickness="1" Cursor="Hand" FontSize="12"/>
        <Button x:Name="CancelBtn" Content="Cancel &amp; Rollback" Padding="12,4" Background="#2B1F1E" Foreground="#F1928B" BorderBrush="#6B322E" BorderThickness="1" Cursor="Hand" FontSize="12"/>
      </StackPanel>
    </Grid>
  </Border>
</Grid>
"@)
$steps = $root.FindName('Steps'); $bar = $root.FindName('Bar'); $track = $root.FindName('Track'); $pctText = $root.FindName('Pct')
$scroll = $root.FindName('Scroll'); $sub = $root.FindName('Sub')
$detailLine = $root.FindName('DetailLine'); $timerText = $root.FindName('TimerText')
$slowBanner = $root.FindName('SlowBanner'); $slowText = $root.FindName('SlowText')
$detailToggleBtn = $root.FindName('DetailToggleBtn'); $cancelBtn = $root.FindName('CancelBtn')
$DetailPath = Join-Path (Split-Path -Parent $Path) 'progress-detail.json'
$CancelFlagPath = Join-Path (Split-Path -Parent $Path) 'cancel.flag'
$script:showDetail = $true; $script:startAt = Get-Date; $script:stepStartAt = Get-Date; $script:cancelSent = $false
Translate-PswTree $root
$script:shown = 0; $script:pct = 0; $script:ended = $false
$detailToggleBtn.Add_Click({
  $script:showDetail = -not $script:showDetail
  $detailLine.Visibility = if ($script:showDetail) { 'Visible' } else { 'Collapsed' }
  $detailToggleBtn.Content = if ($script:showDetail) { L 'Hide details' } else { L 'Details' }
})
$cancelBtn.Add_Click({
  if ($script:cancelSent) { return }
  $script:cancelSent = $true
  $cancelBtn.IsEnabled = $false
  $cancelBtn.Content = L 'Rolling back...'
  $sub.Text = L 'Cancelling update and restoring your previous version...'
  try { Set-Content -LiteralPath $CancelFlagPath -Value (Get-Date -Format 'o') -Encoding ASCII -Force } catch { }
})

function New-Line([string]$Text, [bool]$Current) {
  $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,3.5,0,3.5'
  $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = '28'; $g.ColumnDefinitions.Add($c1)
  $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
  $icon = New-Object System.Windows.Controls.TextBlock; $icon.FontFamily = 'Segoe MDL2 Assets'; $icon.FontSize = 13; $icon.VerticalAlignment = 'Center'
  $t = New-Object System.Windows.Controls.TextBlock; $t.Text = (L $Text); $t.FontSize = 14; $t.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($t, 1)
  $g.Children.Add($icon) | Out-Null; $g.Children.Add($t) | Out-Null
  Set-Line $g $Current $Text
  $g
}
function Set-Line($g, [bool]$Current, [string]$Text) {
  $icon = $g.Children[0]; $t = $g.Children[1]
  $bad = $Text -match 'failed|warnings'
  if ($Current) { $icon.Text = [char]0xE91F; $icon.Foreground = '#3B86E0'; $t.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $t.Foreground = '#F3F3F3' }
  elseif ($bad) { $icon.Text = [char]0xE7BA; $icon.Foreground = '#E0A346'; $t.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $t.Foreground = '#F3F3F3' }
  else { $icon.Text = [char]0xE73E; $icon.Foreground = '#6CC27A'; $t.FontFamily = 'Segoe UI, Microsoft YaHei UI'; $t.Foreground = '#9A9A9A' }
}
function Set-Pct([int]$p) {
  $p = [Math]::Max(0, [Math]::Min(100, $p)); $script:pct = $p
  $pctText.Text = "$p %"
  $w = $track.ActualWidth; if ($w -le 0) { $w = 760 - 68 - 64 }
  $bar.Width = [Math]::Max(0, $w * $p / 100)
}
function Update-FromLines([string[]]$Lines) {
  foreach ($ln in $Lines) {
    if ($ln -eq 'END') { $script:ended = $true; continue }
    $parts = $ln -split "`t", 2; if ($parts.Count -lt 2) { continue }
    if ($steps.Children.Count) { $prev = $steps.Children[$steps.Children.Count - 1]; Set-Line $prev $false $prev.Children[1].Text }
    $last = [int]$parts[0] -ge 100
    $steps.Children.Add((New-Line $parts[1] (-not $last))) | Out-Null
    Set-Pct ([int]$parts[0])
    if ($last) { $sub.Text = (L $parts[1]) + '.' }
  }
  $scroll.ScrollToEnd()
}

if ($Preview) {
  Update-FromLines @("3`tChecking the installation", "8`tInstalling the PSWloader certificate", "12`tPreparing the graphics driver settings",
                     "16`tInstalling the Visual C++ runtime", "20`tInstalling the graphics driver", "27`tInstalling the Bluetooth driver",
                     "34`tInstalling the Ethernet driver", "41`tInstalling the M.2 storage driver")
  $root.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
  $root.Arrange([System.Windows.Rect]::new($root.DesiredSize)); $root.UpdateLayout(); Set-Pct $script:pct; $root.UpdateLayout()
  $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]($root.ActualWidth * 2), [int]($root.ActualHeight * 2), 192, 192, [System.Windows.Media.PixelFormats]::Pbgra32)
  $bmp.Render($root); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
  $fs = [IO.File]::Create($Preview); $enc.Save($fs); $fs.Close(); exit 0
}

$w = New-Object System.Windows.Window
$w.Title = if ($Version) { "PSWloader Updater $Version" } else { 'PSWloader Updater' }
$w.Content = $root; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'CanMinimize'; $w.WindowStartupLocation = 'CenterScreen'; $w.ShowInTaskbar = $true
$timer = New-Object System.Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({
  try {
    $el = (Get-Date) - $script:startAt
    $stEl = (Get-Date) - $script:stepStartAt
    $timerText.Text = ('{0:00}:{1:00}' -f [int][Math]::Floor($el.TotalMinutes), $el.Seconds) + (' (step {0:00}:{1:00})' -f [int][Math]::Floor($stEl.TotalMinutes), $stEl.Seconds)
    if (Test-Path -LiteralPath $DetailPath) {
      $pd = Get-Content -LiteralPath $DetailPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
      if ($pd) {
        if ($null -ne $pd.percent -and ([int]$pd.percent -gt $script:pct -or $pd.phase -in 'rolling_back','cancelled')) {
          Set-Pct ([int]$pd.percent)
        }
        if ($pd.stepStartedAt) {
          try { $script:stepStartAt = ([datetime]$pd.stepStartedAt).ToLocalTime() } catch { }
        }
        $detParts = @()
        if ($pd.step) { $detParts += (L ([string]$pd.step)) }
        if ($pd.detail -and ([string]$pd.detail -ne [string]$pd.step)) { $detParts += [string]$pd.detail }
        $detailLine.Text = ($detParts -join ' · ')
        if ($pd.slowDisk) {
          $slowBanner.Visibility = 'Visible'
          $slowText.Text = if ($pd.slowReason) { [string]$pd.slowReason } else { L 'Slow storage detected - this step can take longer, please wait.' }
        }
        if ($pd.phase -eq 'rolling_back') {
          $cancelBtn.IsEnabled = $false; $cancelBtn.Content = L 'Rolling back...'
          $sub.Text = L 'Cancelling update and restoring your previous version...'
        } elseif ($pd.phase -eq 'cancelled') {
          $cancelBtn.Visibility = 'Collapsed'
          $sub.Text = L 'The update was cancelled and rolled back. Your previous version is still installed.'
        } elseif ($pd.cancellable -eq $false -or $script:pct -ge 98) {
          $cancelBtn.IsEnabled = $false
        }
      }
    }
  } catch { }
  try {
    $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
    $all = @(($sr.ReadToEnd() -split "`r?`n") | Where-Object { $_ -ne '' }); $sr.Close()
    if ($all.Count -gt $script:shown) { Update-FromLines $all[$script:shown..($all.Count - 1)]; $script:shown = $all.Count; $script:stepStartAt = Get-Date }
  } catch { }
  if ($script:ended) { $timer.Stop(); $w.Close() }
})
$w.Add_ContentRendered({ Set-Pct $script:pct; $timer.Start() })
Set-PswDarkTitle $w; [void]$w.ShowDialog()
