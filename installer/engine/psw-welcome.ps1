# psw-welcome.ps1 v1.15 (PSWloader v1.3.2; v1.15: no "What's new" window any more - a pre-release shows none, a release opens the Dashboard on its "What's new" page (-NewsJson gives the Dashboard the cards); the silent repair shows no window either - what is left or a restart it needs opens the Dashboard on Health; v1.14: no silent repair while an update waits for its restart; v1.13: v1.3.2 cards picture fixes + updates in the Dashboard; v1.12: own news for v1.3.2 (all 40 GPU compute units), a pre-release shows the news of its release (v1.3.2-beta -> v1.3.2) and the hotfix card only without them; v1.11: a version without its own news (a hotfix such as v1.3.1, or a pre-release) shows one card "Hotfixes for v1.3 - See Release Notes.", and Release notes always opens the release page of the installed version; v1.10: the version comes from the installed version.json (no fixed version any more); a pre-release (e.g. v1.3.1-beta) shows one card "Pre-Release Hotfixes - See Release Notes" and the Release notes button opens its release page; v1.9: the welcome starts with a highlighted note: Secure Boot, TPM 2.0 and CKS-signed drivers, why most anti-cheat games still refuse them and how Buy Me a Coffee can help, without a guarantee; v1.8: before the windows a silent health check with troubleshooting in the background (task PSWloader Fix), a window only when something is left or a restart finishes a repair; v1.7: "Buy me a coffee" no longer closes the window; v1.6: frameless window, Dashboard cards; v1.5: What's new cards without icons (blue bar), banner colours; v1.4: "What's new" as cards with icons, the announced features, Release notes button; v1.3: also "What's new in v1.2" after an update, same look and size; v1.2: WPF;
# v1.1: QR code; v1.0: plain window) - one-time windows after a new installation or an update.
# Started by the logon task "PSWloader Welcome" (PSWSetup on a new installation: -Welcome; the updater: -Welcome -WhatsNew).
# It waits for the first sign-in after the restart that follows the installation/update (the boot must be newer than -After),
# then shows
#   - Welcome (Buy Me a Coffee button, QR code "Scan with Phone") once per PC - mark HKLM\SOFTWARE\PSWloader WelcomeShown=1
#     (or ProgramData\PSWloader\welcome-shown.txt); never again, also not after later updates;
#   - What's new in this version once per version - mark WhatsNewShown=<version>; after the welcome if both are due.
# When nothing is due any more the task removes itself. -Preview <png> [-Page Welcome|WhatsNew] renders a page into a picture.
param([long]$After = 0, [switch]$Welcome, [switch]$WhatsNew, [string]$Preview = '', [ValidateSet('Welcome', 'WhatsNew', 'LangPicker')][string]$Page = 'Welcome', [switch]$Show, [switch]$NewsJson, [string]$Lang = '')   # -Show: the -Page once, no marks (Dashboard); -NewsJson: the news as JSON for the Dashboard
$ErrorActionPreference = 'Stop'
foreach ($lp in @((Join-Path $PSScriptRoot 'PSWLang.ps1'), "$env:ProgramFiles\PSWloader\PSWLang.ps1", "$env:ProgramData\PSWloader\PSWLang.ps1", (Join-Path (Split-Path -Parent $PSScriptRoot) 'dashboard\PSWLang.ps1'))) {
  if ($lp -and (Test-Path -LiteralPath $lp)) { try { . $lp; Initialize-PswLang $Lang; break } catch { } }
}
if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L([string]$s) { $s } }
if (-not (Get-Command Translate-PswTree -ErrorAction SilentlyContinue)) { function Translate-PswTree($e) { } }
if (-not (Get-Command Test-PswLangChosen -ErrorAction SilentlyContinue)) { function Test-PswLangChosen { $true } }
if (-not (Get-Command Set-PswLangCode -ErrorAction SilentlyContinue)) { function Set-PswLangCode([string]$c) { } }
$Version = 'v1.4.3'   # v1.10: fallback only - the installed version (version.json, written by the installer and the updater) wins
try { $vjNow = Get-Content "$env:ProgramData\PSWloader\version.json" -Raw -ErrorAction Stop | ConvertFrom-Json; if ($vjNow.version) { $Version = [string]$vjNow.version } } catch { }
$PreRelease = $Version -match '-'                   # v1.10: v1.3.1-beta and the like
$Url = 'https://buymeacoffee.com/mrnative'
$NotesUrl = 'https://github.com/mr-Native/PSWloader/releases'
$NotesUrl = "$NotesUrl/tag/$Version"   # v1.11: the installed version's own release notes
$key = 'HKLM:\SOFTWARE\PSWloader'
$mark = "$env:ProgramData\PSWloader\welcome-shown.txt"
$task = 'PSWloader Welcome'
function Remove-WelcomeTask { Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue }
function Get-Mark([string]$Name) { (Get-ItemProperty -Path $key -Name $Name -ErrorAction SilentlyContinue).$Name }
function Set-Mark([string]$Name, $Value) {
  try { if (-not (Test-Path $key)) { New-Item -Path $key -Force -ErrorAction SilentlyContinue | Out-Null }; Set-ItemProperty -Path $key -Name $Name -Value $Value -ErrorAction SilentlyContinue } catch { }
}

$showWelcome = $false; $showNews = $false
if ($Preview -or $Show -or $NewsJson) { $showWelcome = $Page -eq 'Welcome'; $showNews = $Page -eq 'WhatsNew' }
else {
  $welcomeDone = (Get-Mark 'WelcomeShown') -eq 1 -or (Test-Path -LiteralPath $mark)
  $showWelcome = $Welcome -and -not $welcomeDone
  $showNews = $false   # v1.17: What's new window/page permanently disabled
  if (-not $showWelcome -and -not $showNews) { Remove-WelcomeTask; exit 0 }
  $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
  if ($After -gt 0 -and $boot -and $boot.ToFileTimeUtc() -le $After) { exit 0 }   # same boot as the installation/update: wait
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
      Add-Content -LiteralPath "$env:ProgramData\PSWloader\logs\dpi-init.log" -Value ("{0:s} welcome gpu={1} {2}" -f (Get-Date), $gpuReal, $res) -Encoding UTF8
      if ($gpuReal) { Set-Content -LiteralPath $flag -Value (Get-Date).ToString('s') -Encoding ASCII }
    } catch { }
  } catch { }
}
if (-not ($Preview -or $Show -or $NewsJson)) { Initialize-Ps5DisplayScaling }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
function Initialize-PswNative {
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
}
function Focus-PswWindow($Window, $DefaultControl = $null) {
  Initialize-PswNative
  try { $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).Handle
        if ($h -ne [IntPtr]::Zero) {
          [PswDwm.Native]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [PswDwm.Native]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
          [void][PswDwm.Native]::ShowWindow($h, 9); [void][PswDwm.Native]::SetForegroundWindow($h); [void][PswDwm.Native]::BringWindowToTop($h)
        } } catch { }
  try { $Window.Activate() | Out-Null } catch { }
  if ($DefaultControl) { try { [void][System.Windows.Input.Keyboard]::Focus($DefaultControl) } catch { } }
}
function Set-PswDarkTitle($Window) {   # v1.2: PSWloader windows have no Windows title bar (PowerShell icon,
  # title text) - a frameless window with its own minimize/close buttons at the top right, moved by dragging any free area;
  # the PSWloader logo with an own identity in the taskbar; in front when it appears (Windows' foreground lock kept windows
  # of background tasks behind others - a short Alt key press lets SetForegroundWindow through)
  Initialize-PswNative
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
      $b.Add_MouseEnter({ $this.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($(if ($this.Tag -eq 'close') { '#C42B1C' } else { '#262B36' })) })
      $b.Add_MouseLeave({ $this.Background = [System.Windows.Media.Brushes]::Transparent })
      $b.Add_MouseLeftButtonDown({ $_.Handled = $true })
      $b.Add_MouseLeftButtonUp({ $pw = [System.Windows.Window]::GetWindow($this); if ($this.Tag -eq 'min') { $pw.WindowState = 'Minimized' } else { $pw.Close() } })
      [void]$bar.Children.Add($b) }
    [void]$g.Children.Add($bar); $Window.Content = $g
    $Window.Add_MouseLeftButtonDown({ try { $this.DragMove() } catch { } })
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
    $v = 1; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)            # dark frame
    $v = 2; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)            # Windows 11: rounded corners (with its shadow)
    $v = 0x00342923; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 34, [ref]$v, 4)   # Windows 11: subtle graphite border (#232934)
  } catch { }
  $Window.Add_ContentRendered({
    try { $h = (New-Object System.Windows.Interop.WindowInteropHelper $this).Handle
          [PswDwm.Native]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [PswDwm.Native]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
          [void][PswDwm.Native]::ShowWindow($h, 9); [void][PswDwm.Native]::SetForegroundWindow($h); [void][PswDwm.Native]::BringWindowToTop($h) } catch { }
    $this.Activate() | Out-Null })
}

