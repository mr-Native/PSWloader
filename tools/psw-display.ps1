# psw-display.ps1 v1.1 (v1.1 PSWloader v1.2: windows in the PSWloader look; v1.0 PSWloader v1.2, firmware r5.27+) - "PSWloader Display" in the Start menu: choose the screen resolution.
# Windows cannot switch the HDMI output by itself on the PS5 (the GPU driver keeps the mode the firmware started). The firmware
# starts the display in the mode set as resolution= in \PS5UEFI.CFG. This tool lists the resolutions the firmware reported for the
# connected monitor (UEFI variable Ps5DisplayInfo), writes the choice into \PS5UEFI.CFG on the ESP the firmware reads its
# settings from, and restarts Windows (the restart goes through PSWloader and starts the new mode).
#   -List           print the state, change nothing
#   -Set <value>    auto | 1920x1080@60 | ... (one of $Choices), no dialog, no restart
# Started by the Start-menu shortcut (runs as administrator: firmware variables and the ESP need it).
param([switch]$List, [string]$Set, [string]$Preview = '')
$ErrorActionPreference = 'Stop'
$Title = 'PSWloader Display'
$Choices = @('auto', '1920x1080@60', '1920x1080@120', '2560x1440@60', '2560x1440@120', '3440x1440@60', '3440x1440@100', '3840x2160@60', '1280x720@144', '1366x768@60')   # = ps5_set_res (ps5-settings.h v1.10/#172)
$Guid = '{5efc5ae0-b753-4f7a-a662-e34d15a6d8e5}'   # PS5_POWER_PRESET_GUID

# Reading UEFI variables (SeSystemEnvironmentPrivilege) and mounting the ESP require elevation.
# Auto-relaunch elevated when invoked interactively without Admin rights so users never see a false "firmware too old" error.
if (-not $Preview) {
  $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if (-not $isAdmin) {
    if ($List -or $Set) { Write-Error 'Administrator privileges are required to read UEFI display info or write PS5UEFI.CFG.'; exit 5 }
    try {
      Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
      exit 0
    } catch { exit 5 }
  }
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PswFw {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
  static extern uint GetFirmwareEnvironmentVariableExW(string name, string guid, byte[] buf, uint size, out uint attr);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr h, uint access, out IntPtr tok);
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValueW(string sys, string name, out long luid);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr tok, bool all, ref TP np, int len, IntPtr prev, IntPtr rl);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [StructLayout(LayoutKind.Sequential, Pack = 4)] struct TP { public int Count; public long Luid; public int Attr; }
  public static void Privilege() {
    IntPtr t; long l; TP p;
    if (!OpenProcessToken(GetCurrentProcess(), 0x28, out t) || !LookupPrivilegeValueW(null, "SeSystemEnvironmentPrivilege", out l)) return;
    p.Count = 1; p.Luid = l; p.Attr = 2; AdjustTokenPrivileges(t, false, ref p, 0, IntPtr.Zero, IntPtr.Zero);
  }
  public static byte[] Read(string name, string guid) {
    byte[] b = new byte[256]; uint a; uint n = GetFirmwareEnvironmentVariableExW(name, guid, b, (uint)b.Length, out a);
    if (n == 0) return null; Array.Resize(ref b, (int)n); return b;
  }
}
'@

function Get-DisplayInfo {
  [PswFw]::Privilege()
  $b = [PswFw]::Read('Ps5DisplayInfo', $Guid)
  if (-not $b -or $b.Length -lt 40 -or [BitConverter]::ToUInt32($b, 0) -ne 1) { return $null }
  [pscustomobject]@{ Mask = [BitConverter]::ToUInt32($b, 4); Current = [BitConverter]::ToUInt32($b, 8)
                     Requested = [BitConverter]::ToUInt32($b, 12); Result = [BitConverter]::ToUInt32($b, 16)
                     ConfigEsp = ([guid][byte[]]$b[24..39]) }
}

# CRC-32 (IEEE), the same as the firmware's gBS->CalculateCrc32 over the bytes before the crc32= line
function Get-Crc32([byte[]]$Data, [int]$Count) {
  $c = [uint32]::MaxValue
  for ($i = 0; $i -lt $Count; $i++) {
    $c = $c -bxor $Data[$i]
    for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = ($c -shr 1) -bxor [uint32]3988292384 } else { $c = $c -shr 1 } }
  }
  (-bnot $c) -band [uint32]::MaxValue
}

