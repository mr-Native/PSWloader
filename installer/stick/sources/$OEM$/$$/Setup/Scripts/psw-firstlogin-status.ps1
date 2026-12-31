# psw-firstlogin-status.ps1 v1.3 (PSWloader v1.2; v1.3: the reason from C:\ProgramData\PSWloader\setup-result.json (PSWSetup
# 0.6.2), "Retry installation" (PSWSetup.exe as administrator, then the result again) and "Create support zip" (PSWSelfCheck, then
# the folder with the zip); v1.2: same look as the welcome window; v1.1: support zip hint) - shown once on the first Desktop
# sign-in after SetupComplete.cmd (RunOnce PSWSetupStatus). -Preview <png> renders the window into a picture (layout check).
param([int]$ExitCode = 0, [string]$Preview = '', [string]$Lang = '')
foreach ($lp in @("$env:ProgramFiles\PSWloader\PSWLang.ps1", "$env:ProgramData\PSWloader\PSWLang.ps1", "$env:SystemDrive\PSWSetup\payload\tools\dashboard\PSWLang.ps1", (Join-Path $PSScriptRoot '..\..\..\..\..\..\dashboard\PSWLang.ps1'))) {
  if ($lp -and (Test-Path -LiteralPath $lp)) { try { . $lp; Initialize-PswLang $Lang; break } catch { } }
}
if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L([string]$s) { $s } }
$logDir = "$env:SystemDrive\PSWSetup\logs"
$resultFile = "$env:ProgramData\PSWloader\setup-result.json"
$setupExe = "$env:SystemDrive\PSWSetup\PSWSetup.exe"
$zipDir = 'C:\PSWloader\selfcheck\results'
$issues = 'https://github.com/mr-Native/PSWloader/issues'
$names = @{ Gpu = 'GPU driver'; Power = 'Power and fan driver'; Network = 'Ethernet driver'; WiFi = 'Wi-Fi driver'; Bluetooth = 'Bluetooth driver'
            Storage = 'M.2 storage drivers'; Boot = 'Boot settings'; Cmos = 'Clock driver'; Tpm = 'TPM 2.0'; NetMsi = 'Wi-Fi interrupts'; UsbMsi = 'USB 3 interrupts'; PowerButton = 'Power button'; Thermal = 'Fan and power manager'
            VCRedist = 'Visual C++ runtime'; SelfCheck = 'Support tool'; Tasks = 'Start tasks'; System = 'System settings'; PowerPlan = 'Power plan'
            Names = 'Device names'; Watermark = 'Desktop text'; BootMenu = 'Boot Manager shortcut'; Display = 'PSWloader Display'; Signing = 'Driver signing' }
function Get-Name([string]$c) { if ($names.ContainsKey($c)) { L $names[$c] } else { $c } }
function Get-Short([string]$t) { $t = ($t -replace '\s+', ' ').Trim(); if ($t.Length -gt 150) { $t.Substring(0, 147) + '...' } else { $t } }