# QR code of $Url (qrencode -s 10 -m 0 -l M, 29 modules, 290 x 290 px), drawn pixel-exact
$qrPng = 'iVBORw0KGgoAAAANSUhEUgAAASIAAAEiAQMAAABncE31AAAABlBMVEUAAAD///+l2Z/dAAAAAnRSTlP//8i138cAAAAJcEhZcwAACxIAAAsSAdLdfvwAAAGVSURBVGiB7ZnLDYQwDEQtbQEpidYpiQKQvGT8C3uO9zQ+RAE/TiN/EXH7qJ7jFjmueXteqF7hO4RUC3XoNPiGmgE13h5JNVFTCNPlUQi6xO1Bp3Sk/kAhFAYUElJ/pVSnLtPOmahI9VORmZzX+/2lkmqj3D5LLYgjfKR6KP0xtETmq5ekWiiEA1IRXBUnXpZJdVKovrgOHLeLc4p3p1E7SG2nALzMxMk4MR1JNVBWh6cQ0KU60ajNpJooe4AhRynqMOKkthGkWqgApuUYhnZUYhGR0UNqL2W7HqsAdViIeJWeOpJqoNysDschi0y3VNUgtZWqGKmk5MXYOlFSfdQp1YlCHJ9+zeGdKKkOKtY8tWnOPVstgUi1ULHWV13FyTFMSfVRPgBAlxGjQGYr+0hJtVCatvBemzVChFQLFeZNqPlkrHz1TKT2UgfkedWCRTB8TqqLqj9ZGRi+eZAIEVLNlN18CshKIetejlQTZX2RqoYvouNXR1LbqMhM3n9e4pZTwCt/kdpIuXlV8H+MORS8d0OkdlJfix6mko20RWEAAAAASUVORK5CYII='

# common look (780 wide, modern graphite surface, separated footer with primary/secondary buttons) - psw-firstlogin-status.ps1 uses the same
$style = @'
  <Grid.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Height" Value="36"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="20,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="6" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#333333"/><Setter TargetName="B" Property="BorderBrush" Value="#444444"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.82"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#F3F3F3"/></Trigger>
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
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#4D94E8"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="#2F75CC"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#FFFFFF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock"><Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="23"/>
      <Setter Property="Foreground" Value="#F3F3F3"/><Setter Property="Margin" Value="0,0,0,16"/></Style>
    <Style x:Key="Body" TargetType="TextBlock"><Setter Property="FontFamily" Value="Segoe UI, Microsoft YaHei UI"/><Setter Property="FontSize" Value="14"/>
      <Setter Property="LineHeight" Value="21"/><Setter Property="Foreground" Value="#C6C6C6"/><Setter Property="TextWrapping" Value="Wrap"/></Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
'@
$open = '<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#1E1E1E" Width="760" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">'
$footer = @'
  <Border Grid.Row="1" Background="#171717" BorderBrush="#2A2A2A" BorderThickness="0,1,0,0" Padding="34,15,34,17">
    <StackPanel Orientation="Horizontal">BUTTONS</StackPanel>
  </Border>
</Grid>
'@

$welcomeXaml = $open + $style + @'
  <StackPanel Grid.Row="0" Margin="34,28,34,26">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,16"><Grid Width="28" Height="28"><Border CornerRadius="14" Background="#3B86E0"/><Path Data="M9.2,8.4 L14.5,14 L9.2,19.6 M15.0,8.4 L20.3,14 L15.0,19.6" Stroke="#1E1E1E" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid><TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" FontSize="18"><Run Text="PSW" Foreground="#F3F3F3"/><Run Text="loader" Foreground="#3B86E0"/></TextBlock></StackPanel>
    <TextBlock Style="{StaticResource Head}" Text="Welcome to PSWloader!"/>
    <Border Background="#26221B" BorderBrush="#3D3425" BorderThickness="1" CornerRadius="8" Padding="18,15,20,15" Margin="0,0,0,22">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Border Width="24" Height="24" CornerRadius="12" Background="#E0A346" VerticalAlignment="Top" Margin="0,2,14,0"><TextBlock Text="!" FontFamily="Segoe UI" FontWeight="Bold" FontSize="14.5" Foreground="#1A150D" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,0,0,1"/></Border>
        <StackPanel Grid.Column="1">
          <TextBlock FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="15" Foreground="#F3F3F3" TextWrapping="Wrap" Margin="0,1,0,8" Text="Secure, signed and verified &#x2013; but most anti-cheat games still won&#x2019;t start"/>
          <TextBlock Style="{StaticResource Body}">
            <Run Text="PSWloader now runs Windows the way it is meant to run: with Secure Boot, TPM 2.0 and its own signed drivers (Custom Kernel Signers, CKS) &#x2013; no more test mode."/>
            <LineBreak/><LineBreak/>
            <Run Text="Most anti-cheat systems, such as Easy Anti-Cheat, BattlEye or Vanguard, still refuse these drivers. They only trust drivers that are signed through Microsoft&#x2019;s developer program, and that costs a few hundred euros every year."/>
            <LineBreak/><LineBreak/>
            <Run Text="If you would like to see anti-cheat games on PSWloader one day, you can help cover this with Buy Me a Coffee. Please keep in mind: this is the hurdle we know about today. Once it is cleared, we can look at whatever technical hurdles come next &#x2013; so there is no guarantee that it will work."/>
          </TextBlock>
        </StackPanel>
      </Grid>
    </Border>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock Grid.Column="0" Style="{StaticResource Body}" Margin="0,0,30,0">
        <Run Text="This project started out of personal interest and has no commercial purpose. However, if you enjoy using PSWloader, I would really appreciate your support on Buy Me a Coffee. Your contribution helps me continue expanding, improving and updating the project in the long run."/>
        <LineBreak/><LineBreak/>
        <Run Text="You can support me with the button below, or scan the code with your phone."/>
        <LineBreak/><LineBreak/>
        <Run Text="Regardless of whether you choose to support the project, this message will only be shown to you once."/>
        <Run x:Name="Smile" FontFamily="Segoe UI Emoji"/>
      </TextBlock>
      <Border Grid.Column="1" VerticalAlignment="Top" Background="#242424" BorderBrush="#303030" BorderThickness="1" CornerRadius="8" Padding="14,14,14,10">
        <StackPanel>
          <Border Background="White" CornerRadius="6" Padding="12">
            <Image x:Name="Qr" Width="148" Height="148" RenderOptions.BitmapScalingMode="NearestNeighbor"/>
          </Border>
          <TextBlock Text="Scan with Phone" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12" Foreground="#9A9A9A" HorizontalAlignment="Center" Margin="0,9,0,0"/>
        </StackPanel>
      </Border>
    </Grid>
  </StackPanel>
'@ + $footer.Replace('BUTTONS', @'
<Button x:Name="Coffee" Style="{StaticResource PrimBtn}" Content="Buy me a coffee" Background="#3B86E0" Foreground="#FFFFFF" BorderBrush="#3B86E0" BorderThickness="1" IsDefault="True"/>
      <Button x:Name="Close" Style="{StaticResource Btn}" Content="Close" Background="#2B2B2B" Foreground="#F3F3F3" BorderBrush="#3A3A3A" BorderThickness="1" Margin="10,0,0,0" IsCancel="True" MinWidth="108"/>
'@)