# returns the root path of the ESP that holds the settings (temporary drive letter if needed) and a cleanup block
function Open-ConfigEsp($Info) {
  $p = $null
  if ($Info -and $Info.ConfigEsp -ne [guid]::Empty) { $p = Get-Partition | Where-Object { $_.Guid -eq "{$($Info.ConfigEsp)}" } | Select-Object -First 1 }
  if (-not $p) { $p = Get-Partition | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -and $_.IsSystem } | Select-Object -First 1 }
  if (-not $p) { throw 'No EFI system partition found.' }
  $letter = $p.DriveLetter; $added = $false
  if (-not $letter -or $letter -eq [char]0) {
    $free = [char[]](90..68) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -First 1
    if (-not $free) { throw 'No free drive letter for the EFI system partition.' }
    $p | Add-PartitionAccessPath -AccessPath "$($free):\"; $letter = $free; $added = $true
  }
  [pscustomobject]@{ Root = "$($letter):\"; Close = { if ($added) { $p | Remove-PartitionAccessPath -AccessPath "$($letter):\" -ErrorAction SilentlyContinue } }.GetNewClosure() }
}

function Set-Resolution($Root, [int]$Choice) {
  $cfg = Join-Path $Root 'PS5UEFI.CFG'
  $lines = if (Test-Path -LiteralPath $cfg) { [IO.File]::ReadAllText($cfg, [Text.Encoding]::ASCII) -split "`r?`n" } else { @('# PSWloader settings v1') }
  $keep = @($lines | Where-Object { $_ -ne '' -and $_ -notmatch '^(resolution|crc32)=' })
  if ($Choice -gt 0) { $keep += "resolution=$($Choices[$Choice])" }
  $body = [Text.Encoding]::ASCII.GetBytes((($keep -join "`r`n") + "`r`n"))
  $crc = '{0:X8}' -f (Get-Crc32 $body $body.Length)
  $all = [Text.Encoding]::ASCII.GetBytes((($keep -join "`r`n") + "`r`ncrc32=$crc`r`n"))
  $new = Join-Path $Root 'PS5UEFI.NEW'; $bak = Join-Path $Root 'PS5UEFI.BAK'
  [IO.File]::WriteAllBytes($new, $all)
  $back = [IO.File]::ReadAllBytes($new)
  if ($back.Length -ne $all.Length -or (Compare-Object $back $all -SyncWindow 0)) { throw 'The settings file could not be written correctly.' }
  if (Test-Path -LiteralPath $cfg) { Copy-Item -LiteralPath $cfg $bak -Force; Remove-Item -LiteralPath $cfg -Force }
  Rename-Item -LiteralPath $new 'PS5UEFI.CFG'
}

function Get-ChoiceText([int]$c) { if ($c -eq 0) { 'Automatic (native resolution of the monitor)' } else { $Choices[$c] -replace 'x', ' x ' -replace '@', ' at ' -replace '$', ' Hz' } }

function Get-LiveModeText {
  try {
    $vc = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
          Where-Object { $_.CurrentHorizontalResolution -gt 0 -and $_.CurrentVerticalResolution -gt 0 } |
          Select-Object -First 1
    if ($vc) {
      $hz = if ($vc.CurrentRefreshRate -gt 0) { " at $($vc.CurrentRefreshRate) Hz" } else { '' }
      return "$($vc.CurrentHorizontalResolution) x $($vc.CurrentVerticalResolution)$hz"
    }
  } catch { }
  return $null
}