function Get-Page([int]$rc) {
  $r = $null; try { $r = Get-Content -LiteralPath $resultFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
  $latest = Get-ChildItem -LiteralPath $logDir -Filter 'setup_psw*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  $log = if ($r -and $r.log) { $r.log } elseif ($latest) { $latest.FullName } else { $logDir }
  $logLbl = L 'Log:'
  if ($rc -eq 0 -or $rc -eq 3010) {
    return @{ ok = $true; head = (L 'PSWloader installed and set up successfully')
      body = "$(L 'All drivers and tools were installed successfully.')`n`n$(L 'Restart now so they start working.')`n`n$logLbl $log" }
  }
  $why = @()
  if ($r -and $r.failed) { foreach ($p in $r.failed.PSObject.Properties) { $why += "$(Get-Name $p.Name): $(Get-Short $p.Value)" } }
  if (-not $why.Count -and $rc -eq 1460) { $why += $(if ($r -and $r.current) { "$(Get-Name $r.current)" } else { '> 20 min' }) }
  if (-not $why.Count -and $r -and $r.error) { $why += (Get-Short $r.error) }
  if ($r -and $r.incomplete) { foreach ($p in $r.incomplete.PSObject.Properties) { if (-not ($r.failed -and $r.failed.PSObject.Properties[$p.Name])) { $why += "$(Get-Name $p.Name)" } } }
  if (-not $why.Count) { $why += "exit code $rc" }
  $lead = if ($rc -eq 1460) { L 'The automatic driver installation did not finish within 20 minutes.' } else { L 'The automatic driver installation did not finish because of an error.' }
  @{ ok = $false; head = (L 'PSWloader installation needs a look')
     body = "$lead`n`n$(L 'Reason:') $(($why | Select-Object -First 4) -join "`n")`n`n" +
            "$(L 'Retry the installation with the button below, or create a support zip and attach it to an issue on GitHub.')`n`n$logLbl $log" }
}

function Initialize-Ps5DisplayScaling {
  $flag = "$env:ProgramData\PSWloader\dpi-initialized.flag"
  if (Test-Path -LiteralPath $flag) { return }
  try {
    $gpuReal = @(Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_1002&DEV_13' -and $_.Status -eq 'OK' }).Count -gt 0
    if (-not ('PswDpiInit.Scaler' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace PswDpiInit {
  [StructLayout(LayoutKind.Sequential)] public struct LUID { public uint LowPart; public int HighPart; }
  [StructLayout(LayoutKind.Sequential)] public struct RATIONAL { public uint Numerator; public uint Denominator; }
  [StructLayout(LayoutKind.Sequential)] public struct PATH_SOURCE { public LUID adapterId; public uint id; public uint modeInfoIdx; public uint statusFlags; }
  [StructLayout(LayoutKind.Sequential)] public struct PATH_TARGET { public LUID adapterId; public uint id; public uint modeInfoIdx; public uint outputTechnology; public uint rotation; public uint scaling; public RATIONAL refreshRate; public uint scanLineOrdering; public int targetAvailable; public uint statusFlags; }
  [StructLayout(LayoutKind.Sequential)] public struct PATH_INFO { public PATH_SOURCE sourceInfo; public PATH_TARGET targetInfo; public uint flags; }
  [StructLayout(LayoutKind.Sequential)] public struct MODE_INFO { public uint infoType; public uint id; public LUID adapterId; public uint w; public uint h; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 10)] public uint[] pad; }
  [StructLayout(LayoutKind.Sequential)] public struct DEV_HDR { public int type; public uint size; public LUID adapterId; public uint id; }
  [StructLayout(LayoutKind.Sequential)] public struct DPI_GET { public DEV_HDR hdr; public int minRel; public int curRel; public int maxRel; }
  [StructLayout(LayoutKind.Sequential)] public struct DPI_SET { public DEV_HDR hdr; public int scaleRel; }
  public static class Scaler {
    [DllImport("user32.dll")] public static extern int GetDisplayConfigBufferSizes(uint flags, out uint numPath, out uint numMode);
    [DllImport("user32.dll")] public static extern int QueryDisplayConfig(uint flags, ref uint numPath, [Out] PATH_INFO[] paths, ref uint numMode, [Out] MODE_INFO[] modes, IntPtr top);
    [DllImport("user32.dll")] public static extern int DisplayConfigGetDeviceInfo(ref DPI_GET pkt);
    [DllImport("user32.dll")] public static extern int DisplayConfigSetDeviceInfo(ref DPI_SET pkt);
    public static string Apply() {
      int[] scales = new int[] { 100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500 };
      uint np = 0, nm = 0;
      int rc = GetDisplayConfigBufferSizes(2, out np, out nm);
      if (rc != 0 || np == 0) return "sizes rc=" + rc + " np=" + np;
      PATH_INFO[] paths = new PATH_INFO[np];
      MODE_INFO[] modes = new MODE_INFO[nm];
      rc = QueryDisplayConfig(2, ref np, paths, ref nm, modes, IntPtr.Zero);
      if (rc != 0) return "query rc=" + rc;
      List<string> notes = new List<string>();
      for (int i = 0; i < np; i++) {
        uint mid = paths[i].sourceInfo.modeInfoIdx;
        if (mid >= nm || modes[mid].infoType != 1) continue;
        uint w = modes[mid].w, h = modes[mid].h;
        if (w == 0 || h == 0) continue;
        DPI_GET g = new DPI_GET();
        g.hdr.type = -3; g.hdr.size = (uint)Marshal.SizeOf(typeof(DPI_GET));
        g.hdr.adapterId = paths[i].sourceInfo.adapterId; g.hdr.id = paths[i].sourceInfo.id;
        int grc = DisplayConfigGetDeviceInfo(ref g);
        if (grc != 0) { notes.Add("p" + i + ":get=" + grc); continue; }
        int recIdx = -g.minRel;
        if (recIdx < 0 || recIdx >= scales.Length) { notes.Add("p" + i + ":recIdx=" + recIdx); continue; }
        if (g.curRel != 0) { notes.Add("p" + i + ":manual curRel=" + g.curRel); continue; }
        int curPct = scales[recIdx];
        if ((h * 100) / (uint)curPct >= 900) { notes.Add("p" + i + ":" + w + "x" + h + "@" + curPct + "% ok"); continue; }
        int wantPct = (w >= 3840) ? 150 : (w >= 2560) ? 125 : (w >= 1920) ? 100 : curPct;
        int wantIdx = Array.IndexOf(scales, wantPct);
        if (wantIdx < 0) continue;
        int targetRel = wantIdx - recIdx;
        if (targetRel < g.minRel) targetRel = g.minRel;
        if (targetRel > 0) targetRel = 0;
        if (targetRel < g.curRel) {
          DPI_SET sp = new DPI_SET();
          sp.hdr.type = -4; sp.hdr.size = (uint)Marshal.SizeOf(typeof(DPI_SET));
          sp.hdr.adapterId = paths[i].sourceInfo.adapterId; sp.hdr.id = paths[i].sourceInfo.id;
          sp.scaleRel = targetRel;
          int src = DisplayConfigSetDeviceInfo(ref sp);
          notes.Add("p" + i + ":" + w + "x" + h + " " + curPct + "%->" + scales[recIdx + targetRel] + "% rc=" + src);
        }
      }
      return string.Join("; ", notes.ToArray());
    }
  }
}
'@ -ErrorAction Stop
    }
    $res = [PswDpiInit.Scaler]::Apply()
    try {
      New-Item -ItemType Directory -Force "$env:ProgramData\PSWloader\logs" -ErrorAction SilentlyContinue | Out-Null
      Add-Content -LiteralPath "$env:ProgramData\PSWloader\logs\dpi-init.log" -Value ("{0:s} firstlogin gpu={1} {2}" -f (Get-Date), $gpuReal, $res) -Encoding UTF8
      if ($gpuReal) { Set-Content -LiteralPath $flag -Value (Get-Date).ToString('s') -Encoding ASCII }
    } catch { }
  } catch { }
}
if (-not $Preview) { Initialize-Ps5DisplayScaling }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
try { [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly } catch { }   # v1.2: software rendering, independent of the GPU driver
function Set-PswDarkTitle($Window) {   # v1.2: PSWloader windows have no Windows title bar (PowerShell icon,
  # title text) - a frameless window with its own minimize/close buttons at the top right, moved by dragging any free area;
  # the PSWloader logo with an own identity in the taskbar; in front when it appears (Windows' foreground lock kept windows
  # of background tasks behind others - a short Alt key press lets SetForegroundWindow through)
  try { $pre = "$env:ProgramFiles\PSWloader\PswDwm.dll"   # compiled once by PSWSetup (component Dashboard) - saves about half a second of compiling at every start
        if (-not ('PswDwm.Native' -as [type]) -and (Test-Path -LiteralPath $pre)) { try { Add-Type -Path $pre } catch { } }
        if (-not ('PswDwm.Native' -as [type])) { Add-Type -Namespace PswDwm -Name Native -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[DllImport("user32.dll")] public static extern bool BringWindowToTop(System.IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h, int c);
[DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, System.UIntPtr e);
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
'@ } } catch { }
  try { [void][PswDwm.Native]::SetCurrentProcessExplicitAppUserModelID('PSWloader.Windows')   # own taskbar entry, not PowerShell's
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
      $b.Add_MouseEnter({ $this.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($(if ($this.Tag -eq 'close') { '#C42B1C' } else { '#282B33' })) })
      $b.Add_MouseLeave({ $this.Background = [System.Windows.Media.Brushes]::Transparent })
      $b.Add_MouseLeftButtonDown({ $_.Handled = $true })
      $b.Add_MouseLeftButtonUp({ $pw = [System.Windows.Window]::GetWindow($this); if ($this.Tag -eq 'min') { $pw.WindowState = 'Minimized' } else { $pw.Close() } })
      [void]$bar.Children.Add($b) }
    [void]$g.Children.Add($bar); $Window.Content = $g
    $Window.Add_MouseLeftButtonDown({ try { $this.DragMove() } catch { } })
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
    $v = 1; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)
    $v = 2; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)
    $v = 0x00352E2B; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 34, [ref]$v, 4)
  } catch { }
  $Window.Add_ContentRendered({
    try { $h = (New-Object System.Windows.Interop.WindowInteropHelper $this).Handle
          [PswDwm.Native]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [PswDwm.Native]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
          [void][PswDwm.Native]::ShowWindow($h, 9); [void][PswDwm.Native]::SetForegroundWindow($h); [void][PswDwm.Native]::BringWindowToTop($h) } catch { }
    $this.Activate() | Out-Null })
}
$esc = { param($t) [Security.SecurityElement]::Escape($t) -replace "`n", '&#x0a;' }
function New-Page($pg) {
  $btns = if ($pg.ok) {
    "<Button x:Name=`"C`" Style=`"{StaticResource Btn}`" Content=`"$(& $esc (L 'Later'))`" Background=`"#272A31`" Foreground=`"#E8ECF2`" BorderBrush=`"#343842`" BorderThickness=`"1`" Margin=`"0,0,10,0`" IsCancel=`"True`" MinWidth=`"108`"/>" +
    "<Button x:Name=`"A`" Style=`"{StaticResource PrimBtn}`" Content=`"$(& $esc (L 'Restart now'))`" Background=`"#3478D6`" Foreground=`"#FFFFFF`" BorderBrush=`"#3C82E2`" BorderThickness=`"1`" IsDefault=`"True`"/>"
  } else {
    "<Button x:Name=`"B`" Style=`"{StaticResource Btn}`" Content=`"$(& $esc (L 'Create support zip'))`" Background=`"#272A31`" Foreground=`"#E8ECF2`" BorderBrush=`"#343842`" BorderThickness=`"1`" Margin=`"0,0,10,0`"/>" +
    "<Button x:Name=`"C`" Style=`"{StaticResource Btn}`" Content=`"$(& $esc (L 'Close'))`" Background=`"#272A31`" Foreground=`"#E8ECF2`" BorderBrush=`"#343842`" BorderThickness=`"1`" Margin=`"0,0,10,0`" IsCancel=`"True`" MinWidth=`"108`"/>" +
    "<Button x:Name=`"A`" Style=`"{StaticResource PrimBtn}`" Content=`"$(& $esc (L 'Retry installation'))`" Background=`"#3478D6`" Foreground=`"#FFFFFF`" BorderBrush=`"#3C82E2`" BorderThickness=`"1`" IsDefault=`"True`"/>"
  }
  $dotCol = if ($pg.ok) { '#4CC37A' } else { '#DFA34A' }
  [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#1A1C20" Width="740" TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="Grayscale" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Height" Value="34"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="18,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="6" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#30343D"/><Setter TargetName="B" Property="BorderBrush" Value="#424754"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.82"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#4A8FE7"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="PrimBtn" TargetType="Button" BasedOn="{StaticResource Btn}">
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
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#74ADF0"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Grid.Row="0" Margin="30,26,30,24">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,18">
      <Grid Width="28" Height="28"><Border CornerRadius="14" Background="#3478D6"/><Path Data="M9.2,8.4 L14.5,14 L9.2,19.6 M15.0,8.4 L20.3,14 L15.0,19.6" Stroke="#1A1C20" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid>
      <TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" FontSize="18"><Run Text="PSW" Foreground="#F2F4F7"/><Run Text="loader" Foreground="#3478D6"/></TextBlock>
      <Ellipse Width="7" Height="7" Fill="$dotCol" VerticalAlignment="Center" Margin="14,1,0,0"/>
    </StackPanel>
    <TextBlock Text="$(& $esc $pg.head)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="20" Foreground="#F2F4F7" Margin="0,0,0,10" TextWrapping="Wrap"/>
    <TextBlock Text="$(& $esc $pg.body)" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="13.5" LineHeight="20" Foreground="#B4BAC5" TextWrapping="Wrap"/>
  </StackPanel>
  <Border Grid.Row="1" Background="#141518" BorderBrush="#282B33" BorderThickness="0,1,0,0" Padding="30,14,30,16">
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">$btns</StackPanel>
  </Border>
</Grid>
"@)
}

if ($Preview) {
  $root = New-Page (Get-Page $ExitCode)
  $root.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
  $root.Arrange([System.Windows.Rect]::new($root.DesiredSize)); $root.UpdateLayout()
  $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]($root.ActualWidth * 2), [int]($root.ActualHeight * 2), 192, 192, [System.Windows.Media.PixelFormats]::Pbgra32)
  $bmp.Render($root); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
  $fs = [IO.File]::Create($Preview); $enc.Save($fs); $fs.Close(); "preview $Preview"; exit 0
}

# the window comes back after "Retry installation" (with the new result) and after "Create support zip"
$rc = $ExitCode
while ($true) {
  $pg = Get-Page $rc; $root = New-Page $pg
  $w = New-Object System.Windows.Window
  $w.Title = L 'PSWloader Setup'; $w.Content = $root; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'NoResize'
  $w.WindowStartupLocation = 'CenterScreen'; $w.Topmost = $true; $w.ShowInTaskbar = $true
  $script:act = ''
  $root.FindName('A').Add_Click({ $script:act = 'A'; $w.Close() })
  $b = $root.FindName('B'); if ($b) { $b.Add_Click({ $script:act = 'B'; $w.Close() }) }
  $root.FindName('C').Add_Click({ $w.Close() })
  Set-PswDarkTitle $w
  $w.Add_ContentRendered({ try { $a = $root.FindName('A'); if ($a) { [void][System.Windows.Input.Keyboard]::Focus($a) } } catch { } })
  [void]$w.ShowDialog()
  if ($script:act -eq 'A' -and $pg.ok) { Start-Process "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r /t 0' -WindowStyle Hidden; break }
  if ($script:act -eq 'A') {   # retry: PSWSetup as administrator (UAC), its own window shows the progress
    try { $p = Start-Process $setupExe -ArgumentList '-NoRestart' -Verb RunAs -Wait -PassThru; $rc = $p.ExitCode } catch { }
    continue
  }
  if ($script:act -eq 'B') {   # support zip, then the folder with the newest zip
    $sc = 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1'
    if (-not (Test-Path $sc)) { $sc = "$env:SystemDrive\PSWSetup\payload\tools\selfcheck\PSWSelfCheck.ps1" }
    try { Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$sc`" -NoExplorer" -Verb RunAs -Wait } catch { }
    $zip = Get-ChildItem -LiteralPath $zipDir -Filter 'PSW-selfcheck-*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($zip) { Start-Process explorer.exe -ArgumentList "/select,`"$($zip.FullName)`"" } else { Start-Process explorer.exe -ArgumentList "`"$logDir`"" }
    Start-Process $issues
    continue
  }
  break
}