# What's new history (newest first): when updating across multiple versions (e.g. v1.1 -> v1.2.2),
# show the latest version first with a button to step through all intermediate updated versions.
$NewsOrder = @('v1.3', 'v1.2.2', 'v1.2.1', 'v1.2')
$NewsByVer = @{
  'v1.3' = @(
    @([char]0xE72E, 'UEFI Secure Boot & CKS 2026', 'Boots Windows 11 with UEFI Secure Boot ON and Test Signing OFF using Custom Kernel Signers.'),
    @([char]0xE8D7, 'Software TPM 2.0', 'Adds bare-metal PS5 Software TPM 2.0 (ACPI CRB + Windows service) with live Dashboard & UEFI status.'),
    @([char]0xE701, 'Includes All v1.2.2 Fixes', 'Includes MediaTek Wi-Fi & Bluetooth 0.9.0.0 firmware fixes, HDMI audio recovery, and updated diagnostics.')
  )
  'v1.2.2' = @(
    @([char]0xE701, 'Hotfix & Compatibility Improvements', 'Fixes MediaTek Wi-Fi & Bluetooth across PS5 revisions, adds automatic HDMI audio recovery, and improves update safety and diagnostics.')
  )
  'v1.2.1' = @(
    @([char]0xE9D9, 'Power & Fan Dashboard', 'Manage power presets, fan presets and custom curves live in Windows.'),
    @([char]0xE74F, 'Quieter Fan Curves', 'Re-tuned curves for noticeably quieter operation under light and gaming loads.'),
    @([char]0xE950, 'Gaming Stability & Performance', 'Higher default VRAM, improved memory handling and full boost clocks.'),
    @([char]0xE701, 'Broader Wireless Support', 'Generic Wi-Fi and Bluetooth support across PS5 revisions with faster Wi-Fi.')
  )
  'v1.2' = @(
    @([char]0xE9D9, 'PSWloader Dashboard', 'One app for system overview, health checks, troubleshooting and updates.'),
    @([char]0xE701, 'Bluetooth & Wi-Fi 6 Fixes', 'Onboard Bluetooth transport (ps5btx) and stable Wi-Fi across restarts.'),
    @([char]0xE8B7, 'USB SSD Bulk-Only Mode', 'Switches USB disks from UAS to stable Bulk-Only (BOT) to prevent 0x7B/0x144.'),
    @([char]0xE7F4, 'M.2 & HDMI Hotplug', 'Generic internal M.2 SSD support and automatic HDMI reconnect recovery.')
  )
}
# v1.12/v1.16: news of the releases after v1.3 (newest first; added here so the stick's v1.3 entries stay as they are)
$NewsByVer['v1.4'] = @(
  @([char]0xE7FC, 'NAGi 39v10 GPU Stack & 4K 100/120 Hz HDMI 2.1', 'Updates DirectX 12, DirectX 11, Vulkan and OpenGL to NAGi 39v10 (40.7.216.1323 / 40.7.216.122) with 4K 100/120 Hz FRL pixel clock and FLAVA3 HDMI audio refresh fixes.'),
  @([char]0xE950, 'PS5 Pro Viola Native 60-CU & Firmware 10.xx-13.60', 'Full PS5 Pro Viola GPU microcode handoff, 30-WGP (60 CU) unlock, warm-restart SMU preservation, and automatic 1-CPU WinPE / Stage-2 CKS setup.'),
  @([char]0xE7FC, 'DualSense Sync, RGB Lightbar & Game-Only Overlay', 'Automatic GameOS-to-Windows DualSense Bluetooth sync, full RGB lightbar modes (Console Sync, Static, RGB Flow, Allow Game Lighting), desktop controller navigation, and clean game-only FPS overlay.'),
  @([char]0xE9D9, 'New Dashboard, better Health & Diagnostics', 'Redesigned Dashboard (with Classic toggle), improved Health checks and auto-repair, optional anonymous diagnostics, custom fan profiles, and safer USB defaults.')
)
$NewsByVer['v1.3.2'] = @(
  @([char]0xE7FC, 'DirectX 12 Ultimate (Feature Level 12_2)', 'Generic DirectX 12 Ultimate support across GPUs (64-bit and 32-bit): DXR 1.2, Mesh Shaders, Variable Rate Shading Tier 2, and Sampler Feedback.'),
  @([char]0xE950, 'All 40 GPU Compute Units (Experimental)', 'Power & Fan > Performance has a new switch that turns on the 4 extra GPU units of the PS5. Off by default.'),
  @([char]0xE7F4, 'Picture Fixes & Power Button Gestures', 'Fixes 4K TV / PS5 Slim black screens. Power button: 1x = Reboot, hold 2 s = Shutdown, 3x/5 s = Display Rescue, 5x/5 s = UEFI Boot Manager.'),
  @([char]0xE895, 'Updates in the Dashboard', 'Check, download and install updates right in the Dashboard with live speed/ETA progress, without an administrator prompt.')
)
$NewsByVer['v1.3.4-beta-r8'] = @(
  @([char]0xE72E, 'CKS 2026 Offline Boot Fix (UEFI r6.2.24, #108)', 'Updates the UEFI software RTC default epoch to 2026-12-08 (after CKS 2026 certificate NotBefore 2026-11-27) so PS5-CKS-2026 is authorized on every fresh or offline install without 0xc0000428 on ps5m2flt.sys, and fixes the Selfcheck CKS/clock check.'),
  @([char]0xE88E, 'PS5 Pro & Fast USB SSD Setup Speed Fix', 'Switches target USB SSDs to Bulk-Only Transport (pswbot.sys) already in Windows PE to prevent 10 Gbps UAS stalls on PS5 Pro / PS5 xHCI, and reduces WinPE background polling intervals (keepawake, usbwatch, nvmewatch, pswcks) so Windows Setup no longer stalls in "We''re getting a few things ready".'),
  @([char]0xE8B7, 'Windows 11 Setup Compatibility (#95)', 'Adds BypassStorageCheck alongside TPM/SecureBoot/CPU/RAM checks in autounattend.xml for smoother Windows 11 installation on PS5 and PS5 Pro.')
)
$NewsByVer['v1.3.4-beta-r7'] = @(
  @([char]0xE7F4, '4K 100/120 Hz FRL Color Fix (bc250kmd 0.7.216.1254)', 'Fixes red/magenta screen tint at 4K 100 Hz and 4K 120 Hz HDMI 2.1 FRL by re-applying the DCN201 BT.709 RGB-to-YCbCr CSC matrix after pipe replay (which previously reset MPC_OUT0_CSC to RGB identity) and cleanly clearing 4:2:2 subsampling when returning to TMDS (#90).'),
  @([char]0xEC7A, 'SteamVR & ALVR Shared Texture Stability Fix (#70)', 'Fixes DXGI_ERROR_DRIVER_INTERNAL_ERROR (0x887A0005) and ImportTextureFromNativeTexture SRV failures in SteamVR + ALVR by falling back to concrete linear storage formats for typeless shared textures, preventing non-device-lost runtime surface/view errors from removing the D3D11 device, and guaranteeing shader-resource binding on shared textures.'),
  @([char]0xE7FC, 'DirectX 12 Heap & RE Engine Launch Fix (#86)', 'Fixes false E_OUTOFMEMORY (0x8007000e) crashes on launch in DirectX 12 titles (such as Resident Evil Requiem) by admitting D3D12DDI_HEAP_FLAG_0041_DENY_L0_DEMOTION and falling back to tiled allocations when speculative linear shared-surface retries are unsupported.')
)
$NewsByVer['v1.3.4-beta-r6'] = @(
  @([char]0xE7F4, 'Exclusive Fullscreen Mode-Switch Fix (bc250kmd 0.7.216.1253)', 'Fixes black screen when switching to exclusive fullscreen (e.g. 1440p from 4K desktop) by clearing the mode-change black pattern on deposited flips, retrying while black is pending, and letting DWM compose incompatible DirectFlip formats/pitches (#99).'),
  @([char]0xE702, 'Salina Bluetooth EP0 & Recovery Fix (ps5btx 0.10.2.0)', 'Adds EP0 Stop/Dequeue reset, Salina xHCI + MT7961/IW620 controller recovery on command/port stalls, and D0Entry/D0Exit sleep/wake reinitialization to prevent Bluetooth Radio Code 43 (#96).'),
  @([char]0xE88E, 'Multi-USB Drive & Composite Hub Setup Fix', 'Fixes WinPE USB-NVMe / multi-drive Setup freezes and double port-cycling (usbcycle + usbwatch + stickdisk without premature VDS probing), composite &MI_ devnode resolution, and UEFI hub root-port power protection (#95).')
)
$NewsByVer['v1.3.4-beta-r5'] = @(
  @([char]0xE7E8, 'PS5 Pro Windows Boot & Low-1 GB DMA Fix', 'Generically reserves the PS5 low-1 GB DMA exclusion (16 MB-1 GB) and 8 MB MP4 region in Stage-1 UEFI handoff across Fat, Slim, and PS5 Pro so Windows boot/WinPE/32-bit DMA buffers never hang after the boot spinner, plus GOP split page-table hardening.'),
  @([char]0xE702, 'GameOS Bluetooth Sync & IW620 BT Fixes', 'Automatically transfers GameOS DualSense/headset pairings into Windows via RAM handoff (ps5-bt-sync), and fixes IW620 Bluetooth LE Privacy/Extended-Adv and Just Works link-key bugs (ps5btx 0.10.1.0).'),
  @([char]0xE7F4, 'Native 60-CU Viola GPU, Display & SteamVR Fixes', 'Loads all 8 PS5 Pro viola_*.bin microcodes from System32\drivers with Viola VBIOS PCIR fallback (bc250kmd 0.7.216.1252), fixes FLAVA3 RGB/4K FRL/100-120 Hz modes (#78, #82, #84, #89, #90), and SteamVR / Lossless Scaling D3D11 shared textures (#70, #92).')
)
$NewsByVer['v1.3.31'] = @(
  @([char]0xE7E8, 'PS5 Pro Wake/Sleep & Legacy 7.xx Stability', 'Fixes PS5 Pro FW 13.20/13.60 purple/white LED wake freeze, dynamic PCIe root-port recovery, and restores 3 GB safe VRAM default on legacy FW 5.xx-7.61 (#65, #54, #32, #36).'),
  @([char]0xE7F4, 'Generic Resolutions & 4K Boot Fix', 'Full PS5 Linux parity for EDID DTDs, DisplayID, all progressive CTA VICs, Standard & Established timings, plus fix for 4K black screen on boot and HDMI audio across mode switches (#63, #60).'),
  @([char]0xE90F, '6 GB VRAM, DX11/Vulkan CS2, VR & USB-SSD ESP Fixes', 'Rock-solid 6 GB default VRAM with coherent DX11/DX12/Vulkan budget management, UMD 40.7.216.1249 version stamping, SteamVR shared constant buffers (#61), fresh-install GPU/audio staging (#64, #45), and generic USB-SSD EFI partition creation (#69).')
)
$NewsByVer['v1.3.3'] = @(
  @([char]0xE7FC, '6 GB Default VRAM & DWM DX12 Stability', 'Default VRAM carve-out raised to 6 GB (10.33 GB GPU pool) with DWM MPO/DirectFlip fixes for flicker-free DirectX 12 & 11 gaming.'),
  @([char]0xE950, 'Memory Compression & Smart Swap', 'Real Windows Memory Compression, dynamic NVMe/USB pagefile sizing, and true CPU idle downclocking for lower temperatures and more free RAM.'),
  @([char]0xEC7A, 'Full Generic PCVR / VR Support', 'Registered x64/WoW64 Vulkan ICDs, ADL & H.264 hardware encoder, real-time VR MMCSS scheduling, and VR-aware thermal management.'),
  @([char]0xE775, 'Multi-Language UI & USB Boot Fixes', 'Full English, German, Spanish, French, and Simplified Chinese localization, plus USB SSD 0x7B first-boot and Salina Bluetooth recovery fixes.')
)
$NewsOrder = @('v1.4', 'v1.3.31', 'v1.3.3', 'v1.3.2') + $NewsOrder
function Parse-PswVer([string]$V) {
  if ($V -match '(\d+)\.(\d+)(?:\.(\d+))?(?:\.(\d+))?') {
    $a = [int]$Matches[1]; $b = [int]$Matches[2]; $c = if ($Matches[3]) { [int]$Matches[3] } else { 0 }; $d = if ($Matches[4]) { [int]$Matches[4] } else { 0 }
    if ($a -eq 1 -and $b -eq 3 -and $c -eq 31 -and $d -eq 0) { $c = 3; $d = 1 }   # historical hotfix 1.3.3.1
    return $a * 100000 + $b * 1000 + $c * 10 + $d
  }
  return 0
}
function Get-NewsQueue {
  $prev = [string](Get-Mark 'WhatsNewShown')
  if (-not $prev) {
    try {
      $vj = Get-Content "$env:ProgramData\PSWloader\version.json" -Raw -ErrorAction Stop | ConvertFrom-Json
      if ($vj.previousVersion) { $prev = [string]$vj.previousVersion }
    } catch { }
  }
  $pn = Parse-PswVer $prev
  if ($PreRelease -or -not $prev -or $pn -eq 0) { return @($Version) }
  $q = @($NewsOrder | Where-Object { $n = Parse-PswVer $_; $n -gt $pn -and $n -le (Parse-PswVer $Version) })
  if (-not $q.Count) { return @($Version) }
  return $q
}
function Get-NewsItems([string]$Ver) {
  $items = $NewsByVer[$Ver]; if (-not $items) { $items = $NewsByVer[($Ver -replace '-.*$', '')] }   # v1.12: a pre-release shows its release's news
  if (-not $items) {   # v1.11: hotfix or pre-release without own news
    $base = if ($Ver -match '^(v\d+\.\d+)') { $Matches[1] } else { $Ver }
    $items = @(, @([char]0xE946, "Updates for $base", 'Includes the latest fixes and improvements.'))
  }
  if ($items.Count -and $items[0] -isnot [array]) { $items = @(, $items) }   # @(@(a,b,c)) is flattened by PowerShell: one card
  , $items
}
# v1.15: the Dashboard's "What's new" page - the news of every release after the previous installed version (version.json),
# newest first; a pre-release has none (its release notes say what changed)
if ($NewsJson) {
  $prev = ''; try { $prev = [string](Get-Content "$env:ProgramData\PSWloader\version.json" -Raw -ErrorAction Stop | ConvertFrom-Json).previousVersion } catch { }
  $vers = @()
  if (-not $PreRelease) {
    $pn = Parse-PswVer $prev; $cn = Parse-PswVer $Version
    if ($pn -gt 0) { $vers = @($NewsOrder | Where-Object { $n = Parse-PswVer $_; $n -gt $pn -and $n -le $cn }) }
    if ($vers -notcontains $Version) { $vers = @($Version) + $vers }   # the installed release first (its hotfix card without own news)
  }
  $sections = @($vers | ForEach-Object { [ordered]@{ version = $_; items = @((Get-NewsItems $_) | ForEach-Object { [ordered]@{ title = (L $_[1]); text = (L $_[2]) } }) } })
  [ordered]@{ version = $Version; prerelease = $PreRelease; notes = $NotesUrl; sections = $sections } | ConvertTo-Json -Depth 5 -Compress
  exit 0
}
function Build-NewsXaml([string]$Ver, [string]$NextVer = '') {
  $items = $NewsByVer[$Ver]; if (-not $items) { $items = $NewsByVer[($Ver -replace '-.*$', '')] }   # v1.12: a pre-release shows its release's news
  if (-not $items) {   # v1.11: hotfix or pre-release without own news
    $base = if ($Ver -match '^(v\d+\.\d+)') { $Matches[1] } else { $Ver }
    $items = @(, @([char]0xE946, "Updates for $base", 'Includes the latest fixes and improvements.'))
  }
  $cols = if ($items.Count -eq 1) { 1 } else { 2 }
  $cards = ($items | ForEach-Object {   # v1.5: no icons - a thin PSWloader-blue bar on the left of each card
    @"
      <Border Background="#12151C" BorderBrush="#252C39" BorderThickness="1" CornerRadius="8" Margin="0,0,10,10" ClipToBounds="True">
        <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="4"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Background="#3B82F6" CornerRadius="8,0,0,8"/>
          <StackPanel Grid.Column="1" Margin="14,11,12,11" VerticalAlignment="Center">
            <TextBlock Text="$([Security.SecurityElement]::Escape($_[1]))" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F3F5F8" TextWrapping="Wrap"/>
            <TextBlock Text="$([Security.SecurityElement]::Escape($_[2]))" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12.5" Foreground="#949DAB" TextWrapping="Wrap" Margin="0,3,0,0"/>
          </StackPanel>
        </Grid>
      </Border>
"@ }) -join "`n"
  $extraBtn = if ($NextVer) {
    "`n      <Button x:Name=`"NextVer`" Style=`"{StaticResource Btn}`" Content=`"See also: $NextVer news`" Background=`"#222733`" Foreground=`"#F3F5F8`" BorderBrush=`"#333B4B`" BorderThickness=`"1`" Margin=`"10,0,0,0`"/>"
  } else { '' }
  return $open + $style + @"
  <StackPanel Grid.Row="0" Margin="34,28,24,16">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,16"><Grid Width="28" Height="28"><Border CornerRadius="14" Background="#3B86E0"/><Path Data="M9.2,8.4 L14.5,14 L9.2,19.6 M15.0,8.4 L20.3,14 L15.0,19.6" Stroke="#1E1E1E" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid><TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" FontSize="18"><Run Text="PSW" Foreground="#F3F3F3"/><Run Text="loader" Foreground="#3B86E0"/></TextBlock></StackPanel>
    <StackPanel Orientation="Horizontal" Margin="0,0,0,4">
      <TextBlock Style="{StaticResource Head}" Text="What's new in PSWloader" Margin="0"/>
      <Border Background="#182233" BorderBrush="#293E5C" BorderThickness="1" CornerRadius="6" Padding="10,2" Margin="12,4,0,0" VerticalAlignment="Center">
        <TextBlock Text="$Ver" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#88B4F7"/>
      </Border>
    </StackPanel>
    <TextBlock Style="{StaticResource Body}" Foreground="#949DAB" Text="This is what changed." Margin="0,0,12,14"/>
    <UniformGrid Columns="$cols">
$cards
    </UniformGrid>
  </StackPanel>
"@ + $footer.Replace('BUTTONS', @"
<Button x:Name="Close" Style="{StaticResource PrimBtn}" Content="Close" Background="#3B82F6" Foreground="#FFFFFF" BorderBrush="#4E92F9" BorderThickness="1" IsDefault="True" IsCancel="True" MinWidth="108"/>
      <Button x:Name="Notes" Style="{StaticResource Btn}" Content="Release notes" Background="#222733" Foreground="#F3F5F8" BorderBrush="#333B4B" BorderThickness="1" Margin="10,0,0,0"/>$extraBtn
"@)
}
$newsXaml = Build-NewsXaml $Version ''

function New-Root([string]$Xaml) {
  $r = [Windows.Markup.XamlReader]::Parse($Xaml)
  Translate-PswTree $r
  $r
}

# v1.16: Fullscreen First-Boot Language Picker (shown before Welcome when no language has been selected yet)
function Show-PswLangPicker([string]$PreviewPath = '') {
  $bc = New-Object System.Windows.Media.BrushConverter
  $win = New-Object System.Windows.Window
  $win.Title = 'PSWloader'
  $win.WindowStyle = 'None'; $win.ResizeMode = 'NoResize'
  $win.WindowState = $(if ($PreviewPath) { 'Normal' } else { 'Maximized' })
  if ($PreviewPath) { $win.Width = 1280; $win.Height = 720 }
  $win.Topmost = $true; $win.ShowInTaskbar = $false
  $win.Background = $bc.ConvertFromString('#111317')

  $xaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
      TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Background>
    <RadialGradientBrush Center="0.5,0.32" GradientOrigin="0.5,0.28" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#19202C" Offset="0"/>
      <GradientStop Color="#111317" Offset="0.65"/>
      <GradientStop Color="#0D0F13" Offset="1"/>
    </RadialGradientBrush>
  </Grid.Background>
  <Grid.Resources>
    <Style x:Key="ContinueBtn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="15.5"/>
      <Setter Property="Height" Value="46"/><Setter Property="MinWidth" Value="216"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="32,0"/>
      <Setter Property="Background" Value="#3B82F6"/><Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="BorderBrush" Value="#4E92F9"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="10" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#4B8FF7"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="#2E6FD8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Grid.Resources>
  <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center" Width="1080">
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,26">
      <Grid Width="44" Height="44">
        <Border CornerRadius="11" Background="#3B82F6"/>
        <Path Data="M14.4,13.2 L22.8,22 L14.4,30.8 M23.5,13.2 L31.9,22 L23.5,30.8" Stroke="#FFFFFF" StrokeThickness="3.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
      </Grid>
      <TextBlock Margin="14,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="Bold" FontSize="32">
        <Run Text="PSW" Foreground="#F3F5F8"/><Run Text="loader" Foreground="#3B82F6"/>
      </TextBlock>
    </StackPanel>
    <TextBlock x:Name="TitleTxt" Text="Choose your language" HorizontalAlignment="Center" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="29" Foreground="#F3F5F8" Margin="0,0,0,8"/>
    <TextBlock Text="Select language  &#x00B7;  Sprache w&#x00E4;hlen  &#x00B7;  Elige tu idioma  &#x00B7;  Choisissez votre langue  &#x00B7;  Escolhe o teu idioma  &#x00B7;  &#x9009;&#x62E9;&#x8BED;&#x8A00;" HorizontalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14.5" Foreground="#949DAB" Margin="0,0,0,36"/>
    <UniformGrid x:Name="CardGrid" Columns="6" HorizontalAlignment="Center" Width="1060"/>
    <StackPanel HorizontalAlignment="Center" Margin="0,38,0,0">
      <Button x:Name="ContinueBtn" Style="{StaticResource ContinueBtn}" Content="Continue" IsDefault="True"/>
      <TextBlock x:Name="HintTxt" Text="You can change the language anytime in PSWloader Dashboard &#x203A; Tools." HorizontalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="12.5" Foreground="#7E8796" Margin="0,14,0,0"/>
      <TextBlock x:Name="KeyHintTxt" Text="&#x2190; / &#x2192;  &#x00B7;  Enter" HorizontalAlignment="Center" FontFamily="Segoe UI" FontSize="11.5" Foreground="#646C7A" Margin="0,6,0,0"/>
    </StackPanel>
  </StackPanel>
</Grid>
'@
  $root = [Windows.Markup.XamlReader]::Parse($xaml)
  $grid = $root.FindName('CardGrid')
  $titleTxt = $root.FindName('TitleTxt')
  $hintTxt = $root.FindName('HintTxt')
  $contBtn = $root.FindName('ContinueBtn')

  $script:PickedLang = if ($Lang) { $Lang } else { Get-PswLangCode }
  $script:PickerDone = $false
  $cards = @{}
  $cardTpl = [Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button"><Border x:Name="B" CornerRadius="14" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="14,22,14,18"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#212836"/><Setter TargetName="B" Property="BorderBrush" Value="#4E92F9"/></Trigger></ControlTemplate.Triggers></ControlTemplate>')

  $langs = @(
    @('en',    'English', 'EN'),
    @('de',    'Deutsch', 'DE'),
    @('es',    ('Espa' + [char]0x00F1 + 'ol'), 'ES'),
    @('fr',    ('Fran' + [char]0x00E7 + 'ais'), 'FR'),
    @('pt',    ('Portugu' + [char]0x00EA + 's'), 'PT'),
    @('zh-CN', ([string][char]0x7B80 + [char]0x4F53 + [char]0x4E2D + [char]0x6587), 'ZH')
  )

  $updateSelection = {
    param([string]$Sel)
    $script:PickedLang = $Sel
    Initialize-PswLang $Sel
    $titleTxt.Text = L 'Choose your language'
    $contBtn.Content = L 'Continue'
    $hintTxt.Text = L 'You can change the language anytime in PSWloader Dashboard > Tools.'
    foreach ($k in $cards.Keys) {
      $b = $cards[$k]
      $isSel = ($k -eq $Sel)
      $b.Background = $bc.ConvertFromString($(if ($isSel) { '#1D2B42' } else { '#181C24' }))
      $b.BorderBrush = $bc.ConvertFromString($(if ($isSel) { '#3B82F6' } else { '#262D3B' }))
      $b.BorderThickness = $(if ($isSel) { '2' } else { '1' })
    }
  }

  foreach ($item in $langs) {
    $code = $item[0]; $native = $item[1]; $badge = $item[2]
    $btn = New-Object System.Windows.Controls.Button
    $btn.Template = $cardTpl; $btn.Margin = '8,0,8,0'; $btn.Cursor = [System.Windows.Input.Cursors]::Hand; $btn.Tag = $code
    $sp = New-Object System.Windows.Controls.StackPanel; $sp.HorizontalAlignment = 'Center'
    $fl = New-PswFlagElement $code 84 54
    $fl.HorizontalAlignment = 'Center'; $fl.Margin = '0,0,0,14'
    $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = $native; $t1.FontFamily = 'Segoe UI Semibold'; $t1.FontSize = 15.5
    $t1.Foreground = $bc.ConvertFromString('#F5F5F2'); $t1.HorizontalAlignment = 'Center'
    $t2 = New-Object System.Windows.Controls.TextBlock; $t2.Text = $badge; $t2.FontFamily = 'Segoe UI'; $t2.FontSize = 11.5
    $t2.Foreground = $bc.ConvertFromString('#8B929E'); $t2.HorizontalAlignment = 'Center'; $t2.Margin = '0,4,0,0'
    [void]$sp.Children.Add($fl); [void]$sp.Children.Add($t1); [void]$sp.Children.Add($t2)
    $btn.Content = $sp
    $btn.Add_Click({ param($s, $e) & $updateSelection ([string]$s.Tag) })
    $btn.Add_MouseDoubleClick({ param($s, $e) & $updateSelection ([string]$s.Tag); $script:PickerDone = $true; $win.Close() })
    $cards[$code] = $btn
    [void]$grid.Children.Add($btn)
  }

  & $updateSelection $script:PickedLang
  $contBtn.Add_Click({ $script:PickerDone = $true; $win.Close() })
  $win.Content = $root

  if ($PreviewPath) {
    $root.Width = 1280; $root.Height = 720
    $root.Measure([System.Windows.Size]::new(1280, 720))
    $root.Arrange([System.Windows.Rect]::new(0, 0, 1280, 720))
    $root.UpdateLayout()
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap 1280, 720, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($root)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Open($PreviewPath, 'Create'); $enc.Save($fs); $fs.Close()
    return $script:PickedLang
  }

  $win.Add_Closing({ param($s, $e) if (-not $script:PickerDone) { $e.Cancel = $true } })
  $win.Add_PreviewKeyDown({
    param($s, $e)
    $k = $e.Key
    if ($k -eq 'Escape' -or $k -eq 'F4') { $e.Handled = $true; return }
    $curIdx = 0
    for ($li = 0; $li -lt $langs.Count; $li++) { if ($langs[$li][0] -eq $script:PickedLang) { $curIdx = $li; break } }
    if ($k -eq 'Left' -or $k -eq 'Up') {
      & $updateSelection $langs[(($curIdx + $langs.Count - 1) % $langs.Count)][0]; $e.Handled = $true
    } elseif ($k -eq 'Right' -or $k -eq 'Down') {
      & $updateSelection $langs[(($curIdx + 1) % $langs.Count)][0]; $e.Handled = $true
    } elseif ($k -ge 'D1' -and $k -le 'D6') {
      & $updateSelection $langs[([int]$k - [int][System.Windows.Input.Key]::D1)][0]; $e.Handled = $true
    } elseif ($k -ge 'NumPad1' -and $k -le 'NumPad6') {
      & $updateSelection $langs[([int]$k - [int][System.Windows.Input.Key]::NumPad1)][0]; $e.Handled = $true
    } elseif ($k -eq 'Return' -or $k -eq 'Space') {
      $script:PickerDone = $true; $win.Close(); $e.Handled = $true
    }
  })
  $win.Add_Deactivated({ if (-not $script:PickerDone) { try { $this.Topmost = $true; Focus-PswWindow $this $contBtn } catch { } } })
  $win.Add_ContentRendered({ Focus-PswWindow $this $contBtn })
  [void]$win.ShowDialog()
  Set-PswLangCode $script:PickedLang
  Initialize-PswLang $script:PickedLang
  return $script:PickedLang
}
function Show-Root($Root) {
  $script:PswNextRequested = $false
  $w = New-Object System.Windows.Window
  $w.Title = 'PSWloader'; $w.Content = $Root; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'NoResize'
  $w.WindowStartupLocation = 'CenterScreen'; $w.Topmost = $true; $w.ShowInTaskbar = $true
  $Root.FindName('Close').Add_Click({ [System.Windows.Window]::GetWindow($this).Close() })
  $c = $Root.FindName('Coffee'); if ($c) { $c.Add_Click({ Start-Process $Url }) }   # v1.7: the window stays - only Close ends it
  $n = $Root.FindName('Notes'); if ($n) { $n.Add_Click({ Start-Process $NotesUrl }) }
  $nv = $Root.FindName('NextVer'); if ($nv) { $nv.Add_Click({ $script:PswNextRequested = $true; [System.Windows.Window]::GetWindow($this).Close() }) }
  Set-PswDarkTitle $w
  $w.Add_ContentRendered({
    try {
      $def = $Root.FindName('Close'); if (-not $def) { $def = $Root.FindName('Coffee') }
      if ($def) { [void][System.Windows.Input.Keyboard]::Focus($def) }
    } catch { }
  })
  [void]$w.ShowDialog()
  return $script:PswNextRequested
}
function Show-NewsSequence {
  $q = @(Get-NewsQueue)
  for ($i = 0; $i -lt $q.Count; $i++) {
    $nextVer = if ($i + 1 -lt $q.Count) { $q[$i + 1] } else { '' }
    $goNext = Show-Root (New-Root (Build-NewsXaml $q[$i] $nextVer))
    if (-not $goNext) { break }
  }
}
function Get-WelcomeRoot {
  $r = New-Root $welcomeXaml
  $qr = New-Object System.Windows.Media.Imaging.BitmapImage
  $qr.BeginInit(); $qr.StreamSource = New-Object IO.MemoryStream (, [Convert]::FromBase64String($qrPng)); $qr.CacheOption = 'OnLoad'; $qr.EndInit(); $qr.Freeze()
  $r.FindName('Qr').Source = $qr
  $r.FindName('Smile').Text = ' ' + [char]::ConvertFromUtf32(0x1F60A)
  $r
}

if ($Preview) {   # layout check only: render the page into a PNG (2x for a sharp check)
  if ($Page -eq 'LangPicker') { [void](Show-PswLangPicker $Preview); "preview LangPicker $Preview 1280x720"; exit 0 }
  $root = if ($Page -eq 'Welcome') { Get-WelcomeRoot } else { New-Root $newsXaml }
  $root.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
  $root.Arrange([System.Windows.Rect]::new($root.DesiredSize)); $root.UpdateLayout()
  $s = 2.0; $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]($root.ActualWidth * $s), [int]($root.ActualHeight * $s), 96 * $s, 96 * $s, [System.Windows.Media.PixelFormats]::Pbgra32)
  $bmp.Render($root); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
  $fs = [IO.File]::Create($Preview); $enc.Save($fs); $fs.Close(); "preview $Page $Preview $([int]$root.ActualWidth)x$([int]$root.ActualHeight)"; exit 0
}