$info = Get-DisplayInfo
if ($List) {
  if (-not $info) { 'Ps5DisplayInfo not found: PSWloader firmware r5.27 or newer is needed.'; exit 2 }
  $live = Get-LiveModeText
  if ($live) { "live:      $live" }
  "boot:      $(if ($info.Current) { $Choices[$info.Current] } else { 'other' })"
  "requested: $($Choices[[Math]::Min($info.Requested, 8)]) (result $(@('automatic', 'applied', 'not offered by the monitor')[[Math]::Min($info.Result, 2)]))"
  "offered:   $((1..8 | Where-Object { $info.Mask -band (1 -shl $_) } | ForEach-Object { $Choices[$_] }) -join ', ')"
  "settings:  ESP partition $($info.ConfigEsp)"
  exit 0
}
if ($Set) {
  $c = [array]::IndexOf($Choices, $Set); if ($c -lt 0) { "unknown resolution '$Set' (one of: $($Choices -join ', '))"; exit 2 }
  $esp = Open-ConfigEsp $info
  try { Set-Resolution $esp.Root $c } finally { & $esp.Close }
  "resolution=$Set written to PS5UEFI.CFG; takes effect at the next start"; exit 0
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
      $b.Add_MouseEnter({ $this.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($(if ($this.Tag -eq 'close') { '#C42B1C' } else { '#282B33' })) })
      $b.Add_MouseLeave({ $this.Background = [System.Windows.Media.Brushes]::Transparent })
      $b.Add_MouseLeftButtonDown({ $_.Handled = $true })
      $b.Add_MouseLeftButtonUp({ $pw = [System.Windows.Window]::GetWindow($this); if ($this.Tag -eq 'min') { $pw.WindowState = 'Minimized' } else { $pw.Close() } })
      [void]$bar.Children.Add($b) }
    [void]$g.Children.Add($bar); $Window.Content = $g
    $Window.Add_MouseLeftButtonDown({ try { $script:PswMoving = $true; $this.DragMove() } catch { } finally { $script:PswMoving = $false } })   # v1.7.2: timers skip their drawing while the window is dragged
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
    $v = 1; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)            # dark frame
    $v = 2; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)            # Windows 11: rounded corners (with its shadow)
    $v = 0x00352E2B; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 34, [ref]$v, 4)   # Windows 11: subtle graphite border (#2B2E35)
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
  $bgMain  = if ($isClassic) { '#1B1B1B' } else { '#1A1C20' }
  $bgFoot  = if ($isClassic) { '#151515' } else { '#141518' }
  $edFoot  = if ($isClassic) { '#2C2C2C' } else { '#282B33' }
  $acc     = if ($isClassic) { '#3A86E0' } else { '#3478D6' }
  $accEd   = if ($isClassic) { '#3A86E0' } else { '#3C82E2' }
  $secBg   = if ($isClassic) { '#262626' } else { '#272A31' }
  $secEd   = if ($isClassic) { '#454545' } else { '#343842' }
  $fgHead  = if ($isClassic) { '#F2F2F0' } else { '#F2F4F7' }
  $fgBody  = if ($isClassic) { '#DADAD5' } else { '#B4BAC5' }
  $b = ''; for ($i = 0; $i -lt $Buttons.Count; $i++) {
    $style = if ($i -eq 0) { "Style=""{StaticResource PrimBtn}"" Background=""$acc"" Foreground=""#FFFFFF"" BorderBrush=""$accEd"" IsDefault=""True""" } else { "Style=""{StaticResource Btn}"" Background=""$secBg"" Foreground=""$fgHead"" BorderBrush=""$secEd"" Margin=""10,0,0,0"" MinWidth=""108""" }
    if ($i -eq $Buttons.Count - 1 -and $Buttons.Count -gt 1) { $style += ' IsCancel="True"' }
    $b += "<Button x:Name=""B$($i + 1)"" Content=""$(& $e $Buttons[$i])"" BorderThickness=""1"" $style/>"
  }
  $wAttr = if ($inModal) { 'Width="580"' } else { 'Width="740"' }
  [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="$bgMain" $wAttr TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="Grayscale" UseLayoutRounding="True" SnapsToDevicePixels="True">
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
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$(if ($isClassic) { '#303030' } else { '#30343D' })"/><Setter TargetName="B" Property="BorderBrush" Value="$(if ($isClassic) { '#565656' } else { '#424754' })"/></Trigger>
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
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$(if ($isClassic) { '#4893EA' } else { '#4286E4' })"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="$(if ($isClassic) { '#2E74CA' } else { '#2A66BA' })"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#74ADF0"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="FontFamily" Value="Segoe UI, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13.5"/><Setter Property="Margin" Value="0,5,0,5"/>
      <Setter Property="Foreground" Value="$fgHead"/><Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Padding" Value="10,0,0,0"/>
    </Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Grid.Row="0" Margin="30,26,30,24">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,16"><Grid Width="28" Height="28"><Border CornerRadius="14" Background="$acc"/><Path Data="M9.2,8.4 L14.5,14 L9.2,19.6 M15.0,8.4 L20.3,14 L15.0,19.6" Stroke="$bgMain" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid><TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" FontSize="18"><Run Text="PSW" Foreground="$fgHead"/><Run Text="loader" Foreground="$acc"/></TextBlock></StackPanel>
    <TextBlock Text="$(& $e $Head)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="20" Foreground="$fgHead" Margin="0,0,0,10" TextWrapping="Wrap"/>
    <TextBlock Text="$(& $e $Text)" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="13.5" LineHeight="20" Foreground="$fgBody" TextWrapping="Wrap"/>
    $Middle
  </StackPanel>
  <Border Grid.Row="1" Background="$bgFoot" BorderBrush="$edFoot" BorderThickness="0,1,0,0" Padding="30,14,30,16">
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">$b</StackPanel>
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
  $boxBg = if ($isClassic) { '#242424' } else { '#16181C' }
  $boxEd = if ($isClassic) { '#333333' } else { '#252830' }
  $e = { param($t) [Security.SecurityElement]::Escape($t) }
  $rows = ''; for ($i = 0; $i -lt $Items.Count; $i++) { $rows += "<RadioButton x:Name=""R$i"" GroupName=""C"" Content=""$(& $e $Items[$i])""$(if ($i -eq $Selected) { ' IsChecked="True"' })/>" }
  $mid = "<Border Background=""$boxBg"" BorderBrush=""$boxEd"" BorderThickness=""1"" CornerRadius=""6"" Padding=""16,10"" Margin=""0,16,0,0""><StackPanel>$rows</StackPanel></Border>"
  $script:PswUiResult = 2; $script:PswUiStay = @{}
  $r = New-PswUiRoot $Head $Text @($One, $Two) $mid
  Show-PswUiRoot $r $Bar $Preview
  if ($script:PswUiResult -ne 1) { return -1 }
  for ($i = 0; $i -lt $Items.Count; $i++) { if ($r.FindName("R$i").IsChecked) { return $i } }
  -1
}
# <<< psw-ui