# >>> psw-ui v1.4 (PSWloader v1.4) - cohesive modern PSWloader dialog & window chrome (with live Classic-Design support inside PSWDashboard).
# Source: installer/engine/psw-ui.ps1, copied between these markers into the scripts that show windows
# (tools/psw-display.ps1, tools/psw-uefi-bootmanager.ps1, installer/updater/PSWUpdateCheck.ps1, installer/dashboard/PSWDashboard.ps1,
# installer/engine/psw-welcome.ps1) by tools/sync-psw-ui.py.
#   Show-PswDialog -Bar -Head -Text -One [-Two] [-Three] [-Stay @{ 1 = { ... } }]  -> 1, 2 or 3 (closing the window = the last button)
#   Show-PswChoice -Bar -Head -Text -Items -Selected -One -Two -> index of the chosen item, -1 = second button / closed
#   -Preview <png> on both: render instead of showing
# Software rendering on all PSWloader WPF windows - independent of GPU driver state (cold start, recovery, or WinPE/safe fallback).
try { Add-Type -AssemblyName PresentationCore; [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly } catch { }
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
    $Window.Add_MouseLeftButtonDown({ try { $script:PswMoving = $true; $this.DragMove() } catch { } finally { $script:PswMoving = $false } })   # v1.7.2: timers skip their drawing while the window is dragged
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
    $v = 1; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)            # dark frame
    $v = 2; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)            # Windows 11: rounded corners (with its shadow)
    $v = 0x002C2C2C; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 34, [ref]$v, 4)   # Windows 11: subtle neutral border (#2C2C2C)
  } catch { }
  $Window.Add_ContentRendered({
    try { $h = (New-Object System.Windows.Interop.WindowInteropHelper $this).Handle
          [PswDwm.Native]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [PswDwm.Native]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
          [void][PswDwm.Native]::ShowWindow($h, 9); [void][PswDwm.Native]::SetForegroundWindow($h); [void][PswDwm.Native]::BringWindowToTop($h) } catch { }
    $this.Activate() | Out-Null })
}
function New-PswUiRoot([string]$Head, [string]$Text, [string[]]$Buttons, [string]$Middle = '') {
  Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
  $e = { param($t) [Security.SecurityElement]::Escape($t) -replace "`n", '&#x0a;' }
  $isClassic = [bool](Get-Variable ClassicDesign -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
  $uVar = Get-Variable u -Scope Script -ValueOnly -ErrorAction SilentlyContinue
  $inModal = [bool]($uVar -and $uVar.ModalOverlay -and $uVar.ModalHost)
  $bgMain  = if ($isClassic) { '#1B1B1B' } else { '#1E1E1E' }
  $bgFoot  = if ($isClassic) { '#151515' } else { '#171717' }
  $edFoot  = if ($isClassic) { '#2C2C2C' } else { '#2A2A2A' }
  $acc     = if ($isClassic) { '#3A86E0' } else { '#3B86E0' }
  $accEd   = if ($isClassic) { '#3A86E0' } else { '#3B86E0' }
  $secBg   = if ($isClassic) { '#262626' } else { '#2B2B2B' }
  $secEd   = if ($isClassic) { '#454545' } else { '#3A3A3A' }
  $fgHead  = if ($isClassic) { '#F2F2F0' } else { '#F3F3F3' }
  $fgBody  = if ($isClassic) { '#DADAD5' } else { '#C6C6C6' }
  $b = ''; for ($i = 0; $i -lt $Buttons.Count; $i++) {
    $style = if ($i -eq 0) { "Style=""{StaticResource PrimBtn}"" Background=""$acc"" Foreground=""#FFFFFF"" BorderBrush=""$accEd"" IsDefault=""True""" } else { "Style=""{StaticResource Btn}"" Background=""$secBg"" Foreground=""$fgHead"" BorderBrush=""$secEd"" Margin=""10,0,0,0"" MinWidth=""108""" }
    if ($i -eq $Buttons.Count - 1 -and $Buttons.Count -gt 1) { $style += ' IsCancel="True"' }
    $b += "<Button x:Name=""B$($i + 1)"" Content=""$(& $e $Buttons[$i])"" BorderThickness=""1"" $style/>"
  }
  $wAttr = if ($inModal) { 'Width="600"' } else { 'Width="760"' }
  [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="$bgMain" $wAttr TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Height" Value="38"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="20,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="6" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$(if ($isClassic) { '#303030' } else { '#333333' })"/><Setter TargetName="B" Property="BorderBrush" Value="$(if ($isClassic) { '#565656' } else { '#444444' })"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.82"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="$fgHead"/></Trigger>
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
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$(if ($isClassic) { '#4893EA' } else { '#4D94E8' })"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="$(if ($isClassic) { '#2E74CA' } else { '#2F75CC' })"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#FFFFFF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="FontFamily" Value="Segoe UI, Microsoft YaHei UI"/><Setter Property="FontSize" Value="14"/><Setter Property="Margin" Value="0,5,0,5"/>
      <Setter Property="Foreground" Value="$fgHead"/><Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Padding" Value="10,0,0,0"/>
    </Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Grid.Row="0" Margin="34,28,34,26">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,16"><Grid Width="28" Height="28"><Border CornerRadius="14" Background="$acc"/><Path Data="M9.2,8.4 L14.5,14 L9.2,19.6 M15.0,8.4 L20.3,14 L15.0,19.6" Stroke="$bgMain" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid><TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" FontSize="18"><Run Text="PSW" Foreground="$fgHead"/><Run Text="loader" Foreground="$acc"/></TextBlock></StackPanel>
    <TextBlock Text="$(& $e $Head)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="22" Foreground="$fgHead" Margin="0,0,0,12" TextWrapping="Wrap"/>
    <TextBlock Text="$(& $e $Text)" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" LineHeight="21" Foreground="$fgBody" TextWrapping="Wrap"/>
    $Middle
  </StackPanel>
  <Border Grid.Row="1" Background="$bgFoot" BorderBrush="$edFoot" BorderThickness="0,1,0,0" Padding="34,16,34,18">
    <StackPanel Orientation="Horizontal">$b</StackPanel>
  </Border>
</Grid>
"@)
}
function Show-PswUiRoot($Root, [string]$Bar, [string]$Preview) {
  if ($Preview) {
    $Root.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity)); $Root.Arrange([System.Windows.Rect]::new($Root.DesiredSize)); $Root.UpdateLayout()
    $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]($Root.ActualWidth * 2), [int]($Root.ActualHeight * 2), 192, 192, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($Root); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($Preview); $enc.Save($fs); $fs.Close(); return
  }
  $uVar = Get-Variable u -Scope Script -ValueOnly -ErrorAction SilentlyContinue
  if ($uVar -and $uVar.ModalOverlay -and $uVar.ModalHost) {
    if ($script:MainWin) {
      if (-not $script:MainWin.IsVisible) { $script:MainWin.Show() }
      if ($script:MainWin.WindowState -eq 'Minimized') { $script:MainWin.WindowState = 'Normal' }
      [void]$script:MainWin.Activate()
    }
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $prevFrame = $script:ModalFrame
    $prevChild = $uVar.ModalHost.Child
    $script:ModalFrame = $frame
    for ($i = 1; $i -le 3; $i++) { $btn = $Root.FindName("B$i"); if ($btn) { $btn.Tag = $i; $btn.Add_Click({
      $n = [int]$this.Tag
      if ($script:PswUiStay -and $script:PswUiStay.ContainsKey($n)) { try { & $script:PswUiStay[$n] } catch { } }
      else { $script:PswUiResult = $n; if ($script:ModalFrame) { $script:ModalFrame.Continue = $false } } }) } }
    $uVar.ModalHost.Child = $Root
    $uVar.ModalOverlay.Visibility = 'Visible'
    try { [System.Windows.Threading.Dispatcher]::PushFrame($frame) } finally {
      $script:ModalFrame = $prevFrame
      if ($prevChild) { $uVar.ModalHost.Child = $prevChild } else { $uVar.ModalHost.Child = $null; $uVar.ModalOverlay.Visibility = 'Collapsed' }
    }
    return
  }
  $w = New-Object System.Windows.Window
  $w.Title = $Bar; $w.Content = $Root; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'NoResize'
  $w.WindowStartupLocation = 'CenterScreen'; $w.Topmost = $true; $w.ShowInTaskbar = $true
  for ($i = 1; $i -le 3; $i++) { $btn = $Root.FindName("B$i"); if ($btn) { $btn.Tag = $i; $btn.Add_Click({
    $n = [int]$this.Tag
    if ($script:PswUiStay -and $script:PswUiStay.ContainsKey($n)) { try { & $script:PswUiStay[$n] } catch { } }
    else { $script:PswUiResult = $n; [System.Windows.Window]::GetWindow($this).Close() } }) } }
  Set-PswDarkTitle $w; [void]$w.ShowDialog()
}
function Show-PswDialog([string]$Bar, [string]$Head, [string]$Text, [string]$One, [string]$Two = '', [string]$Three = '', [string]$Preview = '', [hashtable]$Stay = @{}) {
  $lFn = Get-Command L -ErrorAction SilentlyContinue
  if ($lFn) {
    $Bar = L $Bar; $Head = L $Head; $Text = L $Text
    $One = L $One; if ($Two) { $Two = L $Two }; if ($Three) { $Three = L $Three }
  }
  $btns = @($One) + @(@($Two, $Three) | Where-Object { $_ })
  $script:PswUiResult = $btns.Count; $script:PswUiStay = $Stay
  $r = New-PswUiRoot $Head $Text $btns
  Show-PswUiRoot $r $Bar $Preview
  $script:PswUiStay = @{}
  $script:PswUiResult
}
function Show-PswChoice([string]$Bar, [string]$Head, [string]$Text, [string[]]$Items, [int]$Selected, [string]$One, [string]$Two, [string]$Preview = '') {
  $lFn = Get-Command L -ErrorAction SilentlyContinue
  if ($lFn) {
    $Bar = L $Bar; $Head = L $Head; $Text = L $Text; $One = L $One; if ($Two) { $Two = L $Two }
  }
  $isClassic = [bool](Get-Variable ClassicDesign -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
  $boxBg = if ($isClassic) { '#242424' } else { '#232323' }
  $boxEd = if ($isClassic) { '#333333' } else { '#303030' }
  $e = { param($t) [Security.SecurityElement]::Escape($t) }
  $rows = ''; for ($i = 0; $i -lt $Items.Count; $i++) { $rows += "<RadioButton x:Name=""R$i"" GroupName=""C"" Content=""$(& $e $Items[$i])""$(if ($i -eq $Selected) { ' IsChecked="True"' })/>" }
  $mid = "<Border Background=""$boxBg"" BorderBrush=""$boxEd"" BorderThickness=""1"" CornerRadius=""9"" Padding=""18,10"" Margin=""0,16,0,0""><StackPanel>$rows</StackPanel></Border>"
  $script:PswUiResult = 2; $script:PswUiStay = @{}
  $r = New-PswUiRoot $Head $Text @($One, $Two) $mid
  Show-PswUiRoot $r $Bar $Preview
  if ($script:PswUiResult -ne 1) { return -1 }
  for ($i = 0; $i -lt $Items.Count; $i++) { if ($r.FindName("R$i").IsChecked) { return $i } }
  -1
}
# <<< psw-ui

# v1.8 (the first sign-in message could report a complete installation while the GPU driver failed at the next start):
# before the welcome / What's new window, a silent health check with troubleshooting (SYSTEM task "PSWloader Fix": check,
# fix what it can - drivers again, GPU state, devices, tasks -, check again). Only when something is left, or a repair needs
# a restart, a window says so.
function Invoke-SilentRepair {
  # v1.14 (PSWloader v1.3.2): not while an update still waits for a restart (reboot cover marker) - its new drivers load then
  if (Test-Path -LiteralPath 'C:\PSWSetup\Update\reboot-pending.txt') { return }
  $dd = "$env:ProgramData\PSWloader\dashboard"; $prog = "$dd\fix-progress.txt"; $chkFile = "$dd\checks.json"
  $bootTime = try { (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch { (Get-Date).AddMinutes(-10) }
  $cf = Get-Item -LiteralPath $chkFile -ErrorAction SilentlyContinue
  if ((-not $cf -or $cf.LastWriteTime -lt $bootTime) -and (Get-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue)) {
    $c0 = Get-Date
    try { Start-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue } catch { }
    for ($ci = 0; $ci -lt 20; $ci++) {
      Start-Sleep -Seconds 1
      $cf = Get-Item -LiteralPath $chkFile -ErrorAction SilentlyContinue
      if ($cf -and $cf.LastWriteTime -gt $c0) { break }
    }
  }
  $preCh = $null; try { $preCh = Get-Content -LiteralPath $chkFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
  if ($preCh -and @(@($preCh.checks) | Where-Object { $_.state -eq 2 }).Count -eq 0) { return }
  if (-not (Get-ScheduledTask -TaskName 'PSWloader Fix' -ErrorAction SilentlyContinue)) { return }
  $t0 = Get-Date
  try { Start-ScheduledTask -TaskName 'PSWloader Fix' -ErrorAction Stop } catch { return }
  for ($k = 0; $k -lt 120; $k++) {   # at most 4 minutes
    Start-Sleep -Seconds 2
    $f = Get-Item -LiteralPath $prog -ErrorAction SilentlyContinue
    if ($f -and $f.LastWriteTime -gt $t0 -and @(Get-Content -LiteralPath $prog -ErrorAction SilentlyContinue) -contains 'DONE') { break }
  }
  $res = $null; try { $res = Get-Content "$dd\fix-result.json" -Raw | ConvertFrom-Json } catch { }
  $ch = $null; try { $ch = Get-Content "$dd\checks.json" -Raw | ConvertFrom-Json } catch { }
  $left = @(@($ch.checks) | Where-Object { $_.state -eq 2 })
  $fixed = @(@($res.actions) | Where-Object { $_.ok -and $_.name -ne 'Check' })
  $dash = "$env:ProgramFiles\PSWloader\PSWDashboard.ps1"
  # v1.15: with the Dashboard no window - Health lists what is left and shows "Restart pending" for a repair that needs one
  if (($left.Count -or ($fixed.Count -and $res.restart)) -and (Test-Path -LiteralPath $dash)) { $script:OpenHealth = $true; return }
  if ($left.Count) {
    $list = ($left | Select-Object -First 4 | ForEach-Object { "-  $($_.name): $($_.detail)" }) -join "`n"
    $r = Show-PswDialog -Bar 'PSWloader' -Head 'PSWloader found a problem' -One 'Open PSWloader Dashboard' -Two 'Close' `
           -Text "PSWloader checked this Windows after the installation and could not fix this by itself:`n`n$list`n`nThe Dashboard shows the details and creates a support zip for an issue on GitHub."
    if ($r -eq 1 -and (Test-Path $dash)) { Start-Process "$env:SystemRoot\System32\conhost.exe" -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dash`" -Page Health" }
  } elseif ($fixed.Count -and $res.restart) {
    $list = ($fixed | ForEach-Object { "-  $($_.name)" }) -join "`n"
    if ((Show-PswDialog -Bar 'PSWloader' -Head 'PSWloader repaired a driver' -One 'Restart now' -Two 'Later' `
           -Text "PSWloader checked this Windows after the installation and repaired:`n`n$list`n`nRestart Windows to finish.") -eq 1) {
      Start-Process "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r /t 5 /c "PSWloader"' -WindowStyle Hidden; exit 0 }
  }
}

function Open-Dashboard([string]$PageName) {   # v1.15: a page of the Dashboard instead of a window (HKCU OpenPage, one instance)
  $dash = "$env:ProgramFiles\PSWloader\PSWDashboard.ps1"
  if (-not (Test-Path -LiteralPath $dash)) { return $false }
  try { $k = 'HKCU:\Software\PSWloader'; if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
        Set-ItemProperty -Path $k -Name OpenPage -Value $PageName -Type String } catch { }
  Start-Process "$env:SystemRoot\System32\conhost.exe" -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dash`""
  $true
}
# each page: mark first (also if it is closed some other way), then show; the task goes when nothing is left
if ($Show) {
  if ($Page -eq 'LangPicker') { [void](Show-PswLangPicker) }
  elseif ($showWelcome) { [void](Show-Root (Get-WelcomeRoot)) }
  else { Show-NewsSequence }
  exit 0
}   # Dashboard: no marks, no task changes
Invoke-SilentRepair   # v1.8
if ($showWelcome) {
  # v1.16: on first boot (no saved language yet), show fullscreen Language Picker first so Welcome + Dashboard + future updates run in the chosen language
  if (-not (Test-PswLangChosen)) {
    [void](Show-PswLangPicker)
    $newsXaml = Build-NewsXaml $Version ''
  }
  Set-Mark 'WelcomeShown' 1
  try { New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mark) -ErrorAction SilentlyContinue | Out-Null; Set-Content -LiteralPath $mark -Value (Get-Date -Format s) -ErrorAction SilentlyContinue } catch { }
  if (-not $showNews) { Remove-WelcomeTask }
  [void](Show-Root (Get-WelcomeRoot))
}
if ($showNews) {
  Set-Mark 'WhatsNewShown' $Version
  Remove-WelcomeTask
  if ($script:OpenHealth) { [void](Open-Dashboard 'Health'); $script:OpenHealth = $false }
}
if ($script:OpenHealth) { [void](Open-Dashboard 'Health') }