# v1.1 (PSWloader v1.2): windows in the PSWloader look
if (-not $info) {
  [void](Show-PswDialog -Bar $Title -Head 'Resolutions not available' -One 'Close' -Preview $Preview `
    -Text "The firmware did not report the resolutions of the monitor.`n`nThis needs PSWloader firmware r5.27 or newer. Run the updater and restart.")
  exit 1
}
$items = @(0) + @(1..8 | Where-Object { $info.Mask -band (1 -shl $_) })
$sel = [array]::IndexOf($items, [int]$info.Requested); if ($sel -lt 0) { $sel = 0 }
$bootNow = if ($info.Current) { Get-ChoiceText $info.Current } else { 'a mode not in this list' }
$liveNow = Get-LiveModeText
$now = if ($liveNow) { "$liveNow (UEFI boot mode: $bootNow)" } else { $bootNow }
$text = "Now: $now." + $(if ($info.Result -eq 2) { " The saved resolution $(Get-ChoiceText $info.Requested) is not offered by this monitor." } else { '' }) +
        "`nChoose the UEFI boot resolution PSWloader starts with (Windows restarts to apply it). You can also switch resolutions and refresh rates live in Windows Settings -> System -> Display."
$pick = Show-PswChoice -Bar $Title -Head 'Choose the resolution' -Text $text -Items @($items | ForEach-Object { Get-ChoiceText $_ }) -Selected $sel `
          -One 'Apply and restart' -Two 'Cancel' -Preview $Preview
if ($Preview -or $pick -lt 0) { exit 0 }
$choice = [int]$items[$pick]
try { $esp = Open-ConfigEsp $info; try { Set-Resolution $esp.Root $choice } finally { & $esp.Close } }
catch { [void](Show-PswDialog -Bar $Title -Head 'The resolution was not saved' -One 'Close' -Text "The resolution could not be saved:`n$($_.Exception.Message)"); exit 1 }
$a = Show-PswDialog -Bar $Title -Head "$(Get-ChoiceText $choice) is saved" -One 'Restart now' -Two 'Later' `
  -Text "Windows restarts now so that PSWloader starts the new mode.`n`nOpen programs are closed - save your work first."
if ($a -eq 1) { & shutdown.exe /r /t 0 }
