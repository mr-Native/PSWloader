# PSWDashboard.ps1 v1.9.6 (PSWloader v1.3.2: pause 1 s live graph/PerformanceCounter polling and 5 s WMI background polling while hidden in the tray or minimized, running only a 5 min background health check at BelowNormal priority so gameplay never stutters; v1.9.3 (PSWloader v1.3.2 r4): the 40-unit switch reads the GPU driver's settings store (StateV2) instead of Parameters; v1.9.2 (PSWloader v1.3.2): one "Start update" button (the card after the download only informs); "What's new" is a page of the Dashboard (Tools and the update result open it; a release opens it after its update, a pre-release has none); Power & Fan - with all 40 GPU units on, Efficiency (36 units) asks for a restart, the switch only works in Performance; v1.9 (PSWloader v1.3.2): updates in the window - "Check for updates", "Download update" with the download progress, "Start the update now?", the full-screen update screen and the result after the restart, no administrator prompt (SYSTEM task "PSWloader Update"); the update check and PSWUpdater.exe open this page; system events through a C# bridge (they crashed the Dashboard at random), tray errors logged; v1.8.8: Power & Fan - compact switch "All 40 GPU units" (experimental) in the Performance preset, off by default, base PS5 only; it opens a confirmation page in the window (risks, restart needed: Restart now or Close) (GPU driver 0.7.216.1236 CuMode 40, applied at the next start, the driver turns it off by itself after a start that did not finish); v1.7: Troubleshoot finds the cause, repairs, verifies and shows a report (no longer experimental); "Support project" in the sidebar opens the Support page (Buy Me a Coffee button, QR code); the status square and the heart pulse gently; profile texts name the real CPU/GPU limits; loading screen with real progress; v1.8.7: Health shows the PS5 Pro GPU check; v1.8.6: the GPU driver switches to a display connected after the start by itself, the restart offer only when that has not happened after 60 s; v1.8.5: a display connected after the start (resolution set at boot) - the Dashboard offers a restart for its native resolution; v1.8.4: Mix is the sphere as an icon, apart from the presets; v1.8.3: preset Purple (a fixed mix), tidier two-row console light tile; v1.8.2: the sphere is a colour wheel and shows what the LED really mixes (blue + orange = purple/pink); v1.8.1: the sphere really mixes (shares were cut to 0 or 100 %); v1.8: console light "Mix" - a colour sphere mixes blue, white and amber freely (kept like the other colours, also by the firmware), default ice blue 50 %; v1.7.3: console light colour + brightness on Power & Fan; v1.7.2: Power & Fan crash fixed (dash pattern of the live crosshair: [DoubleCollection]@(...) is an invalid cast in PowerShell), errors in handlers are logged instead of ending the Dashboard, no redraw while it is dragged; data is read at once (the window hidden at sign-in stayed black and at "Reading ..."); Overview "Graphics card" with the clock and the video memory in use incl. shared; v1.6: runs on in the notification area when closed (one instance, Exit in the tray menu), live health checks every 30 s merged with the periodic check, Windows notifications for new problems/notes, tidier Health page, English number formats; v1.5: Network shows Wi-Fi/Ethernet by medium (not the localized adapter name), Storage shows the read/write speed of the last drive check; v1.4: dynamic live refresh for Display/Monitor/Resolution, Network Wi-Fi/Ethernet, Memory, Storage/USB drives and Health via DisplaySettingsChanged + NetworkChange events + 5 s background poll; v1.3: starts at every sign-in (-Autostart from PSWSetup's Run entry; switch "Start with Windows" under Tools, per user); software rendering (psw-ui v1.1); v1.2: the window appears first, the data is read in the background) - PSWloader Dashboard: one window for everything PSWloader puts on a PC.
#   Overview  console, PSWloader/firmware/Windows, live graphs (processor, graphics, memory, temperature + fan), hardware,
#             storage - everything read on the PC (performance counters, CIM, PS5 thermal log, the last check)
#   Health    the PSWloader check (PSWSelfCheck -ChecksOnly): problems and notes; checked at every start and every 6 hours,
#             "Check now" on demand; Troubleshoot (PSWFix.ps1): finds the cause of each finding, repairs what fits it, verifies, and shows a report
#   Tools     UEFI Boot Manager (restart straight into it), support zip (progress, folder, GitHub issue), What's new,
#             report a problem, support the project (display and Bluetooth: Windows Settings)
#   Updates   installed version, look for a new release, download and install it in the window (task "PSWloader Update", no prompt)
# Runs without administrator rights: the steps that need SYSTEM run as scheduled tasks that every user may start
# ("PSWloader Check", "PSWloader Support Zip", "PSWloader Boot Manager", "PSWloader Fix", set up by PSWSetup component Dashboard).
# Open source, part of PSWloader (https://github.com/mr-Native/PSWloader). -Preview <png> [-Page ...] renders a page with sample
# graphs; -SelfTest <png> opens the real window, lets it read live values for 8 s, saves a picture of it and closes (test).
param([string]$Preview = '', [ValidateSet('Overview', 'Power', 'Graphics', 'Health', 'Tools', 'Updates', 'Support', 'WhatsNew', 'Vram')][string]$Page = 'Overview', [string]$SelfTest = '', [switch]$Autostart, [string]$ReportJson = '', [string]$Lang = '', [int]$PreviewSpanSec = 0, [int]$PreviewSamples = 60, [switch]$PreviewScan, [switch]$PreviewTweaksOpen, [switch]$PreviewCksPending, [switch]$PreviewMultiDisk)   # -Preview <png> -ReportJson <fix-result.json>: the troubleshooting report
$ErrorActionPreference = 'SilentlyContinue'
$script:SelfPath = if ($PSCommandPath) { $PSCommandPath } else { "$env:ProgramFiles\PSWloader\PSWDashboard.ps1" }
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('en-GB')   # v1.6: 1.2 Gbps and 56.9 degrees - not a localized decimal comma
if ($Autostart) {   # v1.3: at sign-in, unless it is turned off under Tools for this account; never on top of the welcome window
  $hk = Get-ItemProperty -Path 'HKCU:\Software\PSWloader' -ErrorAction SilentlyContinue
  # v1.9: the result of an update (restart done) or a page request (update check, PSWUpdater.exe) opens it anyway
  $updRes = try { [string](Get-Content "$env:ProgramData\PSWloader\update\result.json" -Raw -ErrorAction Stop | ConvertFrom-Json).at } catch { '' }
  $pend = ($updRes -and $updRes -ne [string]$hk.UpdResultShown) -or [string]$hk.OpenPage
  if ($hk.DashboardAutostart -eq 0 -and -not $pend) { exit 0 }
  if ($pend) { $Page = 'Updates' }
  Start-Sleep -Seconds 5
  $until = (Get-Date).AddMinutes(15)
  while ((Get-Date) -lt $until -and @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'psw-welcome\.ps1' }).Count) { Start-Sleep -Seconds 5 }
}
$Data = "$env:ProgramData\PSWloader"
$DashData = Join-Path $Data 'dashboard'
$ChecksFile = Join-Path $DashData 'checks.json'
$SupportProgress = Join-Path $DashData 'support-progress.txt'
$FixProgress = Join-Path $DashData 'fix-progress.txt'
$CheckProgress = Join-Path $DashData 'check-progress.txt'   # v1.6.2: one CHECK line per finished check (PSWSelfCheck v1.12)
$FixResult = Join-Path $DashData 'fix-result.json'
$Repo = 'mr-Native/PSWloader'
$Blue = '#3A86E0'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# >>> psw-ui v1.1 (PSWloader v1.2) - the look of the PSWloader windows (WPF, 800 wide, title, text, grey footer, buttons on
# the left, first button blue (PSWloader banner colours)). Source: installer/engine/psw-ui.ps1, copied between these markers into the scripts that show
# windows (tools/psw-display.ps1, tools/psw-uefi-bootmanager.ps1, installer/updater/PSWUpdateCheck.ps1) by tools/sync-psw-ui.py.
#   Show-PswDialog -Bar -Head -Text -One [-Two] [-Three] [-Stay @{ 1 = { ... } }]  -> 1, 2 or 3 (closing the window = the last button);
#     a button listed in -Stay only runs its script block (open a folder, a web page) and the window stays (a window
#     must not disappear because something was opened from it - only its closing button ends it)
#   Show-PswChoice -Bar -Head -Text -Items -Selected -One -Two -> index of the chosen item, -1 = second button / closed
#   -Preview <png> on both: render instead of showing
# v1.3 (after a cold start a WPF window could stay a transparent frame - WPF's hardware rendering goes through D3D9 of
# the PS5 GPU driver, which presented nothing; software rendering draws it at once):
# every PSWloader window renders in software - independent of the GPU driver (broken driver, PS5 Pro without driver)
try { Add-Type -AssemblyName PresentationCore; [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly } catch { }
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
      $b = New-Object System.Windows.Controls.Border; $b.Width = 46; $b.Height = 32; $b.Background = [System.Windows.Media.Brushes]::Transparent; $b.Tag = $d[0]
      $t = New-Object System.Windows.Controls.TextBlock; $t.Text = [string][char]$d[1]; $t.FontFamily = 'Segoe MDL2 Assets'; $t.FontSize = 10
      $t.Foreground = [System.Windows.Media.Brushes]::Gainsboro; $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $b.Child = $t
      $b.Add_MouseEnter({ $this.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($(if ($this.Tag -eq 'close') { '#C42B1C' } else { '#353535' })) })
      $b.Add_MouseLeave({ $this.Background = [System.Windows.Media.Brushes]::Transparent })
      $b.Add_MouseLeftButtonDown({ $_.Handled = $true })
      $b.Add_MouseLeftButtonUp({ $pw = [System.Windows.Window]::GetWindow($this); if ($this.Tag -eq 'min') { $pw.WindowState = 'Minimized' } else { $pw.Close() } })
      [void]$bar.Children.Add($b) }
    [void]$g.Children.Add($bar); $Window.Content = $g
    $Window.Add_MouseLeftButtonDown({ try { $script:PswMoving = $true; $this.DragMove() } catch { } finally { $script:PswMoving = $false } })   # v1.7.2: timers skip their drawing while the window is dragged
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
    $v = 1; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)            # dark frame
    $v = 2; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)            # Windows 11: rounded corners (with its shadow)
    $v = 0x00383838; [void][PswDwm.Native]::DwmSetWindowAttribute($h, 34, [ref]$v, 4)   # Windows 11: thin grey edge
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
  $b = ''; for ($i = 0; $i -lt $Buttons.Count; $i++) {
    $style = if ($i -eq 0) { 'Background="#3A86E0" Foreground="#FFFFFF" BorderBrush="#3A86E0" IsDefault="True"' } else { 'Background="#262626" Foreground="#F2F2F0" BorderBrush="#454545" Margin="12,0,0,0" MinWidth="110"' }
    if ($i -eq $Buttons.Count - 1 -and $Buttons.Count -gt 1) { $style += ' IsCancel="True"' }
    $b += "<Button x:Name=""B$($i + 1)"" Style=""{StaticResource Btn}"" Content=""$(& $e $Buttons[$i])"" BorderThickness=""1"" $style/>"
  }
  $wAttr = if ($u -and $u.ModalOverlay -and $u.ModalHost) { 'Width="600"' } else { 'Width="760"' }
  [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#1B1B1B" $wAttr TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="14"/>
      <Setter Property="Height" Value="40"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="22,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="8" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.75"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#F2F2F0"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="FontFamily" Value="Segoe UI, Microsoft YaHei UI"/><Setter Property="FontSize" Value="14"/><Setter Property="Margin" Value="0,5,0,5"/>
      <Setter Property="Foreground" Value="#F2F2F0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Padding" Value="10,0,0,0"/>
    </Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Grid.Row="0" Margin="36,30,36,28">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,18"><Grid Width="30" Height="30"><Ellipse Fill="#3A86E0"/><Path Data="M10,9 L15.5,15 L10,21 M16,9 L21.5,15 L16,21" Stroke="#1B1B1B" StrokeThickness="3.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid><TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="Bold" FontSize="20"><Run Text="PSW" Foreground="#F2F2F0"/><Run Text="loader" Foreground="#3A86E0"/></TextBlock></StackPanel>
    <TextBlock Text="$(& $e $Head)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="24" Foreground="#F2F2F0" Margin="0,0,0,16" TextWrapping="Wrap"/>
    <TextBlock Text="$(& $e $Text)" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" LineHeight="21" Foreground="#DADAD5" TextWrapping="Wrap"/>
    $Middle
  </StackPanel>
  <Border Grid.Row="1" Background="#151515" BorderBrush="#2C2C2C" BorderThickness="0,1,0,0" Padding="36,18,36,20">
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
  if ($u -and $u.ModalOverlay -and $u.ModalHost) {
    if ($script:MainWin) {
      if (-not $script:MainWin.IsVisible) { $script:MainWin.Show() }
      if ($script:MainWin.WindowState -eq 'Minimized') { $script:MainWin.WindowState = 'Normal' }
      [void]$script:MainWin.Activate()
    }
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $prevFrame = $script:ModalFrame
    $prevChild = $u.ModalHost.Child
    $script:ModalFrame = $frame
    for ($i = 1; $i -le 3; $i++) { $btn = $Root.FindName("B$i"); if ($btn) { $btn.Tag = $i; $btn.Add_Click({
      $n = [int]$this.Tag
      if ($script:PswUiStay -and $script:PswUiStay.ContainsKey($n)) { try { & $script:PswUiStay[$n] } catch { } }
      else { $script:PswUiResult = $n; if ($script:ModalFrame) { $script:ModalFrame.Continue = $false } } }) } }
    $u.ModalHost.Child = $Root
    $u.ModalOverlay.Visibility = 'Visible'
    try { [System.Windows.Threading.Dispatcher]::PushFrame($frame) } finally {
      $script:ModalFrame = $prevFrame
      if ($prevChild) { $u.ModalHost.Child = $prevChild } else { $u.ModalHost.Child = $null; $u.ModalOverlay.Visibility = 'Collapsed' }
    }
    return
  }
  $w = New-Object System.Windows.Window
  $w.Title = $Bar; $w.Content = $Root; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'NoResize'
  $w.WindowStartupLocation = 'CenterScreen'; $w.Topmost = $true; $w.ShowInTaskbar = $true
  for ($i = 1; $i -le 3; $i++) { $btn = $Root.FindName("B$i"); if ($btn) { $btn.Tag = $i; $btn.Add_Click({
    $n = [int]$this.Tag
    if ($script:PswUiStay -and $script:PswUiStay.ContainsKey($n)) { try { & $script:PswUiStay[$n] } catch { } }   # opens something, the window stays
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
  $e = { param($t) [Security.SecurityElement]::Escape($t) }
  $rows = ''; for ($i = 0; $i -lt $Items.Count; $i++) { $rows += "<RadioButton x:Name=""R$i"" GroupName=""C"" Content=""$(& $e $Items[$i])""$(if ($i -eq $Selected) { ' IsChecked="True"' })/>" }
  $mid = "<Border Background=""#242424"" BorderBrush=""#333333"" BorderThickness=""1"" CornerRadius=""10"" Padding=""18,10"" Margin=""0,18,0,0""><StackPanel>$rows</StackPanel></Border>"
  $script:PswUiResult = 2; $script:PswUiStay = @{}
  $r = New-PswUiRoot $Head $Text @($One, $Two) $mid
  Show-PswUiRoot $r $Bar $Preview
  if ($script:PswUiResult -ne 1) { return -1 }
  for ($i = 0; $i -lt $Items.Count; $i++) { if ($r.FindName("R$i").IsChecked) { return $i } }
  -1
}
# <<< psw-ui

# v1.9.11: live DXGI dedicated VRAM query (compiled once into AppDomain; used by InfoScript & DynScript without nested here-strings)
try {
  if (-not ('PswDxgi' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PswDxgi {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct DXGI_ADAPTER_DESC1 {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
    public uint VendorId, DeviceId, SubSysId, Revision;
    public UIntPtr DedicatedVideoMemory, DedicatedSystemMemory, SharedSystemMemory;
    public long AdapterLuid;
    public uint Flags;
  }
  [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid riid, out IntPtr ppFactory);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int EnumAdapters1Del(IntPtr fac, uint idx, out IntPtr adapter);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int GetDesc1Del(IntPtr adp, out DXGI_ADAPTER_DESC1 desc);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate uint ReleaseDel(IntPtr unk);
  static void Rel(IntPtr p) { if (p == IntPtr.Zero) return; var vt = Marshal.ReadIntPtr(p); Marshal.GetDelegateForFunctionPointer<ReleaseDel>(Marshal.ReadIntPtr(vt, 2 * IntPtr.Size))(p); }
  public static ulong GetDedicatedVram() {
    Guid g = new Guid("770aae78-f26f-4dba-a829-253c83d1b387"); IntPtr fac;
    if (CreateDXGIFactory1(ref g, out fac) != 0 || fac == IntPtr.Zero) return 0;
    ulong fallback = 0;
    try {
      var fvt = Marshal.ReadIntPtr(fac);
      var enumFn = Marshal.GetDelegateForFunctionPointer<EnumAdapters1Del>(Marshal.ReadIntPtr(fvt, 12 * IntPtr.Size));
      for (uint idx = 0; idx < 16; idx++) {
        IntPtr adp; if (enumFn(fac, idx, out adp) != 0 || adp == IntPtr.Zero) break;
        try {
          var avt = Marshal.ReadIntPtr(adp);
          var descFn = Marshal.GetDelegateForFunctionPointer<GetDesc1Del>(Marshal.ReadIntPtr(avt, 10 * IntPtr.Size));
          DXGI_ADAPTER_DESC1 d;
          if (descFn(adp, out d) == 0 && (d.Flags & 2u) == 0) {
            ulong v = (ulong)d.DedicatedVideoMemory;
            if (d.VendorId == 0x1002 && v > 0) return v;
            if (fallback == 0 && v > 0) fallback = v;
          }
        } finally { Rel(adp); }
      }
    } finally { Rel(fac); }
    return fallback;
  }
}
'@ -ErrorAction Stop
  }
  if (-not ('PswPdh' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class PswFg {
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
  static readonly uint s_pid = (uint)Process.GetCurrentProcess().Id;
  public static bool IsSelfForeground() {
    IntPtr h = GetForegroundWindow();
    if (h == IntPtr.Zero) return false;
    uint pid; GetWindowThreadProcessId(h, out pid);
    return pid == s_pid;
  }
}

public sealed class PswPdh : IDisposable {
  [StructLayout(LayoutKind.Sequential)] struct FMT_DBL { public uint CStatus; public double Dbl; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct ITEM_DBL { public IntPtr szName; public FMT_DBL FmtValue; }
  [StructLayout(LayoutKind.Sequential)] struct FMT_I64 { public uint CStatus; public long I64; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct ITEM_I64 { public IntPtr szName; public FMT_I64 FmtValue; }

  const uint PDH_FMT_DOUBLE = 0x00000200u;
  const uint PDH_FMT_LARGE  = 0x00000400u;
  const uint PDH_MORE_DATA  = 0x800007D2u;
  const uint PDH_VALID      = 0x00000000u;
  const uint PDH_NEW        = 0x00000001u;

  [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQueryW(string src, IntPtr user, out IntPtr q);
  [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounterW(IntPtr q, string path, IntPtr user, out IntPtr c);
  [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr q);
  [DllImport("pdh.dll")] static extern uint PdhGetFormattedCounterValue(IntPtr c, uint fmt, out uint type, out FMT_DBL val);
  [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhGetFormattedCounterArrayW(IntPtr c, uint fmt, ref uint sz, ref uint cnt, IntPtr buf);
  [DllImport("pdh.dll")] static extern uint PdhCloseQuery(IntPtr q);

  [StructLayout(LayoutKind.Sequential)] struct MEMORYSTATUSEX {
    public uint dwLength, dwMemoryLoad;
    public ulong ullTotalPhys, ullAvailPhys, ullTotalPageFile, ullAvailPageFile, ullTotalVirtual, ullAvailVirtual, ullAvailExtendedVirtual;
  }
  [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX m);
  [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kern, out long user);

  IntPtr _q, _cpu, _mem, _disk, _rx, _tx, _vd, _vs;
  bool _disposed;
  bool _haveSysTimes;
  long _prevIdle, _prevKern, _prevUser;
  bool _haveNetSnap;
  long _prevRxBytes, _prevTxBytes, _prevNetTicks;

  public bool Valid { get { return true; } }

  public PswPdh() {
    if (PdhOpenQueryW(null, IntPtr.Zero, out _q) == 0) {
      if (PdhAddEnglishCounterW(_q, "\\Processor(_Total)\\% Processor Time", IntPtr.Zero, out _cpu) != 0)
        if (PdhAddEnglishCounterW(_q, "\\Processor Information(_Total)\\% Processor Time", IntPtr.Zero, out _cpu) != 0) _cpu = IntPtr.Zero;
      if (PdhAddEnglishCounterW(_q, "\\Memory\\Available Bytes", IntPtr.Zero, out _mem) != 0) _mem = IntPtr.Zero;
      if (PdhAddEnglishCounterW(_q, "\\PhysicalDisk(_Total)\\% Idle Time", IntPtr.Zero, out _disk) != 0) _disk = IntPtr.Zero;
      if (PdhAddEnglishCounterW(_q, "\\Network Interface(*)\\Bytes Received/sec", IntPtr.Zero, out _rx) != 0) _rx = IntPtr.Zero;
      if (PdhAddEnglishCounterW(_q, "\\Network Interface(*)\\Bytes Sent/sec", IntPtr.Zero, out _tx) != 0) _tx = IntPtr.Zero;
      if (PdhAddEnglishCounterW(_q, "\\GPU Adapter Memory(*)\\Dedicated Usage", IntPtr.Zero, out _vd) != 0) _vd = IntPtr.Zero;
      if (PdhAddEnglishCounterW(_q, "\\GPU Adapter Memory(*)\\Shared Usage", IntPtr.Zero, out _vs) != 0) _vs = IntPtr.Zero;
      PdhCollectQueryData(_q);
    } else {
      _q = IntPtr.Zero;
    }
    _haveSysTimes = GetSystemTimes(out _prevIdle, out _prevKern, out _prevUser);
    SampleNetFallback(false);
    double memFb; if (ReadMemFallback(out memFb)) Avail = memFb;
  }

  static bool ReadMemFallback(out double avail) {
    avail = 0;
    try {
      MEMORYSTATUSEX msx = new MEMORYSTATUSEX();
      msx.dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
      if (GlobalMemoryStatusEx(ref msx) && msx.ullTotalPhys > 0) {
        avail = (double)msx.ullAvailPhys;
        return true;
      }
    } catch { }
    return false;
  }

  bool ReadCpuFallback(out double pct) {
    pct = 0;
    long idle, kern, user;
    if (!GetSystemTimes(out idle, out kern, out user)) return false;
    if (!_haveSysTimes) { _prevIdle = idle; _prevKern = kern; _prevUser = user; _haveSysTimes = true; return false; }
    long dIdle = idle - _prevIdle, dKern = kern - _prevKern, dUser = user - _prevUser;
    _prevIdle = idle; _prevKern = kern; _prevUser = user;
    long total = dKern + dUser;
    if (total <= 0) return false;
    pct = Math.Max(0.0, Math.Min(100.0, 100.0 * (1.0 - (double)dIdle / (double)total)));
    return true;
  }

  void SampleNetFallback(bool updateRates) {
    try {
      long rxSum = 0, txSum = 0;
      foreach (var ni in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces()) {
        if (ni.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
        if (ni.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback ||
            ni.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Tunnel) continue;
        try {
          var st = ni.GetIPStatistics();
          rxSum += st.BytesReceived;
          txSum += st.BytesSent;
        } catch { }
      }
      long nowTicks = System.Diagnostics.Stopwatch.GetTimestamp();
      if (_haveNetSnap && updateRates) {
        double dt = (double)(nowTicks - _prevNetTicks) / (double)System.Diagnostics.Stopwatch.Frequency;
        if (dt >= 0.05) {
          Rx = Math.Max(0.0, (double)(rxSum - _prevRxBytes) / dt);
          Tx = Math.Max(0.0, (double)(txSum - _prevTxBytes) / dt);
        }
      }
      _prevRxBytes = rxSum; _prevTxBytes = txSum; _prevNetTicks = nowTicks;
      _haveNetSnap = true;
    } catch { }
  }

  static bool ReadSingle(IntPtr c, out double v) {
    v = 0;
    if (c == IntPtr.Zero) return false;
    uint tp; FMT_DBL val;
    if (PdhGetFormattedCounterValue(c, PDH_FMT_DOUBLE, out tp, out val) == 0 && (val.CStatus == PDH_VALID || val.CStatus == PDH_NEW)) {
      v = val.Dbl; return true;
    }
    return false;
  }

  static double SumArrayDbl(IntPtr c, out bool ok) {
    ok = false;
    if (c == IntPtr.Zero) return 0;
    uint sz = 0, cnt = 0;
    if (PdhGetFormattedCounterArrayW(c, PDH_FMT_DOUBLE, ref sz, ref cnt, IntPtr.Zero) != PDH_MORE_DATA || sz == 0) return 0;
    IntPtr buf = Marshal.AllocHGlobal((int)sz);
    try {
      if (PdhGetFormattedCounterArrayW(c, PDH_FMT_DOUBLE, ref sz, ref cnt, buf) != 0) return 0;
      double sum = 0;
      int stride = Marshal.SizeOf(typeof(ITEM_DBL));
      for (uint i = 0; i < cnt; i++) {
        var it = Marshal.PtrToStructure<ITEM_DBL>(new IntPtr(buf.ToInt64() + (long)i * stride));
        if (it.FmtValue.CStatus == PDH_VALID || it.FmtValue.CStatus == PDH_NEW) { sum += it.FmtValue.Dbl; ok = true; }
      }
      return sum;
    } finally { Marshal.FreeHGlobal(buf); }
  }

  static Dictionary<string, double> ReadMapI64(IntPtr c) {
    var map = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
    if (c == IntPtr.Zero) return map;
    uint sz = 0, cnt = 0;
    if (PdhGetFormattedCounterArrayW(c, PDH_FMT_LARGE, ref sz, ref cnt, IntPtr.Zero) != PDH_MORE_DATA || sz == 0) return map;
    IntPtr buf = Marshal.AllocHGlobal((int)sz);
    try {
      if (PdhGetFormattedCounterArrayW(c, PDH_FMT_LARGE, ref sz, ref cnt, buf) != 0) return map;
      int stride = Marshal.SizeOf(typeof(ITEM_I64));
      for (uint i = 0; i < cnt; i++) {
        var it = Marshal.PtrToStructure<ITEM_I64>(new IntPtr(buf.ToInt64() + (long)i * stride));
        if ((it.FmtValue.CStatus == PDH_VALID || it.FmtValue.CStatus == PDH_NEW) && it.szName != IntPtr.Zero) {
          string nm = Marshal.PtrToStringUni(it.szName) ?? "";
          double v = Math.Max(0.0, (double)it.FmtValue.I64);
          double cur;
          if (!map.TryGetValue(nm, out cur) || v > cur) map[nm] = v;
        }
      }
    } finally { Marshal.FreeHGlobal(buf); }
    return map;
  }

  public double Cpu = 0, Avail = 0, Disk = -1, Rx = 0, Tx = 0, VramDed = -1, VramShr = 0;

  public void Collect() {
    bool pdhOk = (_q != IntPtr.Zero && PdhCollectQueryData(_q) == 0);
    double v;
    bool cpuOk = false, memOk = false, rxOk = false, txOk = false;
    if (pdhOk) {
      if (ReadSingle(_cpu, out v)) { Cpu = Math.Max(0.0, Math.Min(100.0, v)); cpuOk = true; }
      if (ReadSingle(_mem, out v) && v > 0) { Avail = Math.Max(0.0, v); memOk = true; }
      if (ReadSingle(_disk, out v)) Disk = Math.Max(0.0, 100.0 - Math.Min(100.0, v));
      double rx = SumArrayDbl(_rx, out rxOk); if (rxOk) Rx = Math.Max(0.0, rx);
      double tx = SumArrayDbl(_tx, out txOk); if (txOk) Tx = Math.Max(0.0, tx);
      var dedMap = ReadMapI64(_vd);
      var shrMap = ReadMapI64(_vs);
      if (dedMap.Count > 0) {
        double bestD = -1, bestS = 0;
        foreach (var kv in dedMap) {
          double s = 0; shrMap.TryGetValue(kv.Key, out s);
          if (bestD < 0 || kv.Value > bestD) { bestD = kv.Value; bestS = s; }
        }
        if (bestD >= 0) { VramDed = bestD; VramShr = bestS; }
      }
    }
    if (!cpuOk && ReadCpuFallback(out v)) Cpu = v;
    if (!memOk && ReadMemFallback(out v)) Avail = v;
    if (!rxOk || !txOk) SampleNetFallback(true);
  }

  public void Dispose() {
    if (_disposed) return; _disposed = true;
    if (_q != IntPtr.Zero) { PdhCloseQuery(_q); _q = IntPtr.Zero; }
  }
}
'@ -ErrorAction Stop
  }
} catch { }

# ---------------------------------------------------------------- window
$xaml = @"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
      Width="1100" Height="720" Background="#1B1B1B" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13"/><Setter Property="Height" Value="34"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="16,0"/><Setter Property="Foreground" Value="#F2F2F0"/>
      <Setter Property="Background" Value="#2A2A2A"/><Setter Property="BorderBrush" Value="#3E3E3E"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" CornerRadius="5" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.75"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.38"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource Btn}"><Setter Property="Background" Value="$Blue"/><Setter Property="BorderBrush" Value="$Blue"/><Setter Property="Foreground" Value="#FFFFFF"/></Style>
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#A9A9A4"/><Setter Property="FontFamily" Value="Segoe UI, Microsoft YaHei UI"/><Setter Property="FontSize" Value="14"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="B" Background="Transparent" Padding="0,9" Margin="0,1">
          <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="3"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Border x:Name="Bar" Background="$Blue" Visibility="Hidden"/>
            <ContentPresenter Grid.Column="1" Margin="15,0,0,0"/></Grid></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#1C1C1C"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="B" Property="Background" Value="#202020"/><Setter TargetName="Bar" Property="Visibility" Value="Visible"/><Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Grid Background="Transparent" Width="44" Height="22">
          <Border x:Name="Track" CornerRadius="11" Background="#2A2A2A" BorderBrush="#5A5A5A" BorderThickness="1"/>
          <Ellipse x:Name="Knob" Width="12" Height="12" Fill="#C9C9C4" HorizontalAlignment="Left" Margin="5,0,0,0"/>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="Track" Property="Background" Value="$Blue"/><Setter TargetName="Track" Property="BorderBrush" Value="$Blue"/>
            <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/><Setter TargetName="Knob" Property="Margin" Value="0,0,5,0"/><Setter TargetName="Knob" Property="Fill" Value="#FFFFFF"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border"><Setter Property="Background" Value="#1F1F1F"/><Setter Property="BorderBrush" Value="#303030"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="4"/></Style>
    <Style x:Key="PswSliderFill" TargetType="RepeatButton"><Setter Property="Focusable" Value="False"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Height="4" CornerRadius="2" Background="$Blue"/></ControlTemplate></Setter.Value></Setter></Style>
    <Style x:Key="PswSliderRest" TargetType="RepeatButton"><Setter Property="Focusable" Value="False"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter></Style>
    <Style x:Key="PswSlider" TargetType="Slider"><Setter Property="Cursor" Value="Hand"/><Setter Property="IsMoveToPointEnabled" Value="True"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
      <Grid Height="24" Background="Transparent"><Border Height="4" CornerRadius="2" Background="#3A3A3A" VerticalAlignment="Center"/>
        <Track x:Name="PART_Track"><Track.DecreaseRepeatButton><RepeatButton Command="Slider.DecreaseLarge" Style="{StaticResource PswSliderFill}"/></Track.DecreaseRepeatButton>
          <Track.IncreaseRepeatButton><RepeatButton Command="Slider.IncreaseLarge" Style="{StaticResource PswSliderRest}"/></Track.IncreaseRepeatButton>
          <Track.Thumb><Thumb Width="16" Height="16"><Thumb.Template><ControlTemplate TargetType="Thumb"><Ellipse Fill="#F2F2F0" Stroke="$Blue" StrokeThickness="2"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></Grid>
    </ControlTemplate></Setter.Value></Setter></Style>
    <Style x:Key="PswComboItem" TargetType="ComboBoxItem">
      <Setter Property="Background" Value="#242424"/><Setter Property="Foreground" Value="#F2F2F0"/><Setter Property="Padding" Value="10,6"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="Bd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"><ContentPresenter VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2E2E2E"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="$Blue"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="PswCombo" TargetType="ComboBox">
      <Setter Property="FontFamily" Value="Segoe UI, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Foreground" Value="#F2F2F0"/><Setter Property="Background" Value="#262626"/><Setter Property="BorderBrush" Value="#3E3E3E"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="Height" Value="32"/><Setter Property="MinWidth" Value="210"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="ItemContainerStyle" Value="{StaticResource PswComboItem}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Name="ToggleButton" Focusable="False" ClickMode="Press" IsChecked="{Binding Path=IsDropDownOpen,Mode=TwoWay,RelativeSource={RelativeSource TemplatedParent}}">
            <ToggleButton.Template><ControlTemplate TargetType="ToggleButton">
              <Border x:Name="Bd" Background="#262626" BorderBrush="#3E3E3E" BorderThickness="1" CornerRadius="5" Padding="10,0,28,0">
                <Path HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,1,-18,0" Data="M0,0 L4,4 L8,0" Stroke="#B4B4AE" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
              </Border>
              <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#555555"/></Trigger></ControlTemplate.Triggers>
            </ControlTemplate></ToggleButton.Template>
          </ToggleButton>
          <ContentPresenter Name="ContentSite" IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}" Margin="10,0,28,0" VerticalAlignment="Center" HorizontalAlignment="Left"/>
          <Popup Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Slide">
            <Border Margin="0,2,0,0" MinWidth="{TemplateBinding ActualWidth}" MaxHeight="260" Background="#242424" BorderBrush="#3E3E3E" BorderThickness="1" CornerRadius="5">
              <ScrollViewer SnapsToDevicePixels="True"><StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Cap" TargetType="TextBlock"><Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="11.5"/><Setter Property="Foreground" Value="#8A8A85"/></Style>
    <Style x:Key="Head" TargetType="TextBlock"><Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="24"/><Setter Property="Foreground" Value="#F2F2F0"/></Style>
  </Grid.Resources>
  <Grid.ColumnDefinitions><ColumnDefinition Width="210"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <!-- sidebar -->
  <Border Background="#151515" BorderBrush="#2A2A2A" BorderThickness="0,0,1,0">
    <DockPanel Margin="0,22,0,18">
      <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="18,0,0,26">
        <Grid Width="30" Height="30"><Ellipse Fill="$Blue"/><Path Data="M10,9 L15.5,15 L10,21 M16,9 L21.5,15 L16,21" Stroke="#151515" StrokeThickness="3.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid>
        <TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="Bold" FontSize="20"><Run Text="PSW" Foreground="#F2F2F0"/><Run Text="loader" Foreground="$Blue"/></TextBlock>
      </StackPanel>
      <StackPanel DockPanel.Dock="Bottom" Margin="18,0,12,0">
        <Button x:Name="SideSupport" Style="{StaticResource Btn}" Height="32" Padding="12,0" Margin="0,0,6,6" HorizontalAlignment="Stretch" ToolTip="Opens the PSWloader page on Buy Me a Coffee">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#x2665;" Foreground="#E5534B" FontSize="14" VerticalAlignment="Center" Margin="0,0,8,0" RenderTransformOrigin="0.5,0.55"><TextBlock.RenderTransform><ScaleTransform/></TextBlock.RenderTransform><TextBlock.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard Timeline.DesiredFrameRate="15" RepeatBehavior="Forever">
            <!-- heartbeat: two beats, then a pause (no DropShadowEffect software bitmap allocation per frame) -->
            <DoubleAnimationUsingKeyFrames Storyboard.TargetProperty="RenderTransform.ScaleX"><EasingDoubleKeyFrame KeyTime="0:0:0" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.14" Value="1.24"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.28" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.42" Value="1.14"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.64" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:1.6" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame></DoubleAnimationUsingKeyFrames>
            <DoubleAnimationUsingKeyFrames Storyboard.TargetProperty="RenderTransform.ScaleY"><EasingDoubleKeyFrame KeyTime="0:0:0" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.14" Value="1.24"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.28" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.42" Value="1.14"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:0.64" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame><EasingDoubleKeyFrame KeyTime="0:0:1.6" Value="1"><EasingDoubleKeyFrame.EasingFunction><SineEase EasingMode="EaseInOut"/></EasingDoubleKeyFrame.EasingFunction></EasingDoubleKeyFrame></DoubleAnimationUsingKeyFrames>
          </Storyboard></BeginStoryboard></EventTrigger></TextBlock.Triggers></TextBlock><TextBlock Text="Support project" VerticalAlignment="Center"/></StackPanel></Button>
        <Button x:Name="SideDiscord" Style="{StaticResource Btn}" Height="28" FontSize="12" Padding="10,0" Margin="0,0,6,14" HorizontalAlignment="Stretch" Background="#20222B" BorderBrush="#33374D" Foreground="#D6D7E0" ToolTip="Join the PSWloader Discord community">
          <StackPanel Orientation="Horizontal">
            <Viewbox Width="14" Height="11" Margin="0,0,7,0" VerticalAlignment="Center"><Canvas Width="24" Height="24"><Path Fill="#7280F8" Data="M20.317 4.3698a19.7913 19.7913 0 00-4.8851-1.5152.0741.0741 0 00-.0785.0371c-.211.3753-.4447.8648-.6083 1.2495-1.8447-.2762-3.68-.2762-5.4868 0-.1636-.3933-.4058-.8742-.6177-1.2495a.077.077 0 00-.0785-.037 19.7363 19.7363 0 00-4.8852 1.515.0699.0699 0 00-.0321.0277C.5334 9.0458-.319 13.5799.0992 18.0578a.0824.0824 0 00.0312.0561c2.0528 1.5076 4.0413 2.4228 5.9929 3.0294a.0777.0777 0 00.0842-.0276c.4616-.6304.8731-1.2952 1.226-1.9942a.076.076 0 00-.0416-.1057c-.6528-.2476-1.2743-.5495-1.8722-.8923a.077.077 0 01-.0076-.1277c.1258-.0943.2517-.1923.3718-.2914a.0743.0743 0 01.0776-.0105c3.9278 1.7933 8.18 1.7933 12.0614 0a.0739.0739 0 01.0785.0095c.1202.099.246.1981.3728.2924a.077.077 0 01-.0066.1276 12.2986 12.2986 0 01-1.873.8914.0766.0766 0 00-.0407.1067c.3604.698.7719 1.3628 1.225 1.9932a.076.076 0 00.0842.0286c1.961-.6067 3.9495-1.5219 6.0023-3.0294a.077.077 0 00.0313-.0552c.5004-5.177-.8382-9.6739-3.5485-13.6604a.061.061 0 00-.0312-.0286zM8.02 15.3312c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9555-2.4189 2.157-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.9555 2.4189-2.1569 2.4189zm7.9748 0c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9554-2.4189 2.1569-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.946 2.4189-2.1568 2.4189Z"/></Canvas></Viewbox>
            <TextBlock Text="Discord" VerticalAlignment="Center"/>
          </StackPanel>
        </Button>
        <StackPanel Orientation="Horizontal"><Rectangle x:Name="SideDot" Width="8" Height="8" Fill="#7A7A75" VerticalAlignment="Center" Margin="0,2,0,0"><Rectangle.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard Timeline.DesiredFrameRate="10"><DoubleAnimation Storyboard.TargetProperty="Opacity" From="1" To="0.35" Duration="0:0:1.2" AutoReverse="True" RepeatBehavior="Forever"><DoubleAnimation.EasingFunction><SineEase EasingMode="EaseInOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers></Rectangle>
          <TextBlock x:Name="SideState" Margin="8,0,0,0" FontSize="12.5" Foreground="#C9C9C4"/></StackPanel>
        <TextBlock x:Name="SideVersion" FontSize="12" Foreground="#7A7A75" Margin="0,6,0,0" TextWrapping="Wrap"/>
      </StackPanel>
      <StackPanel>
        <RadioButton x:Name="NavOverview" Style="{StaticResource Nav}" GroupName="N" Content="Overview" IsChecked="True"/>
        <RadioButton x:Name="NavHealth" Style="{StaticResource Nav}" GroupName="N" Content="Health"/>
        <RadioButton x:Name="NavPower" Style="{StaticResource Nav}" GroupName="N" Content="Power &amp; Fan"/>
        <RadioButton x:Name="NavGraphics" Style="{StaticResource Nav}" GroupName="N" Content="Graphics"/>
        <RadioButton x:Name="NavController" Style="{StaticResource Nav}" GroupName="N" Content="Controller"/>
        <RadioButton x:Name="NavTools" Style="{StaticResource Nav}" GroupName="N" Content="Tools"/>
        <RadioButton x:Name="NavUpdates" Style="{StaticResource Nav}" GroupName="N" Content="Updates"/>
      </StackPanel>
    </DockPanel>
  </Border>
  <!-- pages -->
  <Grid Grid.Column="1" Margin="28,36,28,20">
    <!-- overview -->
    <Grid x:Name="PageOverview">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <StackPanel x:Name="StatusBanner" Orientation="Horizontal" VerticalAlignment="Center" Cursor="Hand" Background="Transparent" ToolTip="Health">
            <Rectangle x:Name="StatusDot" Width="9" Height="9" Fill="#7A7A75" VerticalAlignment="Center" Margin="0,2,0,0"><Rectangle.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard Timeline.DesiredFrameRate="10"><DoubleAnimation Storyboard.TargetProperty="Opacity" From="1" To="0.35" Duration="0:0:1.2" AutoReverse="True" RepeatBehavior="Forever"><DoubleAnimation.EasingFunction><SineEase EasingMode="EaseInOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers></Rectangle>
            <TextBlock x:Name="StatusHead" Margin="8,0,0,0" FontSize="13.5" Foreground="#F2F2F0" VerticalAlignment="Center"/>
            <TextBlock x:Name="StatusText" Margin="8,0,0,0" FontSize="13.5" Foreground="#9A9A95" VerticalAlignment="Center"/>
          </StackPanel>
          <Border Width="1" Height="14" Background="#343434" Margin="11,0" VerticalAlignment="Center"/>
          <Button x:Name="OverviewScanBtn" Content="Scan now" Style="{StaticResource Btn}" Height="24" Padding="10,0" FontSize="11.5" Background="#20252E" BorderBrush="#354252" Foreground="#66B0FF" VerticalAlignment="Center" Cursor="Hand"/>
          <Border x:Name="OverviewScanProg" Visibility="Collapsed" Background="#1D2430" BorderBrush="#32465E" BorderThickness="1" CornerRadius="6" Padding="9,3" Cursor="Hand" VerticalAlignment="Center">
            <StackPanel Orientation="Horizontal">
              <StackPanel x:Name="OverviewScanDots" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,7,0"/>
              <TextBlock x:Name="OverviewScanCount" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="11.5" Foreground="#B8D4F5" VerticalAlignment="Center"/>
            </StackPanel>
          </Border>
        </StackPanel>
        <TextBlock Text="Overview" Style="{StaticResource Head}"/></DockPanel>
      <Border Grid.Row="1" Style="{StaticResource Card}" Margin="0,12,0,8"><UniformGrid x:Name="Facts" Rows="1"/></Border>
      <Border x:Name="GlobalSpanBar" Grid.Row="2" HorizontalAlignment="Left" Background="#1E1E1E" BorderBrush="#2E2E2E" BorderThickness="1" CornerRadius="7" Padding="2" Margin="0,0,0,8">
        <StackPanel x:Name="GlobalSpanStack" Orientation="Horizontal"/>
      </Border>
      <UniformGrid x:Name="Tiles" Grid.Row="3" Columns="2" Margin="0,0,-12,0"/>
      <Grid Grid.Row="4"><Grid.ColumnDefinitions><ColumnDefinition Width="1.25*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Border Style="{StaticResource Card}" Padding="16,10,16,6"><DockPanel><TextBlock DockPanel.Dock="Top" Style="{StaticResource Cap}" Text="HARDWARE" Margin="0,0,0,4"/><StackPanel x:Name="Specs"/></DockPanel></Border>
        <Border Grid.Column="2" Style="{StaticResource Card}" Padding="16,10,16,6"><DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,4"><TextBlock x:Name="DiskLive" DockPanel.Dock="Right" FontSize="12" Foreground="#8A8A85"/><TextBlock Style="{StaticResource Cap}" Text="STORAGE"/></DockPanel>
          <ScrollViewer x:Name="DiskScroll" VerticalScrollBarVisibility="Auto" VerticalAlignment="Top">
            <ScrollViewer.Resources><Style TargetType="ScrollBar"><Setter Property="Width" Value="6"/><Setter Property="MinWidth" Value="6"/><Setter Property="Template"><Setter.Value>
              <ControlTemplate TargetType="ScrollBar"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template>
                <ControlTemplate TargetType="Thumb"><Border Background="#3C3C3C" CornerRadius="3" Margin="0,4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></ControlTemplate>
            </Setter.Value></Setter></Style></ScrollViewer.Resources>
            <StackPanel x:Name="Disks"/></ScrollViewer></DockPanel></Border>
      </Grid>
    </Grid>
    <!-- power & fan -->
    <Grid x:Name="PagePower" Visibility="Collapsed">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <DockPanel Margin="0,0,0,14">
        <Border DockPanel.Dock="Right" Background="#1F1F1F" BorderBrush="#303030" BorderThickness="1" CornerRadius="14" Padding="12,5" VerticalAlignment="Center">
          <StackPanel Orientation="Horizontal">
            <Ellipse Width="7" Height="7" Fill="#4EC97A" VerticalAlignment="Center" Margin="0,0,7,0"/>
            <TextBlock x:Name="FanLiveReadout" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#E6E6E2" VerticalAlignment="Center" Text="SoC -  &#x00B7;  Fan -"/>
          </StackPanel>
        </Border>
        <TextBlock Text="Power &amp; Fan" Style="{StaticResource Head}"/>
      </DockPanel>
      <Border Grid.Row="1" Style="{StaticResource Card}" Padding="16,12" Margin="0,0,0,12">
        <StackPanel>
          <TextBlock Style="{StaticResource Cap}" Text="POWER PRESET" Margin="0,0,0,10"/>
          <UniformGrid Rows="1" Margin="0,0,-10,0">
            <Border x:Name="PwrEff" Background="#242424" BorderBrush="#343434" BorderThickness="1" CornerRadius="6" Padding="14,10" Margin="0,0,10,0" Cursor="Hand">
              <StackPanel>
                <TextBlock Text="Efficiency" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0"/>
                <TextBlock x:Name="PwrEffDesc" Text="CPU up to 2.4 GHz, GPU up to 1.6 GHz, clocks down when idle &#x00B7; Quietest, saves power" FontSize="12" Foreground="#9A9A95" Margin="0,3,0,0" TextWrapping="Wrap"/>
              </StackPanel>
            </Border>
            <Border x:Name="PwrOc" Background="#1D2B3D" BorderBrush="#3A86E0" BorderThickness="1.5" CornerRadius="6" Padding="14,10" Margin="0,0,10,0" Cursor="Hand">
              <StackPanel>
                <TextBlock Text="Performance" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#FFFFFF"/>
                <TextBlock x:Name="PwrOcDesc" Text="CPU up to 3.5 GHz, GPU up to 2.23 GHz, clocks down when idle &#x00B7; Default" FontSize="12" Foreground="#C8DCF5" Margin="0,3,0,0" TextWrapping="Wrap"/>
                <!-- v1.8.8: all 40 compute units of the base PS5 (GPU driver CuMode 40), off by default -->
                <Border x:Name="CuLine" Height="1" Background="#26FFFFFF" Margin="0,9,0,7"/>
                <DockPanel x:Name="CuRow">
                  <CheckBox x:Name="CuUnlock" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center" Margin="12,0,0,0"/>
                  <TextBlock x:Name="CuNote" DockPanel.Dock="Right" FontSize="11" Foreground="#8FB8EA" VerticalAlignment="Center"/>
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="All 40 GPU units" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" VerticalAlignment="Center"/>
                    <Border Background="#333A86E0" CornerRadius="3" Padding="5,1" Margin="8,0,0,0" VerticalAlignment="Center"><TextBlock Text="EXPERIMENTAL" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="9.5" Foreground="#8FB8EA"/></Border>
                  </StackPanel>
                </DockPanel>
                <!-- PS5 Pro (Viola): dedicated 60-CU / firmware status bar instead of base-PS5 CuUnlock -->
                <Border x:Name="ProGpuLine" Height="1" Background="#26FFFFFF" Margin="0,9,0,7" Visibility="Collapsed"/>
                <StackPanel x:Name="ProGpuRow" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed">
                  <Ellipse x:Name="ProGpuDot" Width="7" Height="7" Fill="#3EC96A" VerticalAlignment="Center" Margin="0,1,8,0"/>
                  <TextBlock x:Name="ProGpuText" Text="" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12" Foreground="#D8E8FA" VerticalAlignment="Center" TextWrapping="Wrap"/>
                </StackPanel>
              </StackPanel>
            </Border>
          </UniformGrid>
        </StackPanel>
      </Border>
      <!-- console light (v1.7.3): colour + brightness of the front LED, kept by ps5pwr until changed.
           v1.8.3: two rows - caption, colour name and brightness on top, the six colours below (no preview dot) -->
      <Border Grid.Row="2" Style="{StaticResource Card}" Padding="16,12" Margin="0,0,0,12">
        <StackPanel>
          <DockPanel>
            <TextBlock x:Name="LedPct" DockPanel.Dock="Right" Width="42" TextAlignment="Right" VerticalAlignment="Center" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13" Foreground="#F2F2F0" Text="50 %"/>
            <Slider x:Name="LedSlider" DockPanel.Dock="Right" Style="{StaticResource PswSlider}" Width="200" Minimum="0" Maximum="100" Value="50" SmallChange="1" LargeChange="10" VerticalAlignment="Center" Margin="12,0,10,0"/>
            <TextBlock DockPanel.Dock="Right" Text="Brightness" FontSize="12.5" Foreground="#9A9A95" VerticalAlignment="Center"/>
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
              <TextBlock Style="{StaticResource Cap}" Text="CONSOLE LIGHT" VerticalAlignment="Center" Margin="0,0,14,0"/>
              <TextBlock x:Name="LedName" Text="Ice blue" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" VerticalAlignment="Center"/>
            </StackPanel>
          </DockPanel>
          <!-- v1.8.4: Mix is a preview sphere icon, separate from the presets: presets left, divider, the sphere icon -->
          <DockPanel Margin="0,10,0,0">
            <Button x:Name="LedMix" DockPanel.Dock="Right" Width="34" Height="34" Cursor="Hand" ToolTip="Mix your own colour" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button"><Grid Background="Transparent"><Ellipse x:Name="H" Stroke="#8A8A85" StrokeThickness="1.5" Opacity="0"/><ContentPresenter/></Grid>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="H" Property="Opacity" Value="1"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>
              <Grid Width="34" Height="34">
                <Ellipse x:Name="LedMixIcon" Width="26" Height="26"/>
                <Ellipse x:Name="LedMixRing" Width="34" Height="34" Stroke="$Blue" StrokeThickness="2" Visibility="Collapsed"/>
              </Grid>
            </Button>
            <Border DockPanel.Dock="Right" Width="1" Background="#3A3A3A" Margin="12,4,12,4"/>
            <UniformGrid Columns="5">
            <Button x:Name="LedBlue" Style="{StaticResource Btn}" Height="30" Padding="6,0" FontSize="12" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#3A86E0" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Blue" VerticalAlignment="Center"/></StackPanel></Button>
            <Button x:Name="LedWhite" Style="{StaticResource Btn}" Height="30" Padding="6,0" FontSize="12" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#F2F2F0" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="White" VerticalAlignment="Center"/></StackPanel></Button>
            <Button x:Name="LedAmber" Style="{StaticResource Btn}" Height="30" Padding="6,0" FontSize="12" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#E8A33D" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Amber" VerticalAlignment="Center"/></StackPanel></Button>
            <Button x:Name="LedIce" Style="{StaticResource Btn}" Height="30" Padding="6,0" FontSize="12" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#9ED8FF" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Ice blue" VerticalAlignment="Center"/></StackPanel></Button>
            <Button x:Name="LedPurple" Style="{StaticResource Btn}" Height="30" Padding="6,0" FontSize="12"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#A970FF" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Purple" VerticalAlignment="Center"/></StackPanel></Button>
            </UniformGrid>
          </DockPanel>
          <Popup x:Name="LedMixPop" PlacementTarget="{Binding ElementName=LedMix}" Placement="Bottom" VerticalOffset="8" StaysOpen="False" AllowsTransparency="True" PopupAnimation="Fade">
            <Border Background="#242424" BorderBrush="#3A3A3A" BorderThickness="1" CornerRadius="8" Padding="18,14,18,16" Margin="0,0,6,6">
              <Border.Effect><DropShadowEffect BlurRadius="14" ShadowDepth="3" Opacity="0.45"/></Border.Effect>
              <StackPanel Width="200">
                <TextBlock Text="Mix your own colour" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0" Margin="0,0,0,12"/>
                <Grid Width="180" Height="180" HorizontalAlignment="Center">
                  <Ellipse x:Name="LedSphere" Width="180" Height="180" Cursor="Hand"/>
                  <Canvas x:Name="LedSphereCanvas" Width="180" Height="180" IsHitTestVisible="False">
                    <Ellipse x:Name="LedKnob" Width="16" Height="16" Stroke="#FFFFFF" StrokeThickness="2.5"><Ellipse.Effect><DropShadowEffect BlurRadius="4" ShadowDepth="0" Opacity="0.8"/></Ellipse.Effect></Ellipse>
                  </Canvas>
                </Grid>
                <UniformGrid Columns="3" Margin="0,12,0,0">
                  <StackPanel HorizontalAlignment="Center"><TextBlock Text="Blue" FontSize="11" Foreground="#3A86E0" HorizontalAlignment="Center"/><TextBlock x:Name="LedMixB" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" HorizontalAlignment="Center"/></StackPanel>
                  <StackPanel HorizontalAlignment="Center"><TextBlock Text="White" FontSize="11" Foreground="#D8D8D4" HorizontalAlignment="Center"/><TextBlock x:Name="LedMixW" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" HorizontalAlignment="Center"/></StackPanel>
                  <StackPanel HorizontalAlignment="Center"><TextBlock Text="Amber" FontSize="11" Foreground="#E8A33D" HorizontalAlignment="Center"/><TextBlock x:Name="LedMixA" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" HorizontalAlignment="Center"/></StackPanel>
                </UniformGrid>
              </StackPanel>
            </Border>
          </Popup>
        </StackPanel>
      </Border>
      <Border Grid.Row="3" Style="{StaticResource Card}" Padding="16,10">
        <Grid>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <DockPanel Margin="0,0,0,8">
            <Border DockPanel.Dock="Right" Background="#181818" BorderBrush="#2E2E2E" BorderThickness="1" CornerRadius="6" Padding="3" VerticalAlignment="Center">
              <StackPanel Orientation="Horizontal">
                <Button x:Name="FanDefault" Style="{StaticResource Primary}" Content="Default" Height="26" Padding="12,0" FontSize="12" Margin="0,0,3,0"/>
                <Button x:Name="FanCustom" Style="{StaticResource Btn}" Content="Custom" Height="26" Padding="12,0" FontSize="12"/>
              </StackPanel>
            </Border>
            <StackPanel VerticalAlignment="Center">
              <TextBlock Style="{StaticResource Cap}" Text="FAN CURVE" VerticalAlignment="Center"/>
              <TextBlock x:Name="FanHint" FontSize="12" Foreground="#8A8A85" Margin="0,3,0,0" Visibility="Hidden" Text="Leftclick: Add Point (max. 8), Rightclick: Remove Point"/>
            </StackPanel>
          </DockPanel>
          <Border x:Name="FanProfileBar" Grid.Row="1" MinHeight="36" Background="#181818" BorderBrush="#2C2C2C" BorderThickness="1" CornerRadius="6" Padding="8,5" Margin="0,0,0,8" Visibility="Hidden">
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="8,0,0,0">
                <Button x:Name="FanProfRename" Style="{StaticResource Btn}" Content="Rename" Height="24" Padding="10,0" FontSize="11.5" Visibility="Collapsed"/>
                <Button x:Name="FanProfDelete" Style="{StaticResource Btn}" Content="Delete" Height="24" Padding="10,0" FontSize="11.5" Margin="6,0,0,0" Visibility="Collapsed"/>
              </StackPanel>
              <WrapPanel Orientation="Horizontal" VerticalAlignment="Center">
                <WrapPanel x:Name="FanProfList" Orientation="Horizontal" VerticalAlignment="Center"/>
                <Button x:Name="FanProfAdd" Style="{StaticResource Btn}" Content="+ New profile" Height="24" Padding="10,0" FontSize="11.5" Foreground="#BBD6F7" Background="#1D2B3D" BorderBrush="#345075"/>
              </WrapPanel>
            </DockPanel>
          </Border>
          <Border Grid.Row="2" Background="#161616" BorderBrush="#2C2C2C" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,0,0,6">
            <Canvas x:Name="FanCanvas" Background="Transparent" ClipToBounds="True" Cursor="Arrow"/>
          </Border>
          <DockPanel x:Name="FanFooter" Grid.Row="3" MinHeight="34" Margin="0,4,0,0" Visibility="Hidden">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <Button x:Name="FanApply" Style="{StaticResource Primary}" Content="Apply" Margin="0,0,8,0" Visibility="Hidden"/>
              <Button x:Name="FanReset" Style="{StaticResource Btn}" Content="Reset" Visibility="Hidden"/>
            </StackPanel>
            <TextBlock x:Name="PwrStatus" FontSize="12.5" Foreground="#9A9A95" VerticalAlignment="Center" Text=""/>
          </DockPanel>
        </Grid>
      </Border>
    </Grid>
    <!-- health -->
    <Grid x:Name="PageHealth" Visibility="Collapsed">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="FixNow" Style="{StaticResource Btn}" IsEnabled="False" Margin="0,0,10,0" Content="Troubleshoot"/>
          <Button x:Name="CheckNow" Style="{StaticResource Primary}" Content="Check now"/>
        </StackPanel>
        <TextBlock Text="Health" Style="{StaticResource Head}"/></DockPanel>
      <TextBlock x:Name="HealthSub" Grid.Row="1" FontSize="13" Foreground="#9A9A95" Margin="0,6,0,14" TextWrapping="Wrap"/>
      <Border Grid.Row="2" Style="{StaticResource Card}" Padding="16,4">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <ScrollViewer.Resources><Style TargetType="ScrollBar"><Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Template"><Setter.Value>
            <ControlTemplate TargetType="ScrollBar"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template>
              <ControlTemplate TargetType="Thumb"><Border Background="#3C3C3C" CornerRadius="4" Margin="0,4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></ControlTemplate>
          </Setter.Value></Setter></Style></ScrollViewer.Resources>
          <StackPanel x:Name="HealthList" Margin="0,0,12,0"/></ScrollViewer></Border>
    </Grid>
    <!-- tools -->
    <Grid x:Name="PageTools" Visibility="Collapsed">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <TextBlock Text="Tools" Style="{StaticResource Head}" Margin="0,0,0,14"/>
      <ScrollViewer Grid.Row="1" x:Name="ToolsScroll" VerticalScrollBarVisibility="Auto">
        <ScrollViewer.Resources><Style TargetType="ScrollBar"><Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Template"><Setter.Value>
          <ControlTemplate TargetType="ScrollBar"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template>
            <ControlTemplate TargetType="Thumb"><Border Background="#3C3C3C" CornerRadius="4" Margin="0,4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></ControlTemplate>
        </Setter.Value></Setter></Style></ScrollViewer.Resources>
        <StackPanel Margin="0,0,10,0">
          <Border Style="{StaticResource Card}"><StackPanel x:Name="ToolsHelp"/></Border>
          <Border Style="{StaticResource Card}" Padding="22,14" Margin="0,12,0,0">
            <DockPanel>
              <CheckBox x:Name="ToolAutostart" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center" Margin="16,0,0,0"/>
              <StackPanel><TextBlock Text="Start with Windows" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0"/>
                <TextBlock FontSize="12.5" Foreground="#9A9A95" TextWrapping="Wrap" Text="Open the PSWloader Dashboard in front when you sign in. Closing it keeps it running in the notification area, where it keeps checking PSWloader and notifies you of problems."/></StackPanel>
            </DockPanel>
          </Border>
          <Border Style="{StaticResource Card}" Padding="20,14" Margin="0,12,0,4">
            <StackPanel>
              <Button x:Name="ToolsTweaksToggle" Cursor="Hand" Focusable="False" Background="Transparent" BorderThickness="0" Padding="0" HorizontalContentAlignment="Stretch">
                <Button.Template><ControlTemplate TargetType="Button"><Border Background="Transparent"><ContentPresenter/></Border></ControlTemplate></Button.Template>
                <DockPanel>
                  <TextBlock x:Name="ToolsTweaksArrow" DockPanel.Dock="Right" Text="&#x25B8;" FontSize="15" Foreground="#9A9A95" VerticalAlignment="Center"/>
                  <TextBlock x:Name="ToolsTweaksStatus" DockPanel.Dock="Right" FontSize="12" Foreground="#8FB8EC" VerticalAlignment="Center" Margin="0,0,12,0" Visibility="Collapsed"/>
                  <StackPanel>
                    <TextBlock Text="Windows tweaks" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/>
                    <TextBlock Text="Explorer, context menu, taskbar and appearance options" FontSize="12" Foreground="#8A8A85" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
              </Button>
              <StackPanel x:Name="ToolsTweaksBody" Visibility="Collapsed" Margin="0,12,0,0">
                <Border Height="1" Background="#2E2E2E" Margin="0,0,0,2"/>
                <StackPanel x:Name="ToolsTweaks"/>
              </StackPanel>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>
    </Grid>
    <!-- updates -->
    <StackPanel x:Name="PageUpdates" Visibility="Collapsed">
      <TextBlock Text="Updates" Style="{StaticResource Head}" Margin="0,0,0,14"/>
      <Border Style="{StaticResource Card}" Padding="22,18">
        <StackPanel>
          <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <StackPanel><TextBlock Style="{StaticResource Cap}" Text="INSTALLED"/><TextBlock x:Name="UpdInstalled" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="20" Foreground="#F2F2F0" Margin="0,4,0,0"/><TextBlock x:Name="UpdFirmware" FontSize="12.5" Foreground="#9A9A95" Margin="0,2,0,0"/></StackPanel>
            <StackPanel Grid.Column="1"><TextBlock x:Name="UpdLatestCap" Style="{StaticResource Cap}" Text="LATEST RELEASE"/><TextBlock x:Name="UpdLatest" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="20" Foreground="#F2F2F0" Margin="0,4,0,0" Text="-"/><TextBlock x:Name="UpdLatestDate" FontSize="12.5" Foreground="#9A9A95" Margin="0,2,0,0"/></StackPanel>
          </Grid>
          <TextBlock x:Name="UpdState" FontSize="13.5" Foreground="#DADAD5" Margin="0,18,0,16" TextWrapping="Wrap" Text="Look for a new PSWloader release on GitHub."/>
          <!-- v1.9 (PSWloader v1.3.2): the update runs in this window - download progress, the question, the result after the restart -->
          <StackPanel x:Name="UpdProg" Visibility="Collapsed" Margin="0,0,0,16">
            <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="58"/></Grid.ColumnDefinitions>
              <Border Height="10" CornerRadius="5" Background="#2E2E2E" VerticalAlignment="Center"><Grid x:Name="UpdTrack" ClipToBounds="True"><Border x:Name="UpdBar" HorizontalAlignment="Left" Width="0" CornerRadius="5" Background="$Blue"/></Grid></Border>
              <TextBlock x:Name="UpdPct" Grid.Column="1" Text="0 %" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0" HorizontalAlignment="Right" VerticalAlignment="Center"/></Grid>
            <TextBlock x:Name="UpdProgText" FontSize="12.5" Foreground="#9A9A95" Margin="0,8,0,0" TextWrapping="Wrap"/>
          </StackPanel>
          <Border x:Name="UpdAsk" Visibility="Collapsed" Background="#1D2B3D" BorderBrush="$Blue" BorderThickness="1" CornerRadius="10" Padding="18,14" Margin="0,0,0,16">
            <StackPanel>
              <TextBlock x:Name="UpdAskHead" Text="The update is downloaded" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="15.5" Foreground="#FFFFFF"/>
              <TextBlock x:Name="UpdAskText" FontSize="12.5" Foreground="#C9D6E6" Margin="0,6,0,0" TextWrapping="Wrap" Text="Start update: the screen switches to the update view, keyboard and mouse pause, and the console restarts by itself when the update is installed. Save your work first."/>
            </StackPanel>
          </Border>
          <Border x:Name="UpdElfWarn" Visibility="Collapsed" Background="#332614" BorderBrush="#E5A038" BorderThickness="1.5" CornerRadius="10" Padding="18,14" Margin="0,0,0,16">
            <StackPanel>
              <TextBlock x:Name="UpdElfWarnHead" Text="PSWloader.elf update required" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="15.5" Foreground="#FFD166"/>
              <TextBlock x:Name="UpdElfWarnText" FontSize="12.5" Foreground="#F5E6C8" Margin="0,6,0,0" TextWrapping="Wrap"/>
              <Button x:Name="UpdElfOpen" Style="{StaticResource Btn}" HorizontalAlignment="Left" Content="Open releases" Margin="0,12,0,0"/>
            </StackPanel>
          </Border>
          <Border x:Name="UpdResult" Visibility="Collapsed" Background="#1E2A20" BorderBrush="#4E9A58" BorderThickness="1" CornerRadius="10" Padding="18,14" Margin="0,0,0,16">
            <StackPanel>
              <TextBlock x:Name="UpdResultHead" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="15.5" Foreground="#FFFFFF"/>
              <TextBlock x:Name="UpdResultText" FontSize="12.5" Foreground="#CFE3D2" Margin="0,6,0,0" TextWrapping="Wrap"/>
              <Button x:Name="UpdNews" Style="{StaticResource Primary}" HorizontalAlignment="Left" Content="What's new" Margin="0,12,0,0" Visibility="Collapsed"/>
            </StackPanel>
          </Border>
          <StackPanel Orientation="Horizontal">
            <Button x:Name="UpdCheck" Style="{StaticResource Primary}" Content="Check for updates"/>
            <Button x:Name="UpdInstall" Style="{StaticResource Btn}" Content="Download update" Margin="10,0,0,0" IsEnabled="False"/>
          </StackPanel>
          <TextBlock FontSize="12" Foreground="#7A7A75" Margin="0,14,0,0" TextWrapping="Wrap" Text="Updates install without an administrator prompt. The package comes straight from the PSWloader releases on GitHub and is checked before it is installed."/>
        </StackPanel>
      </Border>
      <Border Style="{StaticResource Card}" Padding="22,14" Margin="0,12,0,0">
        <DockPanel>
          <CheckBox x:Name="UpdAuto" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center" Margin="16,0,0,0"/>
          <StackPanel><TextBlock Text="Automatic update check" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0"/>
            <TextBlock FontSize="12.5" Foreground="#9A9A95" TextWrapping="Wrap" Text="Look for a new PSWloader release at every sign-in and offer it. When this is off, look for updates here."/></StackPanel>
        </DockPanel>
      </Border>
      <Border Style="{StaticResource Card}" Padding="22,14" Margin="0,12,0,0">
        <DockPanel>
          <CheckBox x:Name="UpdBeta" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center" Margin="16,0,0,0"/>
          <StackPanel><TextBlock Text="Pre-releases" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0"/>
            <TextBlock FontSize="12.5" Foreground="#9A9A95" TextWrapping="Wrap" Text="Also offer pre-releases. They are experimental: drivers can stop working or your installation can be damaged. Use them at your own risk. The newest version is always offered - a newer stable release wins over an older pre-release."/></StackPanel>
        </DockPanel>
      </Border>
    </StackPanel>
    <!-- support (v1.7): a page of the Dashboard, opened by "Support project" in the sidebar -->
    <Grid x:Name="PageSupport" Visibility="Collapsed">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <TextBlock Text="Support PSWloader" Style="{StaticResource Head}" Margin="0,0,0,14"/>
      <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
        <ScrollViewer.Resources><Style TargetType="ScrollBar"><Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Template"><Setter.Value>
          <ControlTemplate TargetType="ScrollBar"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template>
            <ControlTemplate TargetType="Thumb"><Border Background="#3C3C3C" CornerRadius="4" Margin="0,4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></ControlTemplate>
        </Setter.Value></Setter></Style></ScrollViewer.Resources>
        <StackPanel Margin="0,0,10,0">
          <Border Style="{StaticResource Card}" Padding="22,20">
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel Margin="0,0,28,0">
                <TextBlock FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="18" Foreground="#F2F2F0" TextWrapping="Wrap" Text="Thank you for wanting to support PSWloader!"/>
                <TextBlock FontSize="13.5" LineHeight="21" Foreground="#DADAD5" TextWrapping="Wrap" Margin="0,10,0,0"
                           Text="PSWloader is a personal project without commercial purpose, built in my free time. If you enjoy using it, a contribution on Buy Me a Coffee is a great way to say thanks and helps the project keep going."/>
                <Border Background="#1B2636" BorderBrush="#2A4466" BorderThickness="1" CornerRadius="10" Padding="16,12" Margin="0,16,0,0">
                  <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#x2665;" Foreground="#E5534B" FontSize="16" Margin="0,0,12,0" VerticalAlignment="Top"/>
                    <TextBlock Grid.Column="1" FontSize="13.5" LineHeight="21" Foreground="#DADAD5" TextWrapping="Wrap"
                               Text="Every supporter will be listed in the Dashboard and in the update notes of future releases - with the name you use on Buy Me a Coffee."/></Grid>
                </Border>
                <TextBlock FontSize="13.5" Foreground="#9A9A95" TextWrapping="Wrap" Margin="0,16,0,12" Text="Open the page with the button, or scan the code with your phone."/>
                <Button x:Name="SupportOpen" Style="{StaticResource Btn}" HorizontalAlignment="Left" Background="#FFDD00" BorderBrush="#FFDD00" Foreground="#1B1B1B" Content="Open Buy Me a Coffee"/>
              </StackPanel>
              <Border Grid.Column="1" VerticalAlignment="Top" Background="#242424" BorderBrush="#333333" BorderThickness="1" CornerRadius="12" Padding="12,12,12,8">
                <StackPanel>
                  <Border Background="White" CornerRadius="6" Padding="10"><Image x:Name="SupportQr" Width="138" Height="138" RenderOptions.BitmapScalingMode="NearestNeighbor"/></Border>
                  <TextBlock Text="Scan with Phone" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13" Foreground="#B4B4AE" HorizontalAlignment="Center" Margin="0,8,0,0"/>
                </StackPanel>
              </Border>
            </Grid>
          </Border>
          <Border Style="{StaticResource Card}" Padding="20,14" Margin="0,12,0,0">
            <DockPanel>
              <Button x:Name="SupportDiscord" DockPanel.Dock="Right" Style="{StaticResource Btn}" Height="30" FontSize="12.5" Padding="14,0" VerticalAlignment="Center" Margin="16,0,0,0" Background="#232534" BorderBrush="#3C426B" Foreground="#E4E6F2" ToolTip="Join the PSWloader Discord community">
                <StackPanel Orientation="Horizontal">
                  <Viewbox Width="15" Height="12" Margin="0,0,7,0" VerticalAlignment="Center"><Canvas Width="24" Height="24"><Path Fill="#7986FA" Data="M20.317 4.3698a19.7913 19.7913 0 00-4.8851-1.5152.0741.0741 0 00-.0785.0371c-.211.3753-.4447.8648-.6083 1.2495-1.8447-.2762-3.68-.2762-5.4868 0-.1636-.3933-.4058-.8742-.6177-1.2495a.077.077 0 00-.0785-.037 19.7363 19.7363 0 00-4.8852 1.515.0699.0699 0 00-.0321.0277C.5334 9.0458-.319 13.5799.0992 18.0578a.0824.0824 0 00.0312.0561c2.0528 1.5076 4.0413 2.4228 5.9929 3.0294a.0777.0777 0 00.0842-.0276c.4616-.6304.8731-1.2952 1.226-1.9942a.076.076 0 00-.0416-.1057c-.6528-.2476-1.2743-.5495-1.8722-.8923a.077.077 0 01-.0076-.1277c.1258-.0943.2517-.1923.3718-.2914a.0743.0743 0 01.0776-.0105c3.9278 1.7933 8.18 1.7933 12.0614 0a.0739.0739 0 01.0785.0095c.1202.099.246.1981.3728.2924a.077.077 0 01-.0066.1276 12.2986 12.2986 0 01-1.873.8914.0766.0766 0 00-.0407.1067c.3604.698.7719 1.3628 1.225 1.9932a.076.076 0 00.0842.0286c1.961-.6067 3.9495-1.5219 6.0023-3.0294a.077.077 0 00.0313-.0552c.5004-5.177-.8382-9.6739-3.5485-13.6604a.061.061 0 00-.0312-.0286zM8.02 15.3312c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9555-2.4189 2.157-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.9555 2.4189-2.1569 2.4189zm7.9748 0c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9554-2.4189 2.1569-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.946 2.4189-2.1568 2.4189Z"/></Canvas></Viewbox>
                  <TextBlock Text="Discord" VerticalAlignment="Center"/>
                </StackPanel>
              </Button>
              <StackPanel VerticalAlignment="Center">
                <TextBlock Text="Community" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0"/>
                <TextBlock Text="Join the PSWloader Discord for help, testing, and updates." FontSize="12.5" Foreground="#9A9A95" Margin="0,2,0,0" TextWrapping="Wrap"/>
              </StackPanel>
            </DockPanel>
          </Border>
          <TextBlock FontSize="12" Foreground="#8C8C87" TextWrapping="Wrap" Margin="4,12,4,4">
            <Run Text="Thanks to our Supporters!: " Foreground="#B4B4AE" FontWeight="SemiBold"/><Run Text="melongasoil, nolla58, blackie chan, Raiyan Hussain, the_mentoe, W, Davuuud, Matrixburn"/><Run Text=" &amp; all other supporters"/>
          </TextBlock>
        </StackPanel>
      </ScrollViewer>
    </Grid>
    <!-- v1.9.2: "What's new" - a page of the Dashboard (no window); the cards come from psw-welcome.ps1 -NewsJson -->
    <StackPanel x:Name="PageWhatsNew" Visibility="Collapsed">
      <StackPanel Orientation="Horizontal" Margin="0,0,0,14">
        <TextBlock Text="What's new in PSWloader" Style="{StaticResource Head}" Margin="0"/>
        <Border Background="$Blue" CornerRadius="12" Padding="10,2" Margin="12,2,0,0" VerticalAlignment="Center">
          <TextBlock x:Name="NewsVer" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#FFFFFF"/>
        </Border>
      </StackPanel>
      <Border Style="{StaticResource Card}" Padding="22,20">
        <StackPanel>
          <StackPanel x:Name="NewsCards"/>
        </StackPanel>
      </Border>
    </StackPanel>
    <!-- v1.8.8: confirmation for the "All 40 GPU units" switch - a page in the window like Support, not a popup -->
    <StackPanel x:Name="PageCu" Visibility="Collapsed">
      <TextBlock x:Name="CuHead" Style="{StaticResource Head}" Margin="0,0,0,14"/>
      <Border Style="{StaticResource Card}" Padding="26,24">
        <StackPanel>
          <TextBlock x:Name="CuIntro" FontSize="13.5" LineHeight="21" Foreground="#DADAD5" TextWrapping="Wrap"/>
          <Border x:Name="CuRisk" Background="#2A2418" BorderBrush="#5C4A22" BorderThickness="1" CornerRadius="10" Padding="16,12" Margin="0,18,0,0">
            <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <TextBlock Text="&#x26A0;" Foreground="#E8A33D" FontSize="16" Margin="0,0,12,0" VerticalAlignment="Top"/>
              <TextBlock Grid.Column="1" FontSize="13.5" LineHeight="21" Foreground="#DADAD5" TextWrapping="Wrap"
                         Text="The extra units were switched off for a reason and may be faulty on your console. Games can then show picture errors, crash or freeze. If a start with all units does not finish, PSWloader turns the setting off again by itself."/></Grid>
          </Border>
          <TextBlock x:Name="CuFoot" FontSize="13.5" LineHeight="21" Foreground="#9A9A95" TextWrapping="Wrap" Margin="0,18,0,18"/>
          <StackPanel Orientation="Horizontal">
            <Button x:Name="CuRestart" Style="{StaticResource Btn}" Background="$Blue" BorderBrush="$Blue" Foreground="#FFFFFF" Content="Restart now"/>
            <Button x:Name="CuCancel" Style="{StaticResource Btn}" Margin="12,0,0,0" Content="Close"/>
          </StackPanel>
        </StackPanel>
      </Border>
    </StackPanel>
    <!-- v1.3.4-r7: Dedicated GPU memory (VRAM) page inside the Dashboard window (native PageCu style, no popup; 1.0..8.0 GB in 0.5 GB steps) -->
    <!-- v1.9.11: troubleshooting report integrated directly as a Dashboard page (no floating popup, full width, no clipped text) -->
    <Grid x:Name="PageFixReport" Visibility="Collapsed">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <StackPanel Grid.Row="0" Margin="0,0,0,14">
        <TextBlock x:Name="FixRepHead" Style="{StaticResource Head}" Margin="0,0,0,6" TextWrapping="Wrap"/>
        <TextBlock x:Name="FixRepSub" FontSize="13.5" LineHeight="20" Foreground="#9A9A95" TextWrapping="Wrap"/>
      </StackPanel>
      <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="0,0,6,0">
        <StackPanel x:Name="FixRepCards"/>
      </ScrollViewer>
      <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,16,0,0">
        <Button x:Name="FixRepRestart" Style="{StaticResource Btn}" Background="$Blue" BorderBrush="$Blue" Foreground="#FFFFFF" Content="Restart now" Margin="0,0,12,0" Visibility="Collapsed"/>
        <Button x:Name="FixRepOpen" Style="{StaticResource Btn}" Content="Open report" Margin="0,0,12,0"/>
        <Button x:Name="FixRepClose" Style="{StaticResource Btn}" Content="Close"/>
      </StackPanel>
    </Grid>
    <!-- controller (DualSense status, lightbar RGB & desktop control - clean minimalist Dashboard style) -->
    <Grid x:Name="PageController" Visibility="Collapsed">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <DockPanel Margin="0,0,0,12">
        <Border DockPanel.Dock="Right" Background="#1F1F1F" BorderBrush="#303030" BorderThickness="1" CornerRadius="14" Padding="12,5" VerticalAlignment="Center">
          <StackPanel Orientation="Horizontal">
            <Ellipse x:Name="CtrlStatusDot" Width="7" Height="7" Fill="#7A7A75" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <TextBlock x:Name="CtrlStatusText" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#E6E6E2" VerticalAlignment="Center" Text="Not connected"/>
          </StackPanel>
        </Border>
        <TextBlock Text="Controller" Style="{StaticResource Head}"/>
      </DockPanel>
      <!-- Live status strip (matches Overview Facts card) -->
      <Border Grid.Row="1" Style="{StaticResource Card}" Padding="16,12" Margin="0,0,0,12">
        <UniformGrid Rows="1">
          <StackPanel>
            <TextBlock Style="{StaticResource Cap}" Text="STATUS"/>
            <StackPanel Orientation="Horizontal" Margin="0,4,0,0">
              <Ellipse x:Name="CtrlFactDot" Width="7" Height="7" Fill="#7A7A75" VerticalAlignment="Center" Margin="0,1,7,0"/>
              <TextBlock x:Name="CtrlFactState" Text="Disconnected" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0" VerticalAlignment="Center"/>
            </StackPanel>
          </StackPanel>
          <StackPanel>
            <TextBlock Style="{StaticResource Cap}" Text="CONNECTION"/>
            <TextBlock x:Name="CtrlFactConn" Text="-" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0" Margin="0,4,0,0"/>
          </StackPanel>
          <StackPanel>
            <TextBlock Style="{StaticResource Cap}" Text="BATTERY"/>
            <StackPanel Orientation="Horizontal" Margin="0,4,0,0">
              <TextBlock x:Name="CtrlFactBat" Text="-" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0" VerticalAlignment="Center"/>
              <TextBlock x:Name="CtrlFactBolt" Text=" &#x26A1;" FontFamily="Segoe UI Symbol, Segoe UI" FontSize="13.5" Foreground="#E8A33D" VerticalAlignment="Center" Visibility="Collapsed"/>
              <TextBlock x:Name="CtrlFactChg" Text="Charging" FontSize="12" Foreground="#9A9A95" VerticalAlignment="Center" Margin="4,0,0,0" Visibility="Collapsed"/>
            </StackPanel>
            <Border Background="#2D2D2D" Height="3" CornerRadius="1.5" Margin="0,6,24,0" HorizontalAlignment="Stretch">
              <Border x:Name="CtrlBatBar" Background="#3A86E0" Height="3" CornerRadius="1.5" HorizontalAlignment="Left" Width="0"/>
            </Border>
          </StackPanel>
        </UniformGrid>
      </Border>
      <ScrollViewer x:Name="CtrlScroll" Grid.Row="2" VerticalScrollBarVisibility="Auto">
        <ScrollViewer.Resources><Style TargetType="ScrollBar"><Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Template"><Setter.Value>
          <ControlTemplate TargetType="ScrollBar"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template>
            <ControlTemplate TargetType="Thumb"><Border Background="#3C3C3C" CornerRadius="4" Margin="0,4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></ControlTemplate>
        </Setter.Value></Setter></Style></ScrollViewer.Resources>
        <StackPanel Margin="0,0,10,0">
          <!-- Card 1: Lightbar (matches Console Light & Fan Curve card styling) -->
          <Border Style="{StaticResource Card}" Padding="16,14" Margin="0,0,0,12">
            <StackPanel>
              <DockPanel Margin="0,0,0,12">
                <Border DockPanel.Dock="Right" Background="#181818" BorderBrush="#2E2E2E" BorderThickness="1" CornerRadius="6" Padding="3" VerticalAlignment="Center">
                  <StackPanel Orientation="Horizontal">
                    <Button x:Name="CtrlModeDefault" Style="{StaticResource Primary}" Content="Default" Height="26" Padding="12,0" FontSize="12" Margin="0,0,3,0"/>
                    <Button x:Name="CtrlModeStatic" Style="{StaticResource Btn}" Content="Static" Height="26" Padding="12,0" FontSize="12" Margin="0,0,3,0"/>
                    <Button x:Name="CtrlModeFlow" Style="{StaticResource Btn}" Content="RGB Flow" Height="26" Padding="12,0" FontSize="12"/>
                  </StackPanel>
                </Border>
                <StackPanel VerticalAlignment="Center">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Style="{StaticResource Cap}" Text="LIGHTBAR" VerticalAlignment="Center" Margin="0,0,12,0"/>
                    <Border x:Name="CtrlPreviewDot" Width="10" Height="10" CornerRadius="5" Background="#32C3FF" BorderBrush="#44FFFFFF" BorderThickness="1" VerticalAlignment="Center" Margin="0,0,6,0"/>
                    <TextBlock x:Name="CtrlHexText" Text="#32C3FF" FontFamily="Consolas, Segoe UI" FontSize="12" Foreground="#B4B4AE" VerticalAlignment="Center"/>
                  </StackPanel>
                  <TextBlock x:Name="CtrlModeHint" Text="Synced live with the PS5 Console Light (Ice blue default)." FontSize="12" Foreground="#8A8A85" Margin="0,3,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </DockPanel>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="20"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <!-- Clean circular RGB spectrum wheel (matches LedSphere on Power & Fan) -->
                <Grid Grid.Column="0" Width="156" Height="156" VerticalAlignment="Center">
                  <Ellipse x:Name="CtrlWheel" Width="156" Height="156" Cursor="Hand" Stroke="#343434" StrokeThickness="1"/>
                  <Canvas x:Name="CtrlWheelCanvas" Width="156" Height="156" IsHitTestVisible="False">
                    <Ellipse x:Name="CtrlWheelKnob" Width="14" Height="14" Stroke="#FFFFFF" StrokeThickness="2">
                      <Ellipse.Effect><DropShadowEffect BlurRadius="4" ShadowDepth="0" Opacity="0.8"/></Ellipse.Effect>
                    </Ellipse>
                  </Canvas>
                </Grid>
                <!-- Right controls: neutral preset pills, brightness, flow speed -->
                <StackPanel Grid.Column="2" VerticalAlignment="Center">
                  <UniformGrid Columns="4" Margin="0,0,-6,12">
                    <Button x:Name="CtrlSwIce" Tag="#32C3FF" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,6"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#32C3FF" Margin="0,0,6,0"/><TextBlock Text="Ice blue"/></StackPanel></Button>
                    <Button x:Name="CtrlSwBlue" Tag="#0055FF" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,6"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#0055FF" Margin="0,0,6,0"/><TextBlock Text="Blue"/></StackPanel></Button>
                    <Button x:Name="CtrlSwWhite" Tag="#F0F4FF" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,6"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#F0F4FF" Margin="0,0,6,0"/><TextBlock Text="White"/></StackPanel></Button>
                    <Button x:Name="CtrlSwPurple" Tag="#A955FF" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,6"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#A955FF" Margin="0,0,6,0"/><TextBlock Text="Purple"/></StackPanel></Button>
                    <Button x:Name="CtrlSwCyan" Tag="#00E5D4" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#00E5D4" Margin="0,0,6,0"/><TextBlock Text="Cyan"/></StackPanel></Button>
                    <Button x:Name="CtrlSwGreen" Tag="#2ED573" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#2ED573" Margin="0,0,6,0"/><TextBlock Text="Green"/></StackPanel></Button>
                    <Button x:Name="CtrlSwGold" Tag="#E8A33D" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#E8A33D" Margin="0,0,6,0"/><TextBlock Text="Amber"/></StackPanel></Button>
                    <Button x:Name="CtrlSwRed" Tag="#E84152" Style="{StaticResource Btn}" Height="28" Padding="6,0" FontSize="11.5" Margin="0,0,6,0"><StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#E84152" Margin="0,0,6,0"/><TextBlock Text="Red"/></StackPanel></Button>
                  </UniformGrid>
                  <DockPanel Margin="0,0,0,10">
                    <TextBlock x:Name="CtrlBrightPct" DockPanel.Dock="Right" Width="44" TextAlignment="Right" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" Text="100 %" VerticalAlignment="Center"/>
                    <TextBlock DockPanel.Dock="Left" Width="110" Text="Brightness" FontSize="12.5" Foreground="#9A9A95" VerticalAlignment="Center"/>
                    <Slider x:Name="CtrlBrightSlider" Style="{StaticResource PswSlider}" Minimum="0" Maximum="100" Value="100" SmallChange="1" LargeChange="10" VerticalAlignment="Center" Margin="8,0,10,0"/>
                  </DockPanel>
                  <DockPanel x:Name="CtrlSpeedRow">
                    <TextBlock x:Name="CtrlSpeedPct" DockPanel.Dock="Right" Width="44" TextAlignment="Right" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" Text="40 %" VerticalAlignment="Center"/>
                    <TextBlock DockPanel.Dock="Left" Width="110" Text="RGB Flow speed" FontSize="12.5" Foreground="#9A9A95" VerticalAlignment="Center"/>
                    <Slider x:Name="CtrlSpeedSlider" Style="{StaticResource PswSlider}" Minimum="1" Maximum="100" Value="40" SmallChange="1" LargeChange="10" VerticalAlignment="Center" Margin="8,0,10,0"/>
                  </DockPanel>
                  <TextBlock x:Name="CtrlSpeedHint" Text="Smooth continuous transition across the full RGB spectrum." FontSize="11.5" Foreground="#7A7A75" Margin="0,4,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </Grid>
            </StackPanel>
          </Border>
          <!-- Card 2: Windows Desktop Control (matches Performance Overlay card style) -->
          <Border Style="{StaticResource Card}" Padding="16,14" Margin="0,0,0,12">
            <StackPanel>
              <DockPanel Margin="0,0,0,10">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="14,0,0,0">
                  <TextBlock x:Name="CtrlDesktopState" Text="Active" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#8A8A85" VerticalAlignment="Center" Margin="0,0,12,0"/>
                  <CheckBox x:Name="CtrlDesktopToggle" Style="{StaticResource Switch}" IsChecked="True" VerticalAlignment="Center"/>
                </StackPanel>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock Style="{StaticResource Cap}" Text="WINDOWS DESKTOP CONTROL"/>
                  <TextBlock Text="Control Windows with Touchpad, Sticks and Buttons. Pauses automatically in games and whenever external controller software (DS4Windows, DSX, DualSenseX, reWASD) is running." FontSize="12" Foreground="#8A8A85" TextWrapping="Wrap" Margin="0,3,0,0"/>
                </StackPanel>
              </DockPanel>
              <DockPanel Margin="0,0,0,12">
                <TextBlock x:Name="CtrlSensPct" DockPanel.Dock="Right" Width="44" TextAlignment="Right" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#F2F2F0" Text="100 %" VerticalAlignment="Center"/>
                <TextBlock DockPanel.Dock="Left" Width="120" Text="Cursor sensitivity" FontSize="12.5" Foreground="#9A9A95" VerticalAlignment="Center"/>
                <Slider x:Name="CtrlSensSlider" Style="{StaticResource PswSlider}" Minimum="20" Maximum="200" Value="100" SmallChange="5" LargeChange="20" VerticalAlignment="Center" Margin="8,0,10,0"/>
              </DockPanel>
              <Border Background="#1A1A1A" BorderBrush="#2A2A2A" BorderThickness="1" CornerRadius="6" Padding="12,8">
                <UniformGrid Columns="2">
                  <StackPanel Margin="0,0,12,0">
                    <TextBlock Text="Touchpad / Left Stick  -  Mouse cursor" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="2-Finger / Right Stick  -  Scroll" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="Cross / R2 / Tap  -  Left click" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="Square / L2  -  Right click" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="D-Pad  -  Arrow keys" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="L3  -  Middle click" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                  </StackPanel>
                  <StackPanel>
                    <TextBlock Text="Circle  -  Escape / Back" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="Triangle / R3  -  On-screen keyboard" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="L1 / R1  -  Browser Back / Forward" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="Options / Create  -  Enter / Alt+Tab" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="PS (tap) / Mute  -  Start Menu / Audio Mute" FontSize="12" Foreground="#B4B4AE" Margin="0,2"/>
                    <TextBlock Text="PS + Options  -  Toggle Desktop mode" FontSize="12" Foreground="#9A9A95" Margin="0,2"/>
                  </StackPanel>
                </UniformGrid>
              </Border>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>
    </Grid>
    <!-- graphics (v1.4-beta-r1: single-location VRAM allocation, clean game settings, shader caches & collapsible advanced driver options) -->
    <Grid x:Name="PageGraphics" Visibility="Collapsed">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <TextBlock Text="Graphics" Style="{StaticResource Head}" Margin="0,0,0,14"/>
      <ScrollViewer x:Name="GfxScroll" Grid.Row="1" VerticalScrollBarVisibility="Auto">
        <ScrollViewer.Resources><Style TargetType="ScrollBar"><Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Template"><Setter.Value>
          <ControlTemplate TargetType="ScrollBar"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template>
            <ControlTemplate TargetType="Thumb"><Border Background="#3C3C3C" CornerRadius="4" Margin="0,4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></ControlTemplate>
        </Setter.Value></Setter></Style></ScrollViewer.Resources>
        <StackPanel Margin="0,0,10,0">
          <!-- Card 1: Console GPU & Driver overview (adapts cleanly for Non-Pro Oberon vs PS5 Pro Viola) -->
          <Border Style="{StaticResource Card}" Padding="20,16" Margin="0,0,0,12">
            <StackPanel>
              <DockPanel>
                <Border x:Name="GfxProBadge" DockPanel.Dock="Right" Background="#1F2E24" BorderBrush="#2D5A3C" BorderThickness="1" CornerRadius="12" Padding="10,3" VerticalAlignment="Center" Visibility="Collapsed">
                  <StackPanel Orientation="Horizontal">
                    <Ellipse x:Name="GfxProDot" Width="7" Height="7" Fill="#3EC96A" VerticalAlignment="Center" Margin="0,0,6,0"/>
                    <TextBlock x:Name="GfxProBadgeText" Text="PS5 Pro Viola" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="11.5" Foreground="#3EC96A" VerticalAlignment="Center"/>
                  </StackPanel>
                </Border>
                <StackPanel>
                  <TextBlock Style="{StaticResource Cap}" Text="GRAPHICS"/>
                  <TextBlock x:Name="GfxGpuTitle" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="15.5" Foreground="#F2F2F0" Margin="0,4,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </DockPanel>
              <TextBlock x:Name="GfxSumLine" FontSize="12.5" Foreground="#9A9A95" Margin="0,6,0,0" TextWrapping="Wrap"/>
              <TextBlock x:Name="GfxProSub" FontSize="12.5" Foreground="#9A9A95" Margin="0,4,0,0" TextWrapping="Wrap" Visibility="Collapsed"/>
            </StackPanel>
          </Border>
          <!-- Card 2: Performance Overlay (above VRAM allocation) -->
          <Border Style="{StaticResource Card}" Padding="20,16" Margin="0,0,0,12">
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="16,0,0,0">
                <TextBlock x:Name="PswOverlayStatus" Text="Off" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#8A8A85" VerticalAlignment="Center" Margin="0,0,12,0"/>
                <CheckBox x:Name="PswOverlayToggle" Style="{StaticResource Switch}" VerticalAlignment="Center"/>
              </StackPanel>
              <StackPanel VerticalAlignment="Center">
                <TextBlock Style="{StaticResource Cap}" Text="PERFORMANCE OVERLAY"/>
                <TextBlock Text="Shows live FPS (AVG, MIN, MAX, 1% Low), auto-scaling graphs, and GPU/CPU/VRAM stats in the top-right corner of games." FontSize="12.5" Foreground="#9A9A95" TextWrapping="Wrap" Margin="0,4,0,0"/>
              </StackPanel>
            </DockPanel>
          </Border>
          <!-- Card 3: Dedicated GPU Memory (VRAM) - single unified place -->
          <Border Style="{StaticResource Card}" Padding="20,16" Margin="0,0,0,12">
            <StackPanel>
              <TextBlock Style="{StaticResource Cap}" Text="VIDEO MEMORY (VRAM)"/>
              <TextBlock Text="Choose how much memory is reserved for the graphics card. The rest stays available to Windows as system memory." FontSize="12.5" Foreground="#9A9A95" TextWrapping="Wrap" Margin="0,4,0,12"/>
              <DockPanel Margin="0,0,0,8">
                <TextBlock x:Name="VramActive" DockPanel.Dock="Right" Text="" FontSize="12.5" Foreground="#8A8A85" VerticalAlignment="Center"/>
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <TextBlock x:Name="VramVal" Text="6.0 GB" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="19" Foreground="#3EC96A" VerticalAlignment="Center"/>
                  <TextBlock x:Name="VramSplit" Text="" FontSize="12.5" Foreground="#8A8A85" Margin="10,2,0,0" VerticalAlignment="Center"/>
                </StackPanel>
              </DockPanel>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <Button x:Name="VramMinus" Content="-" Style="{StaticResource Btn}" Width="34" Height="30" Padding="0" FontSize="15"/>
                <Slider x:Name="VramSlider" Grid.Column="1" Style="{StaticResource PswSlider}" Minimum="1.0" Maximum="8.0" Value="6.0" TickFrequency="0.5" IsSnapToTickEnabled="True" SmallChange="0.5" LargeChange="1.0" VerticalAlignment="Center" Margin="12,0"/>
                <Button x:Name="VramPlus" Grid.Column="2" Content="+" Style="{StaticResource Btn}" Width="34" Height="30" Padding="0" FontSize="15"/>
              </Grid>
              <DockPanel Margin="46,4,46,0">
                <TextBlock DockPanel.Dock="Right" Text="8.0 GB" FontSize="11.5" Foreground="#7A7A75"/>
                <TextBlock Text="1.0 GB" FontSize="11.5" Foreground="#7A7A75"/>
              </DockPanel>
              <DockPanel Margin="0,12,0,0">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                  <Button x:Name="VramApply" Style="{StaticResource Primary}" Content="Apply" Height="30" Padding="14,0"/>
                  <Button x:Name="VramRestart" Style="{StaticResource Btn}" Margin="8,0,0,0" Content="Restart now" Height="30" Padding="14,0" Visibility="Collapsed"/>
                </StackPanel>
                <StackPanel VerticalAlignment="Center" Margin="0,0,12,0">
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Ellipse x:Name="VramDot" Width="8" Height="8" Fill="#3EC96A" Margin="0,1,7,0" VerticalAlignment="Center"/>
                    <TextBlock x:Name="VramZoneText" Text="Recommended for gaming" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#3EC96A" VerticalAlignment="Center"/>
                  </StackPanel>
                  <TextBlock x:Name="VramFoot" Text="Takes effect after a restart." FontSize="12" Foreground="#9A9A95" Margin="0,3,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </DockPanel>
            </StackPanel>
          </Border>
          <!-- Card 3: Game Settings (approachable everyday options) -->
          <Border Style="{StaticResource Card}" Padding="20,16" Margin="0,0,0,12">
            <StackPanel>
              <TextBlock Style="{StaticResource Cap}" Text="GAME SETTINGS"/>
              <TextBlock Text="Applies when launching new DirectX 11/12, Vulkan, and OpenGL games." FontSize="12.5" Foreground="#9A9A95" Margin="0,3,0,10"/>
              <Grid Margin="0,4,0,4"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel VerticalAlignment="Center" Margin="0,0,14,0"><TextBlock Text="Frame rate limit" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Caps rendered FPS across games." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                <ComboBox x:Name="GfxFps" Grid.Column="1" Style="{StaticResource PswCombo}" VerticalAlignment="Center">
                  <ComboBoxItem Content="App decides" Tag=""/><ComboBoxItem Content="30 FPS" Tag="30"/><ComboBoxItem Content="40 FPS" Tag="40"/><ComboBoxItem Content="60 FPS" Tag="60"/><ComboBoxItem Content="90 FPS" Tag="90"/><ComboBoxItem Content="120 FPS" Tag="120"/><ComboBoxItem Content="144 FPS" Tag="144"/><ComboBoxItem Content="165 FPS" Tag="165"/><ComboBoxItem Content="240 FPS" Tag="240"/>
                </ComboBox>
              </Grid>
              <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
              <Grid Margin="0,4,0,4"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel VerticalAlignment="Center" Margin="0,0,14,0"><TextBlock Text="Vertical sync (VSync)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Synchronize frames to display refresh." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                <ComboBox x:Name="GfxVsync" Grid.Column="1" Style="{StaticResource PswCombo}" VerticalAlignment="Center">
                  <ComboBoxItem Content="App decides" Tag=""/><ComboBoxItem Content="Always off" Tag="0"/><ComboBoxItem Content="Always on" Tag="1"/>
                </ComboBox>
              </Grid>
              <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
              <Grid Margin="0,4,0,4"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel VerticalAlignment="Center" Margin="0,0,14,0"><TextBlock Text="Texture filtering (AF)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Improves angled texture sharpness." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                <ComboBox x:Name="GfxAf" Grid.Column="1" Style="{StaticResource PswCombo}" VerticalAlignment="Center">
                  <ComboBoxItem Content="App decides" Tag=""/><ComboBoxItem Content="1x" Tag="1"/><ComboBoxItem Content="2x" Tag="2"/><ComboBoxItem Content="4x" Tag="4"/><ComboBoxItem Content="8x" Tag="8"/><ComboBoxItem Content="16x" Tag="16"/>
                </ComboBox>
              </Grid>
              <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
              <Grid Margin="0,4,0,4"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel VerticalAlignment="Center" Margin="0,0,14,0"><TextBlock Text="Low-latency mode" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Limits queued frames for lower input lag." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                <ComboBox x:Name="GfxLatency" Grid.Column="1" Style="{StaticResource PswCombo}" VerticalAlignment="Center">
                  <ComboBoxItem Content="App decides" Tag=""/><ComboBoxItem Content="1 frame (Lowest lag)" Tag="1"/><ComboBoxItem Content="2 frames" Tag="2"/><ComboBoxItem Content="3 frames" Tag="3"/>
                </ComboBox>
              </Grid>
              <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
              <DockPanel Margin="0,4,0,4">
                <CheckBox x:Name="GfxFsr4" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center"/>
                <StackPanel Margin="0,0,14,0"><TextBlock Text="FSR 4 upscaling" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock x:Name="GfxFsrDesc" Text="Uses RDNA 2 driver path in FSR 4 games (except anti-cheat titles)." FontSize="12" Foreground="#8A8A85"/></StackPanel>
              </DockPanel>
              <StackPanel Orientation="Horizontal" Margin="0,14,0,0">
                <Button x:Name="GfxApply" Style="{StaticResource Primary}" Content="Apply"/>
                <Button x:Name="GfxReset" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="Reset to defaults"/>
                <TextBlock x:Name="GfxGameStatus" FontSize="12.5" Foreground="#9A9A95" Margin="14,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </StackPanel>
          </Border>
          <!-- Card 4: Shader Caches -->
          <Border Style="{StaticResource Card}" Padding="20,16" Margin="0,0,0,12">
            <StackPanel>
              <TextBlock Style="{StaticResource Cap}" Text="SHADER CACHES"/>
              <TextBlock Text="Per-user compiled shader caches. Clearing forces shaders to recompile on next launch." FontSize="12.5" Foreground="#9A9A95" Margin="0,3,0,10"/>
              <DockPanel Margin="0,4">
                <Button x:Name="GfxCacheD3d12Clear" DockPanel.Dock="Right" Style="{StaticResource Btn}" Height="30" Padding="12,0" Content="Clear" VerticalAlignment="Center"/>
                <StackPanel Margin="0,0,14,0"><TextBlock Text="DirectX 12 (vkd3d-proton)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock x:Name="GfxCacheD3d12Text" FontSize="12" Foreground="#8A8A85"/></StackPanel>
              </DockPanel>
              <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
              <DockPanel Margin="0,4">
                <Button x:Name="GfxCacheD3d11Clear" DockPanel.Dock="Right" Style="{StaticResource Btn}" Height="30" Padding="12,0" Content="Clear" VerticalAlignment="Center"/>
                <StackPanel Margin="0,0,14,0"><TextBlock Text="DirectX 11 (DXVK)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock x:Name="GfxCacheD3d11Text" FontSize="12" Foreground="#8A8A85"/></StackPanel>
              </DockPanel>
              <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
              <DockPanel Margin="0,4">
                <Button x:Name="GfxCacheMesaClear" DockPanel.Dock="Right" Style="{StaticResource Btn}" Height="30" Padding="12,0" Content="Clear" VerticalAlignment="Center"/>
                <StackPanel Margin="0,0,14,0"><TextBlock Text="Vulkan &amp; OpenGL (Mesa)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock x:Name="GfxCacheMesaText" FontSize="12" Foreground="#8A8A85"/></StackPanel>
              </DockPanel>
              <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
                <Button x:Name="GfxCacheRefresh" Style="{StaticResource Btn}" Content="Refresh"/>
                <Button x:Name="GfxCacheClearAll" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="Clear all"/>
                <TextBlock x:Name="GfxCacheStatus" FontSize="12.5" Foreground="#9A9A95" Margin="14,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </StackPanel>
          </Border>
          <!-- Card 5: Advanced driver & stability settings (collapsed by default) -->
          <Border Style="{StaticResource Card}" Padding="20,14" Margin="0,0,0,4">
            <StackPanel>
              <Button x:Name="GfxAdvToggle" Cursor="Hand" Focusable="False" Background="Transparent" BorderThickness="0" Padding="0" HorizontalContentAlignment="Stretch">
                <Button.Template><ControlTemplate TargetType="Button"><Border Background="Transparent"><ContentPresenter/></Border></ControlTemplate></Button.Template>
                <DockPanel>
                  <TextBlock x:Name="GfxAdvArrow" DockPanel.Dock="Right" Text="&#x25B8;" FontSize="15" Foreground="#9A9A95" VerticalAlignment="Center"/>
                  <StackPanel>
                    <TextBlock Text="Advanced driver settings" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/>
                    <TextBlock Text="Troubleshooting and low-level driver options" FontSize="12" Foreground="#8A8A85" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
              </Button>
              <StackPanel x:Name="GfxAdvBody" Visibility="Collapsed" Margin="0,12,0,0">
                <Border Height="1" Background="#2A2A2A" Margin="0,0,0,10"/>
                <TextBlock x:Name="GfxHangLine" FontSize="12" Foreground="#9A9A95" TextWrapping="Wrap"/>
                <TextBlock x:Name="GfxFeatLine" FontSize="12" Foreground="#8A8A85" Margin="0,3,0,0" TextWrapping="Wrap"/>
                <TextBlock x:Name="GfxViolaDiag" FontSize="12" Foreground="#8A8A85" Margin="0,3,0,0" TextWrapping="Wrap" Visibility="Collapsed"/>
                <TextBlock Text="Changes below take effect after restarting Windows." FontSize="12" Foreground="#9A9A95" Margin="0,8,0,10"/>
                <Grid Margin="0,4,0,4"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,14,0"><TextBlock Text="Vulkan presentation" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="DXGI Flip is fastest; GDI is a compatibility fallback." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                  <ComboBox x:Name="GfxVkRoute" Grid.Column="1" Style="{StaticResource PswCombo}" VerticalAlignment="Center">
                    <ComboBoxItem Content="DXGI Flip (Recommended)" Tag="dxgi"/><ComboBoxItem Content="GDI Compatible" Tag="gdi"/>
                  </ComboBox>
                </Grid>
                <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
                <Grid Margin="0,4,0,4"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,14,0"><TextBlock Text="GPU hang timeout (TDR delay)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Seconds Windows waits for heavy frames before triggering GPU recovery." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                  <ComboBox x:Name="GfxTdr" Grid.Column="1" Style="{StaticResource PswCombo}" VerticalAlignment="Center">
                    <ComboBoxItem Content="2 s (Windows default)" Tag="2"/><ComboBoxItem Content="5 s" Tag="5"/><ComboBoxItem Content="10 s (Recommended)" Tag="10"/><ComboBoxItem Content="20 s" Tag="20"/><ComboBoxItem Content="30 s" Tag="30"/><ComboBoxItem Content="60 s" Tag="60"/>
                  </ComboBox>
                </Grid>
                <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
                <DockPanel Margin="0,4,0,4">
                  <CheckBox x:Name="GfxHwPtr" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center"/>
                  <StackPanel Margin="0,0,14,0"><TextBlock Text="Hardware mouse pointer" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Display engine renders the cursor directly instead of software compositing." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                </DockPanel>
                <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
                <DockPanel Margin="0,4,0,4">
                  <CheckBox x:Name="GfxDwmDxvk" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center"/>
                  <StackPanel Margin="0,0,14,0"><TextBlock Text="Desktop compositor (DXVK + MPO3)" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Recommended desktop composition route. Turn off to fall back to Zink." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                </DockPanel>
                <StackPanel x:Name="GfxComputeRow">
                  <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
                  <DockPanel Margin="0,4,0,4">
                    <CheckBox x:Name="GfxCompute" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center"/>
                    <StackPanel Margin="0,0,14,0"><TextBlock Text="Hardware compute queue" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="Enables the dedicated WDDM compute ring for async Vulkan compute." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                  </DockPanel>
                </StackPanel>
                <StackPanel x:Name="GfxGdiRow">
                  <Border Height="1" Background="#2A2A2A" Margin="0,8"/>
                  <DockPanel Margin="0,4,0,4">
                    <CheckBox x:Name="GfxGdi" DockPanel.Dock="Right" Style="{StaticResource Switch}" VerticalAlignment="Center"/>
                    <StackPanel Margin="0,0,14,0"><TextBlock Text="GDI hardware acceleration" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="13.5" Foreground="#F2F2F0"/><TextBlock Text="GPU-accelerated classic Windows 2D drawing." FontSize="12" Foreground="#8A8A85"/></StackPanel>
                  </DockPanel>
                </StackPanel>
                <StackPanel Orientation="Horizontal" Margin="0,14,0,0">
                  <Button x:Name="GfxDrvApply" Style="{StaticResource Primary}" Content="Apply"/>
                  <Button x:Name="GfxDrvRestart" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="Restart now" Visibility="Collapsed"/>
                  <TextBlock x:Name="GfxDrvStatus" FontSize="12.5" Foreground="#9A9A95" Margin="14,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
              </StackPanel>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>
    </Grid>
  </Grid>
  <!-- loading screen (v1.7): over the whole window until the data is there; the bar follows the real steps -->
  <Grid x:Name="LoadOverlay" Grid.ColumnSpan="2" Background="#1B1B1B">
    <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" Width="420">
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,28">
        <Grid Width="40" Height="40"><Ellipse Fill="$Blue"/><Path Data="M13.3,12 L20.7,20 L13.3,28 M21.3,12 L28.7,20 L21.3,28" Stroke="#1B1B1B" StrokeThickness="4.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid>
        <TextBlock Margin="13,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="Bold" FontSize="27"><Run Text="PSW" Foreground="#F2F2F0"/><Run Text="loader" Foreground="$Blue"/></TextBlock>
      </StackPanel>
      <TextBlock Text="Loading PSWloader Dashboard..." FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="17" Foreground="#F2F2F0" HorizontalAlignment="Center"/>
      <Border Background="#2A2A2A" CornerRadius="3" Height="6" Margin="0,20,0,0" ClipToBounds="True">
        <Border x:Name="LoadBar" Background="$Blue" CornerRadius="3" HorizontalAlignment="Left" Width="0"/>
      </Border>
      <DockPanel Margin="0,10,0,0">
        <TextBlock x:Name="LoadPct" DockPanel.Dock="Right" FontSize="12" Foreground="#8A8A85" Text="0 %"/>
        <TextBlock x:Name="LoadStep" FontSize="12" Foreground="#8A8A85" Text="Starting"/>
      </DockPanel>
    </StackPanel>
  </Grid>
  <!-- in-window modal overlay: all Dashboard confirmations & reports stay inside the main window (no separate popups) -->
  <Grid x:Name="ModalOverlay" Grid.ColumnSpan="2" Background="#B8000000" Visibility="Collapsed">
    <Border x:Name="ModalHost" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="660" MaxHeight="680" Margin="24"
            Background="#1B1B1B" BorderBrush="#3A3A3A" BorderThickness="1" CornerRadius="12" ClipToBounds="True"/>
  </Grid>
</Grid>
"@
$root = [Windows.Markup.XamlReader]::Parse($xaml)
$u = @{}; foreach ($n in 'ModalOverlay','ModalHost','LedMixIcon','LedMixRing','LedPurple','LedName','LedMix','LedMixPop','LedSphere','LedKnob','LedMixB','LedMixW','LedMixA','LedIce','LedPct','LedSlider','LedBlue','LedWhite','LedAmber','LoadOverlay','LoadBar','LoadPct','LoadStep','SideSupport','SideDiscord','PageSupport','SupportQr','SupportOpen','SupportDiscord','SideDot','SideState','SideVersion','NavOverview','NavPower','NavGraphics','NavController','NavHealth','NavTools','NavUpdates','PageOverview','PagePower','PageGraphics','PageController','PageHealth','PageTools','PageUpdates',
                      'CtrlScroll','CtrlStatusDot','CtrlStatusText','CtrlFactDot','CtrlFactState','CtrlFactConn','CtrlFactBat','CtrlFactBolt','CtrlFactChg','CtrlBatBar','CtrlModeDefault','CtrlModeStatic','CtrlModeFlow','CtrlModeHint','CtrlWheel','CtrlWheelCanvas','CtrlWheelKnob','CtrlPreviewDot','CtrlHexText','CtrlSwIce','CtrlSwBlue','CtrlSwCyan','CtrlSwGreen','CtrlSwGold','CtrlSwRed','CtrlSwPurple','CtrlSwWhite','CtrlBrightPct','CtrlBrightSlider','CtrlSpeedRow','CtrlSpeedPct','CtrlSpeedSlider','CtrlSpeedHint','CtrlDesktopState','CtrlDesktopToggle','CtrlSensPct','CtrlSensSlider',
                      'GfxScroll','GfxGpuTitle','GfxProBadge','GfxProDot','GfxProBadgeText','GfxProSub','GfxSumLine','GfxFsrDesc','GfxAdvToggle','GfxAdvArrow','GfxAdvBody','GfxViolaDiag','GfxHangLine','GfxFeatLine','PswOverlayToggle','PswOverlayStatus','GfxFps','GfxVsync','GfxAf','GfxLatency','GfxVkRoute','GfxFsr4','GfxApply','GfxReset','GfxGameStatus','GfxTdr','GfxHwPtr','GfxDwmDxvk','GfxComputeRow','GfxCompute','GfxGdiRow','GfxGdi','GfxDrvApply','GfxDrvRestart','GfxDrvStatus','GfxCacheD3d12Text','GfxCacheD3d12Clear','GfxCacheD3d11Text','GfxCacheD3d11Clear','GfxCacheMesaText','GfxCacheMesaClear','GfxCacheRefresh','GfxCacheClearAll','GfxCacheStatus',
                      'Facts','StatusBanner','StatusDot','StatusHead','StatusText','OverviewScanBtn','OverviewScanProg','OverviewScanDots','OverviewScanCount','GlobalSpanBar','GlobalSpanStack','Tiles','Specs','Disks','DiskScroll','DiskLive',
                      'FanLiveReadout','FanHint','FanProfileBar','FanProfList','FanProfAdd','FanProfRename','FanProfDelete','FanFooter','PwrEff','PwrEffDesc','PwrOc','PwrOcDesc','CuLine','CuRow','CuUnlock','CuNote','ProGpuLine','ProGpuRow','ProGpuDot','ProGpuText','PageCu','CuHead','CuIntro','CuRisk','CuFoot','CuRestart','CuCancel','VramActive','VramVal','VramSplit','VramMinus','VramPlus','VramSlider','VramDot','VramZoneText','VramFoot','VramApply','VramRestart','FanDefault','FanCustom','FanCanvas','FanApply','FanReset','PwrStatus',
                      'FixNow','CheckNow','HealthSub','HealthList','ToolsScroll','ToolsHelp','ToolsTweaksToggle','ToolsTweaksArrow','ToolsTweaksBody','ToolsTweaks','ToolsTweaksStatus',
                      'UpdInstalled','UpdFirmware','UpdLatest','UpdLatestDate','UpdLatestCap','UpdState','UpdCheck','UpdInstall','UpdBeta','UpdAuto','ToolAutostart',
                      'UpdProg','UpdTrack','UpdBar','UpdPct','UpdProgText','UpdAsk','UpdAskHead','UpdAskText','UpdElfWarn','UpdElfWarnHead','UpdElfWarnText','UpdElfOpen','UpdResult','UpdResultHead','UpdResultText','UpdNews','PageWhatsNew','NewsVer','NewsCards',
                      'PageFixReport','FixRepHead','FixRepSub','FixRepCards','FixRepRestart','FixRepOpen','FixRepClose') { $u[$n] = $root.FindName($n) }
$bc = New-Object System.Windows.Media.BrushConverter
$script:BrushCache = @{}
function Br([string]$c) {
  $b = $script:BrushCache[$c]
  if ($null -eq $b) {
    $b = $bc.ConvertFromString($c)
    if ($b -and $b.CanFreeze) { $b.Freeze() }
    $script:BrushCache[$c] = $b
  }
  $b
}
# v1.9.8: unified JSON i18n via PSWLang.ps1 (en default + de, es, fr, zh-CN; persisted in HKCU + ProgramData\PSWloader\language.txt + HKLM)
foreach ($lp in @((Join-Path $PSScriptRoot 'PSWLang.ps1'), "$env:ProgramFiles\PSWloader\PSWLang.ps1", "$Data\PSWLang.ps1")) {
  if ($lp -and (Test-Path -LiteralPath $lp)) { try { . $lp; Initialize-PswLang $Lang; break } catch { } }
}
if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L([string]$s) { $s } }
if (-not (Get-Command Translate-PswTree -ErrorAction SilentlyContinue)) { function Translate-PswTree($e) { } }
$script:LangId = if ($script:PswLangId) { $script:PswLangId } else { 'en' }
$script:LangMap = if ($script:PswLangMap) { $script:PswLangMap } else { @{} }
$xmlLang = switch ($script:LangId) { 'zh-CN' { 'zh-CN' } 'de' { 'de-DE' } 'es' { 'es-ES' } 'fr' { 'fr-FR' } default { 'en-US' } }
try { $root.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage($xmlLang) } catch { }
if ($script:LangMap.Count) { Translate-PswTree $root }
function T([string]$Text, [double]$Size = 13, [string]$Color = '#B4B4AE', [string]$Font = 'Segoe UI, Microsoft YaHei UI') {
  $t = New-Object System.Windows.Controls.TextBlock; $t.Text = (L $Text); $t.FontSize = $Size; $t.Foreground = (Br $Color); $t.FontFamily = $Font; $t.TextWrapping = 'Wrap'; $t }
function Size([double]$Bytes) { if ($Bytes -ge 1TB) { '{0:0.0} TB' -f ($Bytes / 1TB) } elseif ($Bytes -ge 1GB) { '{0:0} GB' -f ($Bytes / 1GB) } else { '{0:0} MB' -f ($Bytes / 1MB) } }
function Rate([double]$B) { if ($B -ge 1MB) { '{0:0.1} MB/s' -f ($B / 1MB) } elseif ($B -ge 1KB) { '{0:0} KB/s' -f ($B / 1KB) } else { '0 KB/s' } }

# ---------------------------------------------------------------- data (everything read on this PC - nothing fixed in the script)
# v1.2 (the window took 5-10 s to appear): the data is read by script text that runs in a background
# runspace after the window is shown, and with direct CIM classes instead of the Storage and NetAdapter modules
# (measured on the console: Get-PhysicalDisk 2.1 s, Win32_Processor 1.0 s, Get-NetAdapter 0.8 s, Get-Partition/Volume
# 0.45 s -> MSFT_* classes 0.2 s). The number of cores comes from Win32_Processor in a second runspace.
$InfoScript = @'
param($Data, $ChecksFile, $Prog)
function Step([int]$n, [string]$t) { if ($Prog) { $Prog.Info = $n; $Prog.Text = $t } }   # v1.7: real progress for the loading screen (8 steps)
Step 1 'Reading the PSWloader version'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
$i = @{}
$vj = $null; try { $vj = Get-Content "$Data\version.json" -Raw | ConvertFrom-Json } catch { }
$i.VersionJson = $vj
$i.Version = if ($vj -and $vj.version) { $vj.version } else { 'unknown' }
$i.Firmware = [string](Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue).BIOSVersion
if ($i.Firmware -notmatch 'r\d+\.\d+') { $i.Firmware = [string](Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SMBIOSBIOSVersion }   # v1.3: the registry value can be empty
$ch = $null; try { $ch = Get-Content $ChecksFile -Raw | ConvertFrom-Json } catch { }
$i.Checks = $ch; $i.Console = if ($ch -and $ch.console) { $ch.console } else { $null }
Step 2 'Reading Windows'
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$os = Get-CimInstance Win32_OperatingSystem
$i.Windows = ($os.Caption -replace 'Microsoft ', ''); $i.WinVer = "$($cv.DisplayVersion)"; $i.WinBuild = "$($cv.CurrentBuild).$($cv.UBR)"
$i.Boot = $os.LastBootUpTime
Step 3 'Reading the processor'
$i.Cpu = ([string](Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction SilentlyContinue).ProcessorNameString).Trim()
$i.Threads = [Environment]::ProcessorCount; $i.Cores = 0
Step 4 'Reading the graphics card'
$vc = Get-CimInstance Win32_VideoController | Where-Object { $_.PNPDeviceID -match 'VEN_1002' } | Select-Object -First 1
if (-not $vc) { $vc = Get-CimInstance Win32_VideoController | Select-Object -First 1 }
$i.Gpu = $vc.Name; $i.GpuPnpId = [string]$vc.PNPDeviceID; $i.GpuDriver = $vc.DriverVersion; $i.UmdVersion = ''; $i.Vram = $null
$i.IsPro = ($i.GpuPnpId -match 'DEV_13D[AC]') -or ($i.Console -and $i.Console.gpu -in @('13DA','13DC'))
$i.Viola = $null
if ($i.IsPro) {
  try {
    $vp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
    if ($vp) {
      $i.Viola = [pscustomobject]@{
        State    = $(if ($null -ne $vp.ViolaState) { [int]$vp.ViolaState } else { -1 })
        WgpBef   = $(if ($null -ne $vp.ViolaWgpBefore) { [int]$vp.ViolaWgpBefore } else { -1 })
        WgpAfter = $(if ($null -ne $vp.ViolaWgpAfter) { [int]$vp.ViolaWgpAfter } else { -1 })
        Result   = $(if ($null -ne $vp.ViolaWgpResult) { $v64 = [int64]$vp.ViolaWgpResult; if ($v64 -gt 2147483647) { [int]($v64 - 4294967296) } else { [int]$v64 } } else { -1 })
        Fw       = $(if ($null -ne $vp.ViolaFirmware) { [int]$vp.ViolaFirmware } else { -1 })
      }
    }
  } catch { }
}
$i.CuModeApplied = $null
try {
  $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  $act = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
  $ck = if ($act -and (Test-Path "$sv2\Generations\$act\Data")) { "$sv2\Generations\$act\Data" } else { 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' }
  $cma = (Get-ItemProperty -Path $ck -Name CuModeLastApplied -ErrorAction SilentlyContinue).CuModeLastApplied
  if ($null -ne $cma) { $i.CuModeApplied = [int]$cma }
} catch { }
try {
  $uDir = Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository" -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like 'ps5gpu.inf_*' -or $_.Name -like 'bc250kmd.inf_*' } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if ($uDir) {
    $d11 = Join-Path $uDir.FullName 'd3d11\amdgpu_wddm_d3d11.dll'
    if (Test-Path -LiteralPath $d11) {
      $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($d11)
      if ($vi.FileVersion) { $i.UmdVersion = ($vi.FileVersion -replace '\s.*$', '').Trim() }
    }
  }
} catch { }
try {
  if ('PswDxgi' -as [type]) { $dv = [PswDxgi]::GetDedicatedVram(); if ($dv -gt 0) { $i.Vram = [uint64]$dv } }
} catch { }
if (-not $i.Vram -and $vc -and $vc.PNPDeviceID) {
  try {
    $drvKey = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($vc.PNPDeviceID)" -Name Driver -ErrorAction Stop).Driver
    if ($drvKey) {
      $q = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$drvKey" -Name 'HardwareInformation.qwMemorySize' -ErrorAction SilentlyContinue).'HardwareInformation.qwMemorySize'
      if ($q) { $i.Vram = [uint64]$q }
    }
  } catch { }
}
if (-not $i.Vram) {
  foreach ($k in Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue) {
    $q = (Get-ItemProperty $k.PSPath -Name 'HardwareInformation.qwMemorySize' -ErrorAction SilentlyContinue).'HardwareInformation.qwMemorySize'; if ($q) { $i.Vram = [uint64]$q; break } }
}
Step 5 'Reading the display'
$i.Display = if ($vc.CurrentHorizontalResolution) { "$($vc.CurrentHorizontalResolution) x $($vc.CurrentVerticalResolution), $($vc.CurrentRefreshRate) Hz" } else { 'no display' }
$mon = Get-CimInstance -Namespace root\wmi WmiMonitorID -ErrorAction SilentlyContinue | Select-Object -First 1
$i.Monitor = if ($mon -and $mon.UserFriendlyName) { -join ($mon.UserFriendlyName | Where-Object { $_ } | ForEach-Object { [char]$_ }) } else { '' }
$csInfo = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
$i.RamTotal = [double]$csInfo.TotalPhysicalMemory
$i.OemStrings = @($csInfo.OEMStringArray)
Step 6 'Reading the drives'
# storage: only drives with a medium (empty card-reader slots report no size)
$ns = 'root/Microsoft/Windows/Storage'
$parts = @(Get-CimInstance -Namespace $ns -ClassName MSFT_Partition -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and [int]$_.DriveLetter -ne 0 })
$vols = @(Get-CimInstance -Namespace $ns -ClassName MSFT_Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and [int]$_.DriveLetter -ne 0 })
$i.Disks = @(Get-CimInstance -Namespace $ns -ClassName MSFT_PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Size -gt 0 } | Sort-Object { [int]$_.DeviceId } | ForEach-Object {
  $dn = [int]$_.DeviceId; $letters = @($parts | Where-Object { [int]$_.DiskNumber -eq $dn } | ForEach-Object { $_.DriveLetter })
  [pscustomobject]@{ Name = $_.FriendlyName; Size = [double]$_.Size; Bus = $(switch ([int]$_.BusType) { 17 { 'NVMe' } 7 { 'USB' } 11 { 'SATA' } default { '' } })
                     Vols = @($vols | Where-Object { $letters -contains $_.DriveLetter } | ForEach-Object { [pscustomobject]@{ DriveLetter = [string]$_.DriveLetter; Size = [double]$_.Size; SizeRemaining = [double]$_.SizeRemaining } }) } })
Step 7 'Reading the network'
$na = @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.MediaConnectState -eq 1 -and -not $_.Virtual })
$i.Net = if ($na.Count) { ($na | ForEach-Object { $sp = [double]$_.Speed; "$(switch ([int]$_.NdisPhysicalMedium) { 9 { 'Wi-Fi' } 14 { 'Ethernet' } 10 { 'Bluetooth' } default { $_.Name } }) $(if ($sp -ge 1e9) { '{0:0.#} Gbps' -f ($sp / 1e9) } else { '{0:0} Mbps' -f ($sp / 1e6) })" }) -join ', ' } else { 'not connected' }
Step 8 'Done'
$i.InstallTelemetry = $null
$itFile = "$Data\install\winpe-telemetry.json"
if (Test-Path -LiteralPath $itFile) { try { $i.InstallTelemetry = Get-Content -LiteralPath $itFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
$i
'@
function Get-Info { & ([scriptblock]::Create($InfoScript)) $Data $ChecksFile }

# v1.4: lightweight background refresh for dynamic hardware state (monitor/resolution, network adapters/speed,
# storage/USB drives & free space, GPU driver/VRAM, and external checks.json updates) - never blocks the UI thread.
$DynScript = @'
param($ChecksFile, $LastChecksTicks, $DoLive)
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
$d = @{}
$vc = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'VEN_1002' } | Select-Object -First 1
if (-not $vc) { $vc = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Select-Object -First 1 }
if ($vc) {
  $d.Gpu = $vc.Name; $d.GpuDriver = $vc.DriverVersion
  try { if ('PswDxgi' -as [type]) { $dv = [PswDxgi]::GetDedicatedVram(); if ($dv -gt 0) { $d.Vram = [uint64]$dv } } } catch { }
  $d.Display = if ($vc.CurrentHorizontalResolution) { "$($vc.CurrentHorizontalResolution) x $($vc.CurrentVerticalResolution), $($vc.CurrentRefreshRate) Hz" } else { 'no display' }
}
$mon = Get-CimInstance -Namespace root\wmi WmiMonitorID -ErrorAction SilentlyContinue | Select-Object -First 1
$d.Monitor = if ($mon -and $mon.UserFriendlyName) { -join ($mon.UserFriendlyName | Where-Object { $_ } | ForEach-Object { [char]$_ }) } else { '' }
$na = @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.MediaConnectState -eq 1 -and -not $_.Virtual })
$d.Net = if ($na.Count) { ($na | ForEach-Object { $sp = [double]$_.Speed; "$(switch ([int]$_.NdisPhysicalMedium) { 9 { 'Wi-Fi' } 14 { 'Ethernet' } 10 { 'Bluetooth' } default { $_.Name } }) $(if ($sp -ge 1e9) { '{0:0.#} Gbps' -f ($sp / 1e9) } else { '{0:0} Mbps' -f ($sp / 1e6) })" }) -join ', ' } else { 'not connected' }
$ns = 'root/Microsoft/Windows/Storage'
$parts = @(Get-CimInstance -Namespace $ns -ClassName MSFT_Partition -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and [int]$_.DriveLetter -ne 0 })
$vols = @(Get-CimInstance -Namespace $ns -ClassName MSFT_Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and [int]$_.DriveLetter -ne 0 })
$d.Disks = @(Get-CimInstance -Namespace $ns -ClassName MSFT_PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Size -gt 0 } | Sort-Object { [int]$_.DeviceId } | ForEach-Object {
  $dn = [int]$_.DeviceId; $letters = @($parts | Where-Object { [int]$_.DiskNumber -eq $dn } | ForEach-Object { $_.DriveLetter })
  [pscustomobject]@{ Name = $_.FriendlyName; Size = [double]$_.Size; Bus = $(switch ([int]$_.BusType) { 17 { 'NVMe' } 7 { 'USB' } 11 { 'SATA' } default { '' } })
                     Vols = @($vols | Where-Object { $letters -contains $_.DriveLetter } | ForEach-Object { [pscustomobject]@{ DriveLetter = [string]$_.DriveLetter; Size = [double]$_.Size; SizeRemaining = [double]$_.SizeRemaining } }) } })
if ($DoLive) {   # v1.6: live checks (cheap, every 30 s) - the drive test and the driver/firmware checks stay in the periodic check
  $lc = New-Object System.Collections.Generic.List[object]
  $c = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" -ErrorAction SilentlyContinue
  if ($c -and $c.Size) { $gb = [math]::Round($c.FreeSpace / 1e9, 1)
    $lc.Add([pscustomobject]@{ state = $(if ($gb -lt 3) { 2 } elseif ($gb -lt 10) { 1 } else { 0 }); name = 'Free space'; detail = $(if ($gb -lt 3) { "Only $gb GB free on $($env:SystemDrive). Windows needs more room to run and update." } elseif ($gb -lt 10) { "$gb GB free on $($env:SystemDrive) - getting low." } else { "$gb GB free on $($env:SystemDrive)." }) }) }
  # same rule as the periodic check: code 28 = no driver - about 20 Sony PCI functions of the console have none (expected)
  $bad = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -notin 0, 28 })
  $lc.Add([pscustomobject]@{ state = $(if ($bad.Count) { 1 } else { 0 }); name = 'Other devices'; detail = $(if ($bad.Count) { "$($bad.Count) device(s) with a problem: $((@($bad | Select-Object -First 3 | ForEach-Object { "$($_.Name) (code $($_.ConfigManagerErrorCode))" })) -join ', ')." } else { 'No device reports a problem.' }) })
  $wp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5wifi\Parameters' -ErrorAction SilentlyContinue
  if ($wp -and $null -ne $wp.Stage -and @(Get-CimInstance Win32_PnPEntity -Filter "Service='ps5wifi'" -ErrorAction SilentlyContinue).Count) {
    $hung = ([int]$wp.FwHung -eq 1) -or ([int]$wp.Stage -lt 10)
    $lc.Add([pscustomobject]@{ state = $(if ($hung) { 2 } else { 0 }); name = 'Wi-Fi'; detail = $(if ($hung) { 'The Wi-Fi chip stopped responding. Shut the console down completely (a restart is not enough) to bring Wi-Fi back.' } else { 'The Wi-Fi chip is answering.' }) }) }
  $up = @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.MediaConnectState -eq 1 -and -not $_.Virtual })
  $lc.Add([pscustomobject]@{ state = $(if ($up.Count) { 0 } else { 1 }); name = 'Network'; detail = $(if ($up.Count) { "Connected ($((@($up | ForEach-Object { switch ([int]$_.NdisPhysicalMedium) { 9 { 'Wi-Fi' } 14 { 'Ethernet' } 10 { 'Bluetooth' } default { $_.Name } } })) -join ', '))." } else { 'Not connected to any network.' }) })
  $cf1 = Get-Item -LiteralPath $ChecksFile -ErrorAction SilentlyContinue
  $since = if ($cf1) { $cf1.LastWriteTime } else { (Get-Date).AddDays(-7) }
  $dumps = @(Get-ChildItem "$env:SystemRoot\Minidump" -Filter *.dmp -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $since })
  if ($dumps.Count) { $lc.Add([pscustomobject]@{ state = 1; name = 'Crashes'; detail = "Windows stopped with an error since the last full check ($(@($dumps | Sort-Object LastWriteTime)[-1].LastWriteTime.ToString('dd.MM. HH:mm'))). If it happens again, create a support zip under Tools." }) }
  $d.Live = @($lc.ToArray())
}
$cf = Get-Item -LiteralPath $ChecksFile -ErrorAction SilentlyContinue
if ($cf -and $cf.LastWriteTimeUtc.Ticks -gt [int64]$LastChecksTicks) {
  try { $d.Checks = Get-Content $ChecksFile -Raw | ConvertFrom-Json; $d.ChecksTicks = $cf.LastWriteTimeUtc.Ticks } catch { }
}
$d
'@

# live values: Windows performance counters + the PS5 thermal log (C:\ps5-work\thermal-manager.jsonl, written by the
# ThermalManager every few seconds: SoC temperature, fan duty, GPU clock and load). Timestamped history supports 60s..All time.
$script:HistT0 = Get-Date
function New-HistSeries { @{ V = (New-Object System.Collections.Generic.List[double]); T = (New-Object System.Collections.Generic.List[double]) } }
$script:Hist = @{ cpu = (New-HistSeries); gpu = (New-HistSeries); ram = (New-HistSeries); temp = (New-HistSeries) }
$script:Pc = $null
$CounterScript = @'
  $c = @{}
  try {
    $pdh = New-Object PswPdh
    if ($pdh.Valid) { $c.pdh = $pdh } else { $pdh.Dispose() }
  } catch { }
  if (-not $c.pdh) {
    try { $c.cpu = New-Object Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total'); [void]$c.cpu.NextValue() }
    catch { try { $c.cpu = New-Object Diagnostics.PerformanceCounter('Processor Information', '% Processor Time', '_Total'); [void]$c.cpu.NextValue() } catch { $c.cpu = $null } }
    try { $c.mem = New-Object Diagnostics.PerformanceCounter('Memory', 'Available Bytes'); [void]$c.mem.NextValue() } catch { $c.mem = $null }
    try { $c.disk = New-Object Diagnostics.PerformanceCounter('PhysicalDisk', '% Idle Time', '_Total'); [void]$c.disk.NextValue() } catch { $c.disk = $null }
    $c.rx = @(); $c.tx = @()
    try { foreach ($n in (New-Object Diagnostics.PerformanceCounterCategory('Network Interface')).GetInstanceNames()) {
            $c.rx += New-Object Diagnostics.PerformanceCounter('Network Interface', 'Bytes Received/sec', $n); $c.tx += New-Object Diagnostics.PerformanceCounter('Network Interface', 'Bytes Sent/sec', $n) } } catch { }
    $c.vd = @(); $c.vs = @()
    try { foreach ($n in (New-Object Diagnostics.PerformanceCounterCategory('GPU Adapter Memory')).GetInstanceNames()) {
            $c.vd += New-Object Diagnostics.PerformanceCounter('GPU Adapter Memory', 'Dedicated Usage', $n); $c.vs += New-Object Diagnostics.PerformanceCounter('GPU Adapter Memory', 'Shared Usage', $n) } } catch { }
  }
  $c
'@
function New-Counters { & ([scriptblock]::Create($CounterScript)) }
function Read-Thermal {
  $f = 'C:\ps5-work\thermal-manager.jsonl'; $r = @{}
  try {
    $fs = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite'); [void]$fs.Seek([Math]::Max(0, $fs.Length - 16384), 'Begin')
    $sr = New-Object IO.StreamReader($fs); $lines = $sr.ReadToEnd() -split "`n"; $sr.Close()
    for ($k = $lines.Count - 1; $k -ge 0 -and ($r.Count -lt 2); $k--) {
      $l = $lines[$k]
      if (-not $r.fan -and $l -match '"event":"fan_status"') { try { $r.fan = $l | ConvertFrom-Json } catch { } }
      elseif (-not $r.gfx -and $l -match '"event":"gfx_measured"') { try { $r.gfx = $l | ConvertFrom-Json } catch { } }
    }
  } catch { }
  foreach ($k in @($r.Keys)) { try { if (((Get-Date) - [datetime]$r[$k].at).TotalSeconds -gt 90) { $r.Remove($k) } } catch { } }   # stale = not live
  $r
}
function Push($Series, [double]$V, [double]$AtSec = -1) {
  $ts = if ($AtSec -ge 0) { $AtSec } else { ((Get-Date) - $script:HistT0).TotalSeconds }
  $Series.V.Add($V); $Series.T.Add($ts)
  # Compact oldest half pairwise once > 43200 samples (~12h @ 1Hz) so "All time" stays bounded in memory
  if ($Series.V.Count -gt 43200) {
    $keepHalf = 14400
    for ($i = 0; $i -lt $keepHalf; $i += 2) {
      $idx = [int]($i / 2)
      $Series.V[$idx] = ($Series.V[$i] + $Series.V[$i + 1]) / 2.0
      $Series.T[$idx] = ($Series.T[$i] + $Series.T[$i + 1]) / 2.0
    }
    $Series.V.RemoveRange([int]($keepHalf / 2), [int]($keepHalf / 2))
    $Series.T.RemoveRange([int]($keepHalf / 2), [int]($keepHalf / 2))
  }
}

$script:SmoothState = @{}
function Smooth-Metric([string]$Key, [double]$Raw, [double]$ASlow = 0.30, [double]$AFast = 0.60, [double]$Jump = 10.0, [double]$Dead = 0.6) {
  $st = $script:SmoothState[$Key]
  if (-not $st) {
    $st = @{ W = (New-Object 'double[]' 3); N = 0; Ema = $Raw; Shown = $Raw }
    $st.W[0] = $Raw; $st.N = 1; $script:SmoothState[$Key] = $st
    return @{ Val = $Raw; Shown = $Raw }
  }
  $w = $st.W
  if ($st.N -eq 1) { $w[1] = $Raw; $st.N = 2; $med = ($w[0] + $Raw) / 2.0 }
  else {
    if ($st.N -eq 2) { $w[2] = $Raw; $st.N = 3 }
    else { $w[0] = $w[1]; $w[1] = $w[2]; $w[2] = $Raw }
    $a = $w[0]; $b = $w[1]; $c = $w[2]
    if ($a -gt $b) { $sw = $a; $a = $b; $b = $sw }
    if ($b -gt $c) { $b = $c; if ($a -gt $b) { $b = $a } }
    $med = $b
  }
  $alpha = if ([Math]::Abs($med - $st.Ema) -ge $Jump) { $AFast } else { $ASlow }
  $st.Ema = $st.Ema + $alpha * ($med - $st.Ema)
  if ([Math]::Abs($st.Ema - $st.Shown) -ge $Dead) { $st.Shown = $st.Ema }
  @{ Val = $st.Ema; Shown = $st.Shown }
}

$script:SpanMenuStyle = [Windows.Markup.XamlReader]::Parse(@'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ContextMenu">
  <Setter Property="Background" Value="#1E1E1E"/>
  <Setter Property="BorderBrush" Value="#3E3E3E"/>
  <Setter Property="BorderThickness" Value="1"/>
  <Setter Property="HasDropShadow" Value="True"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="ContextMenu">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="3">
          <StackPanel IsItemsHost="True"/>
        </Border>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@)
$script:SpanItemStyle = [Windows.Markup.XamlReader]::Parse(@'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="MenuItem">
  <Setter Property="Foreground" Value="#E6E6E2"/>
  <Setter Property="FontFamily" Value="Segoe UI, Microsoft YaHei UI"/>
  <Setter Property="FontSize" Value="12"/>
  <Setter Property="Padding" Value="10,5"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="{TemplateBinding Padding}">
          <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2A3442"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@)

# ---------------------------------------------------------------- overview widgets
# graph panel as in the Windows Task Manager: name, smooth spline plot, bottom-left time-range selector & live subline
$script:SpanOpts = @(@{ sec = 60; lbl = '60s' }, @{ sec = 300; lbl = '5 min' }, @{ sec = 900; lbl = '15 min' }, @{ sec = 3600; lbl = '60 min' }, @{ sec = 0; lbl = 'All time' })
$script:GlobalSpanBtns = @{}
function Update-GlobalSpanHighlight {
  $sel = $null
  if ($script:T -and $script:T.Count -eq 4) {
    $s0 = [int]$script:T.cpu.Tag.SpanSec
    $same = $true
    foreach ($tk in 'gpu','ram','temp') { if ([int]$script:T[$tk].Tag.SpanSec -ne $s0) { $same = $false; break } }
    if ($same) { $sel = $s0 }
  } else { $sel = 60 }
  foreach ($secKey in @($script:GlobalSpanBtns.Keys)) {
    $btn = $script:GlobalSpanBtns[$secKey]
    $act = ($null -ne $sel -and [int]$secKey -eq $sel)
    $btn.Background = (Br $(if ($act) { '#24364B' } else { 'Transparent' }))
    $btn.BorderBrush = (Br $(if ($act) { '#3A86E0' } else { 'Transparent' }))
    $btn.Foreground = (Br $(if ($act) { '#FFFFFF' } else { '#9E9E98' }))
    $btn.FontWeight = if ($act) { 'SemiBold' } else { 'Normal' }
  }
}
function Set-AllTileSpan([int]$Sec) {
  $lbl = '60s'
  foreach ($o in $script:SpanOpts) { if ([int]$o.sec -eq $Sec) { $lbl = (L $o.lbl); break } }
  foreach ($tk in 'cpu','gpu','ram','temp') {
    $tile = $script:T[$tk]
    if ($tile) { $tile.Tag.SpanSec = $Sec; $tile.Tag.SpanBtn.Content = "$lbl $([char]0x25BE)"; Redraw-Tile $tk }
  }
  Update-GlobalSpanHighlight
}
if ($u.GlobalSpanStack) {
  $u.GlobalSpanStack.Children.Clear()
  foreach ($opt in $script:SpanOpts) {
    $gb = New-Object System.Windows.Controls.Button; $gb.Style = $root.Resources['Btn']
    $gb.Content = (L $opt.lbl); $gb.Height = 22; $gb.Padding = '9,0'; $gb.FontSize = 11.5; $gb.Margin = '1,0'
    $gb.BorderThickness = 1; $gb.Cursor = [System.Windows.Input.Cursors]::Hand
    $gb.Tag = [int]$opt.sec
    $gb.Add_Click({ param($s, $e) Set-AllTileSpan ([int]$s.Tag) })
    [void]$u.GlobalSpanStack.Children.Add($gb)
    $script:GlobalSpanBtns[[string]$opt.sec] = $gb
  }
}
function New-Tile([string]$Key, [string]$Caption) {
  $b = New-Object System.Windows.Controls.Border; $b.Style = $root.Resources['Card']; $b.Padding = '14,10,14,8'; $b.Margin = '0,0,12,10'
  $sp = New-Object System.Windows.Controls.StackPanel
  $h = New-Object System.Windows.Controls.DockPanel
  $val = T '-' 17 '#F2F2F0' 'Segoe UI Semibold'; [System.Windows.Controls.DockPanel]::SetDock($val, 'Right'); [void]$h.Children.Add($val)
  $capRow = New-Object System.Windows.Controls.StackPanel; $capRow.Orientation = 'Horizontal'; $capRow.VerticalAlignment = 'Bottom'
  $cap = T $Caption 13.5 '#DADAD5' 'Segoe UI Semibold'; $cap.VerticalAlignment = 'Center'; [void]$capRow.Children.Add($cap)
  if ($Key -eq 'gpu') {
    $vb = New-Object System.Windows.Controls.Button; $vb.Content = 'VRAM'; $vb.Style = $root.Resources['Btn']
    $vb.Height = 20; $vb.Padding = '7,0'; $vb.Margin = '8,0,0,0'; $vb.FontSize = 10.5; $vb.VerticalAlignment = 'Center'
    $vb.Background = Br '#2A2A2A'; $vb.BorderBrush = Br '#3E3E3E'; $vb.Foreground = Br '#DADAD5'
    $vb.ToolTip = (L 'Dedicated GPU memory (VRAM)')
    $vb.Add_Click({ Open-VramPage })
    $script:GpuVramBtn = $vb
    [void]$capRow.Children.Add($vb)
  }
  [void]$h.Children.Add($capRow)
  [void]$sp.Children.Add($h)
  $pb = New-Object System.Windows.Controls.Border; $pb.BorderBrush = (Br '#3A3A3A'); $pb.BorderThickness = 1; $pb.Background = (Br '#181818'); $pb.Margin = '0,6,0,5'
  $cv = New-Object System.Windows.Controls.Canvas; $cv.Height = 56; $cv.ClipToBounds = $true; $pb.Child = $cv; [void]$sp.Children.Add($pb)
  $f = New-Object System.Windows.Controls.DockPanel
  $spanBtn = New-Object System.Windows.Controls.Button; $spanBtn.Content = "60s $([char]0x25BE)"; $spanBtn.Style = $root.Resources['Btn']
  $spanBtn.Height = 19; $spanBtn.Padding = '6,0'; $spanBtn.Margin = '0,0,8,0'; $spanBtn.FontSize = 10.5; $spanBtn.VerticalAlignment = 'Center'
  $spanBtn.Background = Br '#222222'; $spanBtn.BorderBrush = Br '#363636'; $spanBtn.Foreground = Br '#A8B4C4'
  $spanBtn.ToolTip = (L 'Graph time range')
  [System.Windows.Controls.DockPanel]::SetDock($spanBtn, 'Left')
  $cm = New-Object System.Windows.Controls.ContextMenu; $cm.Style = $script:SpanMenuStyle
  foreach ($opt in $script:SpanOpts) {
    $mi = New-Object System.Windows.Controls.MenuItem; $mi.Header = (L $opt.lbl); $mi.Style = $script:SpanItemStyle
    $mi.Tag = @{ Tile = $b; Key = $Key; Sec = [int]$opt.sec; Lbl = (L $opt.lbl); Btn = $spanBtn }
    $mi.Add_Click({ param($s, $e)
      $d = $s.Tag; $d.Tile.Tag.SpanSec = $d.Sec; $d.Btn.Content = "$($d.Lbl) $([char]0x25BE)"
      Update-GlobalSpanHighlight; Redraw-Tile $d.Key
    })
    [void]$cm.Items.Add($mi)
  }
  $cm.Tag = $b
  $cm.Add_Opened({ param($s, $e)
    $curSec = [int]$s.Tag.Tag.SpanSec
    foreach ($it in $s.Items) {
      if ($it.Tag.Sec -eq $curSec) { $it.Foreground = (Br '#66B0FF'); $it.FontWeight = 'SemiBold' }
      else { $it.Foreground = (Br '#E6E6E2'); $it.FontWeight = 'Normal' }
    }
  })
  $spanBtn.Tag = $cm
  $spanBtn.Add_Click({ param($s, $e)
    $m = $s.Tag; $m.PlacementTarget = $s; $m.Placement = 'Top'; $m.IsOpen = $true
  })
  [void]$f.Children.Add($spanBtn)
  $sub = T '' 11.5 '#9A9A95'; $sub.TextWrapping = 'NoWrap'; $sub.TextTrimming = 'CharacterEllipsis'; $sub.VerticalAlignment = 'Center'; $sub.HorizontalAlignment = 'Right'
  [void]$f.Children.Add($sub); [void]$sp.Children.Add($f)
  $fp = New-Object System.Windows.Shapes.Path; $fp.Fill = (Br '#263A86E0'); $fp.IsHitTestVisible = $false
  $lp = New-Object System.Windows.Shapes.Path; $lp.Stroke = (Br $Blue); $lp.StrokeThickness = 1.6; $lp.StrokeLineJoin = 'Round'; $lp.StrokeStartLineCap = 'Round'; $lp.StrokeEndLineCap = 'Round'; $lp.IsHitTestVisible = $false
  $b.Child = $sp; $b.Tag = @{ Key = $Key; Value = $val; Sub = $sub; Canvas = $cv; SpanSec = 60; SpanBtn = $spanBtn; LastArgs = $null; GridW = -1.0; FillPath = $fp; LinePath = $lp }; $b
}
function Ensure-SparkCanvas($Tile) {
  $tag = $Tile.Tag; $cv = $tag.Canvas
  $w = $cv.ActualWidth; if ($w -le 0) { $w = 380 }; $h = $cv.Height
  if ([Math]::Abs($tag.GridW - $w) -gt 0.5) {
    $cv.Children.Clear()
    foreach ($k in 1..3) { $ln = New-Object System.Windows.Shapes.Line; $ln.X1 = 0; $ln.X2 = $w; $ln.Y1 = [Math]::Round($h * $k / 4); $ln.Y2 = $ln.Y1; $ln.Stroke = (Br '#262626'); $ln.StrokeThickness = 1; [void]$cv.Children.Add($ln) }
    foreach ($k in 1..5) { $ln = New-Object System.Windows.Shapes.Line; $ln.Y1 = 0; $ln.Y2 = $h; $ln.X1 = [Math]::Round($w * $k / 6); $ln.X2 = $ln.X1; $ln.Stroke = (Br '#262626'); $ln.StrokeThickness = 1; [void]$cv.Children.Add($ln) }
    [void]$cv.Children.Add($tag.FillPath)
    [void]$cv.Children.Add($tag.LinePath)
    $tag.GridW = $w
  }
  $w
}
function Clear-Spark($Tile) {
  if (-not $Tile) { return }
  [void](Ensure-SparkCanvas $Tile)
  $Tile.Tag.FillPath.Data = $null
  $Tile.Tag.LinePath.Data = $null
  $Tile.Tag.Canvas.ToolTip = $null
}
function Draw-Spark($Tile, $Series, [double]$Min, [double]$Max, [string]$Unit = '%', [double]$TipVal = [double]::NaN, [double]$TipSec = -1.0) {
  $tag = $Tile.Tag; $cv = $tag.Canvas
  $tag.LastArgs = @{ Min = $Min; Max = $Max; Unit = $Unit }
  $w = Ensure-SparkCanvas $Tile; $h = $cv.Height
  $vals = $Series.V; $times = $Series.T; $cnt = $vals.Count
  if ($cnt -lt 2) { Clear-Spark $Tile; return }
  $useTip = (-not [double]::IsNaN($TipVal)) -and ($TipSec -ge $times[$cnt - 1])
  $tEnd = if ($useTip) { $TipSec } else { $times[$cnt - 1] }
  $span = [double]$tag.SpanSec
  $tCut = if ($span -gt 0) { $tEnd - $span } else { $times[0] }
  $lo = 0; $hi = $cnt - 1
  while ($lo -lt $hi) {
    $mid = [int][Math]::Floor(($lo + $hi) / 2)
    if ($times[$mid] -lt $tCut) { $lo = $mid + 1 } else { $hi = $mid }
  }
  $i0 = if ($lo -gt 0 -and $times[$lo] -gt $tCut) { $lo - 1 } else { $lo }
  $vis = $cnt - $i0; if ($vis -lt 2) { Clear-Spark $Tile; return }
  # Stretch-to-fill: when available history is shorter than the selected span (e.g. 7 min in 15 min view), scale across full width
  $avail = $tEnd - $times[$i0]
  if ($span -gt 0 -and $avail -ge $span) {
    $tStart = $tEnd - $span; $win = $span
  } else {
    $tStart = $times[$i0]; $win = [Math]::Max(1.0, $avail)
  }
  $den = [Math]::Max(0.001, $Max - $Min)
  $pts = New-Object 'System.Collections.Generic.List[System.Windows.Point]'
  $vmin = [double]::PositiveInfinity; $vmax = [double]::NegativeInfinity; $vsum = 0.0; $vcnt = 0
  if ($vis -le 220) {
    for ($k = $i0; $k -lt $cnt; $k++) {
      $val = if ($useTip -and $k -eq ($cnt - 1)) { $TipVal } else { $vals[$k] }
      $tk = if ($useTip -and $k -eq ($cnt - 1)) { $TipSec } else { $times[$k] }
      if ($val -lt $vmin) { $vmin = $val }; if ($val -gt $vmax) { $vmax = $val }; $vsum += $val; $vcnt++
      $cvVal = [Math]::Max($Min, [Math]::Min($Max, $val))
      $x = [Math]::Max(0.0, [Math]::Min($w, $w * ($tk - $tStart) / $win))
      $y = [Math]::Max(1.0, [Math]::Min($h - 1.0, $h - 1.5 - ($h - 3.0) * ($cvVal - $Min) / $den))
      [void]$pts.Add([System.Windows.Point]::new($x, $y))
    }
  } else {
    $nb = 160; $bw = $win / $nb; $sums = New-Object 'double[]' $nb; $cnts = New-Object 'int[]' $nb
    for ($k = $i0; $k -lt $cnt; $k++) {
      $val = if ($useTip -and $k -eq ($cnt - 1)) { $TipVal } else { $vals[$k] }
      $tk = if ($useTip -and $k -eq ($cnt - 1)) { $TipSec } else { $times[$k] }
      if ($val -lt $vmin) { $vmin = $val }; if ($val -gt $vmax) { $vmax = $val }; $vsum += $val; $vcnt++
      $b = [int][Math]::Floor(($tk - $tStart) / $bw)
      if ($b -lt 0) { $b = 0 } elseif ($b -ge $nb) { $b = $nb - 1 }
      $sums[$b] += $val; $cnts[$b]++
    }
    for ($b = 0; $b -lt $nb; $b++) {
      if ($cnts[$b] -eq 0) { continue }
      $avgB = [Math]::Max($Min, [Math]::Min($Max, ($sums[$b] / $cnts[$b])))
      $x = [Math]::Max(0.0, [Math]::Min($w, $w * (($b + 0.5) * $bw) / $win))
      $y = [Math]::Max(1.0, [Math]::Min($h - 1.0, $h - 1.5 - ($h - 3.0) * ($avgB - $Min) / $den))
      [void]$pts.Add([System.Windows.Point]::new($x, $y))
    }
  }
  $np = $pts.Count
  if ($np -lt 2) { Clear-Spark $Tile; return }
  if ($vcnt -gt 0) { $cv.ToolTip = ("Min {0:0.#} $([char]0xB7) Avg {1:0.#} $([char]0xB7) Max {2:0.#} {3}" -f $vmin, ($vsum / $vcnt), $vmax, $Unit) }
  $lg = New-Object System.Windows.Media.StreamGeometry; $lctx = $lg.Open()
  $fg = New-Object System.Windows.Media.StreamGeometry; $fctx = $fg.Open()
  $lctx.BeginFigure($pts[0], $false, $false)
  $fctx.BeginFigure([System.Windows.Point]::new($pts[0].X, $h), $true, $true)
  $fctx.LineTo($pts[0], $false, $false)
  if ($np -eq 2) {
    $lctx.LineTo($pts[1], $true, $true)
    $fctx.LineTo($pts[1], $false, $false)
  } else {
    $tau = 0.20; $yLo = 1.0; $yHi = $h - 1.0
    for ($i = 0; $i -lt ($np - 1); $i++) {
      $p0 = $pts[[Math]::Max(0, $i - 1)]; $p1 = $pts[$i]; $p2 = $pts[$i + 1]; $p3 = $pts[[Math]::Min($np - 1, $i + 2)]
      $c1x = [Math]::Max($p1.X, [Math]::Min($p2.X, $p1.X + ($p2.X - $p0.X) * $tau))
      $c1y = [Math]::Max($yLo, [Math]::Min($yHi, $p1.Y + ($p2.Y - $p0.Y) * $tau))
      $c2x = [Math]::Max($p1.X, [Math]::Min($p2.X, $p2.X - ($p3.X - $p1.X) * $tau))
      $c2y = [Math]::Max($yLo, [Math]::Min($yHi, $p2.Y - ($p3.Y - $p1.Y) * $tau))
      $c1 = [System.Windows.Point]::new($c1x, $c1y); $c2 = [System.Windows.Point]::new($c2x, $c2y)
      $lctx.BezierTo($c1, $c2, $p2, $true, $true)
      $fctx.BezierTo($c1, $c2, $p2, $false, $false)
    }
  }
  $fctx.LineTo([System.Windows.Point]::new($pts[$np - 1].X, $h), $false, $false)
  $lctx.Close(); $lg.Freeze()
  $fctx.Close(); $fg.Freeze()
  $tag.FillPath.Data = $fg
  $tag.LinePath.Data = $lg
}
function Redraw-Tile([string]$Key, [double]$TipVal = [double]::NaN, [double]$TipSec = -1.0) {
  $tile = $script:T[$Key]; $ser = $script:Hist[$Key]
  if (-not $tile -or -not $ser -or -not $tile.Tag.LastArgs) { return }
  $la = $tile.Tag.LastArgs
  Draw-Spark $tile $ser $la.Min $la.Max $la.Unit $TipVal $TipSec
}
function Fact([string]$Label, [string]$Value, [string]$Sub, [bool]$First = $false) {
  $b = New-Object System.Windows.Controls.Border; $b.Padding = '16,10'; if (-not $First) { $b.BorderBrush = (Br '#303030'); $b.BorderThickness = '1,0,0,0' }
  $sp = New-Object System.Windows.Controls.StackPanel
  [void]$sp.Children.Add((T $Label.ToUpper() 11 '#8A8A85' 'Segoe UI Semibold'))
  $v = T $Value 15 '#F2F2F0' 'Segoe UI Semibold'; $v.Margin = '0,3,0,0'; $v.TextWrapping = 'NoWrap'; $v.TextTrimming = 'CharacterEllipsis'; [void]$sp.Children.Add($v)
  $x = T $Sub 11.5 '#8A8A85'; $x.TextWrapping = 'NoWrap'; $x.TextTrimming = 'CharacterEllipsis'; if ($Sub) { $x.ToolTip = $Sub }; [void]$sp.Children.Add($x)
  $b.Child = $sp; $b.Tag = $v; $b
}
function Spec([string]$Label, [string]$Value, [bool]$Last = $false) {   # one table row: label, value
  $b = New-Object System.Windows.Controls.Border; $b.Padding = '0,6'; if (-not $Last) { $b.BorderBrush = (Br '#2A2A2A'); $b.BorderThickness = '0,0,0,1' }
  $g = New-Object System.Windows.Controls.Grid
  foreach ($wd in '108', '*') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $wd; $g.ColumnDefinitions.Add($cd) }
  $l = T $Label 12.5 '#8A8A85'; $l.TextWrapping = 'NoWrap'; $l.TextTrimming = 'CharacterEllipsis'; $l.Margin = '0,0,8,0'; if ($Label) { $l.ToolTip = $Label }
  $m = T $Value 12.5 '#E6E6E2'; $m.TextWrapping = 'NoWrap'; $m.TextTrimming = 'CharacterEllipsis'; if ($Value) { $m.ToolTip = $Value }; [System.Windows.Controls.Grid]::SetColumn($m, 1)
  [void]$g.Children.Add($l); [void]$g.Children.Add($m); $b.Child = $g; $b.Tag = $m; $b
}
function Bar([double]$Frac, [string]$Color) {   # used part as a star column - no size events needed
  $f = [Math]::Max(0.01, [Math]::Min(1, $Frac))
  $g = New-Object System.Windows.Controls.Grid; $g.Height = 4; $g.Margin = '0,5,0,3'
  foreach ($wd in $f, (1 - $f)) { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = [System.Windows.GridLength]::new([Math]::Max(0.0001, $wd), 'Star'); $g.ColumnDefinitions.Add($cd) }
  $bg = New-Object System.Windows.Controls.Border; $bg.Background = (Br '#303030'); [System.Windows.Controls.Grid]::SetColumnSpan($bg, 2); [void]$g.Children.Add($bg)
  $fg = New-Object System.Windows.Controls.Border; $fg.Background = (Br $Color); [void]$g.Children.Add($fg); $g
}

$script:T = @{ cpu = (New-Tile 'cpu' 'Processor'); gpu = (New-Tile 'gpu' 'Graphics card'); ram = (New-Tile 'ram' 'Memory'); temp = (New-Tile 'temp' 'Temperature') }
foreach ($k in 'cpu', 'gpu', 'ram', 'temp') { [void]$u.Tiles.Children.Add($script:T[$k]) }
Update-GlobalSpanHighlight

function Show-Page([string]$Name) {
  if ($Name -eq 'Vram') { $Name = 'Graphics' }
  foreach ($p in 'Overview', 'Power', 'Graphics', 'Controller', 'Health', 'Tools', 'Updates', 'Support', 'WhatsNew', 'FixReport') { $u["Page$p"].Visibility = if ($p -eq $Name) { 'Visible' } else { 'Collapsed' } }
  if ($u.PageCu -and $u.PageCu.Visibility -eq 'Visible') { $u.PageCu.Visibility = 'Collapsed'; Update-CuUi }   # v1.8.8: leaving the confirmation = Cancel
  if ($u["Nav$Name"]) { $u["Nav$Name"].IsChecked = $true }
  else { foreach ($p in 'Overview', 'Power', 'Graphics', 'Controller', 'Health', 'Tools', 'Updates') { $u["Nav$p"].IsChecked = $false } }   # Support has no nav entry
  if ($Name -eq 'Overview') { foreach ($tk in 'cpu','gpu','ram','temp') { Redraw-Tile $tk } }
  if ($Name -eq 'Power') { Draw-FanCurve }
  if ($Name -eq 'Graphics') { Load-GraphicsUi; if ($u.GfxScroll) { $u.GfxScroll.ScrollToTop() } }
  if ($Name -eq 'Controller') { Load-ControllerUi; Update-ControllerLive; if ($u.CtrlScroll) { $u.CtrlScroll.ScrollToTop() } }
  if ($Name -eq 'Tools') { Fill-WindowsTweaks }
  if ($Name -eq 'WhatsNew') { Fill-News }
}
function Get-Uptime($Boot) { $up = (Get-Date) - $Boot; if ($up.TotalDays -ge 1) { '{0} d {1} h' -f [int][Math]::Floor($up.TotalDays), $up.Hours } else { '{0} h {1} min' -f [int][Math]::Floor($up.TotalHours), $up.Minutes } }
$script:LastDiskSig = ''
function Get-DiskSig($Disks, $Checks) {
  $p1 = (@($Disks) | ForEach-Object {
    $vs = (@($_.Vols) | ForEach-Object { "$($_.DriveLetter):$([Math]::Round([double]$_.SizeRemaining / 1MB)):$([Math]::Round([double]$_.Size / 1MB))" }) -join ','
    "$($_.Name)|$($_.Bus)|$($_.Size)|$vs"
  }) -join ';'
  $p2 = if ($Checks -and $Checks.drives) {
    (@($Checks.drives) | ForEach-Object { "$($_.drive)=$($_.readMBs)/$($_.writeMBs)/$($_.verified)/$($_.result)" }) -join ','
  } else { '' }
  "$p1##$p2"
}
function Fill-Disks($DiskList) {
  $script:LastDiskSig = Get-DiskSig $DiskList $(if ($script:Info) { $script:Info.Checks } else { $null })
  $u.Disks.Children.Clear(); $shown = @($DiskList); $dn = 0   # v1.6: all drives - the list scrolls, three fit without scrolling
  foreach ($d in $shown) {
    $dn++; $row = New-Object System.Windows.Controls.Border; $row.Padding = '0,4'; if ($dn -lt $shown.Count) { $row.BorderBrush = (Br '#2A2A2A'); $row.BorderThickness = '0,0,0,1' }
    $sp = New-Object System.Windows.Controls.StackPanel
    $top = New-Object System.Windows.Controls.DockPanel
    $sz = T (Size $d.Size) 12.5 '#8A8A85'; [System.Windows.Controls.DockPanel]::SetDock($sz, 'Right'); [void]$top.Children.Add($sz)
    $nm = T $d.Name 12.5 '#E6E6E2'; $nm.TextWrapping = 'NoWrap'; $nm.TextTrimming = 'CharacterEllipsis'; [void]$top.Children.Add($nm)
    [void]$sp.Children.Add($top)
    $bus = switch ($d.Bus) { 'NVMe' { L 'Internal M.2' } 'USB' { 'USB' } default { $d.Bus } }
    $v = @($d.Vols | Where-Object { $_.Size -gt 0 })
    if ($v.Count) {
      $tot = ($v | Measure-Object -Property Size -Sum).Sum; $used = $tot - ($v | Measure-Object -Property SizeRemaining -Sum).Sum
      [void]$sp.Children.Add((Bar ($used / $tot) $(if ($used / $tot -gt 0.9) { '#E5534B' } else { $Blue })))
      # v1.5/v1.6: read/write speed of the last drive check (PSWSelfCheck -> checks.json 'drives') as two small tiles at the
      # right of the free-space line - read blue, write green
      $ln = New-Object System.Windows.Controls.DockPanel
      $inv = [Globalization.CultureInfo]::InvariantCulture
      function Speed([double]$Mb) { if ($Mb -ge 1000) { [string]::Format($inv, '{0:0.00} GB/s', $Mb / 1000) } else { [string]::Format($inv, '{0:0} MB/s', $Mb) } }
      function Tile([string]$Arrow, [string]$Value, [string]$Color) {
        $b = New-Object System.Windows.Controls.Border; $b.Background = (Br '#24282E'); $b.CornerRadius = 4; $b.Padding = '6,0,7,1'; $b.Margin = '6,0,0,0'
        $sp2 = New-Object System.Windows.Controls.StackPanel; $sp2.Orientation = 'Horizontal'
        $a = T $Arrow 11.5 $Color 'Segoe UI Semibold'; $a.Margin = '0,0,5,0'
        $v2 = T $Value 11.5 '#E6E6E2' 'Segoe UI Semibold'; $v2.TextWrapping = 'NoWrap'
        [void]$sp2.Children.Add($a); [void]$sp2.Children.Add($v2); $b.Child = $sp2; $b }
      $tiles = New-Object System.Windows.Controls.StackPanel; $tiles.Orientation = 'Horizontal'; $tiles.VerticalAlignment = 'Center'; $tiles.Margin = '12,0,0,0'
      $sysDrv = "$($env:SystemDrive)".TrimEnd('\')
      $dcs = @($v | ForEach-Object { $x = $_; $dc = @($script:Info.Checks.drives | Where-Object { $_.drive -eq "$($x.DriveLetter):" }) | Select-Object -First 1; if ($dc) { $dc } })
      $failDc = @($dcs | Where-Object { $_.result -match 'mismatch|failed' }) | Select-Object -First 1
      $verDcs = @($dcs | Where-Object { $_.verified })
      $repDc = if ($verDcs.Count) {
        $osDc = @($verDcs | Where-Object { $_.drive -eq $sysDrv }) | Select-Object -First 1
        if ($osDc) { $osDc } else { $verDcs | Sort-Object readMBs -Descending | Select-Object -First 1 }
      } else { $null }
      if ($repDc) {
        [void]$tiles.Children.Add((Tile ([string][char]0x2193) (Speed $repDc.readMBs) '#3A86E0'))
        [void]$tiles.Children.Add((Tile ([string][char]0x2191) (Speed $repDc.writeMBs) '#7BC67E'))
        if ($verDcs.Count -gt 1) {
          $partsTip = (@($verDcs | ForEach-Object { [string]::Format($inv, "{0} $([char]0x2193) {1:N0} / $([char]0x2191) {2:N0} MB/s", $_.drive, $_.readMBs, $_.writeMBs) }) -join ', ')
          $tiles.ToolTip = (L 'Drive test') + ": $partsTip"
        } else {
          $tiles.ToolTip = [string]::Format($inv, (L 'Drive test: read {0:N0} MB/s, write {1:N0} MB/s - written and read back without errors.'), $repDc.readMBs, $repDc.writeMBs)
        }
      } elseif ($failDc) {
        [void]$tiles.Children.Add((Tile '!' (L 'test failed') '#E5534B'))
        $tiles.ToolTip = (L 'Drive test') + ": $($failDc.result)"
      }
      if ($tiles.Children.Count) { [System.Windows.Controls.DockPanel]::SetDock($tiles, 'Right'); [void]$ln.Children.Add($tiles) }
      $volParts = @($v | ForEach-Object { "$($_.DriveLetter): $(Size $_.SizeRemaining) $(L 'free')" })
      $it = $script:Info.InstallTelemetry
      $itTip = if ($it -and @($v | Where-Object { "$($_.DriveLetter):" -eq $env:SystemDrive }).Count -and $it.targetPortLabel) {
        [string]::Format($inv, (L 'Installed via {0} (WinPE read {1} MB/s, install avg {2} MB/s).'), [string]$it.targetPortLabel, [int]$it.targetReadMBs, [math]::Round([double]$it.avgMBs))
      } else { $null }
      if ($v.Count -eq 1) {
        $fr = T ((@($bus) + $volParts | Where-Object { $_ }) -join ', ') 11.5 '#8A8A85'; $fr.TextWrapping = 'NoWrap'; $fr.TextTrimming = 'CharacterEllipsis'; $fr.VerticalAlignment = 'Center'
        if ($itTip) { $fr.ToolTip = $itTip }
        [void]$ln.Children.Add($fr); [void]$sp.Children.Add($ln)
      } else {
        $busEl = T ((@($bus, (LF '{0} partitions' @($v.Count))) | Where-Object { $_ }) -join " $([char]0xB7) ") 11.5 '#8A8A85'; $busEl.TextWrapping = 'NoWrap'; $busEl.TextTrimming = 'CharacterEllipsis'; $busEl.VerticalAlignment = 'Center'
        [void]$ln.Children.Add($busEl); [void]$sp.Children.Add($ln)
        $partLine = T ($volParts -join "  $([char]0xB7)  ") 11.5 '#8A8A85'; $partLine.TextWrapping = 'Wrap'; $partLine.Margin = '0,2,0,0'
        if ($itTip) { $partLine.ToolTip = $itTip }
        [void]$sp.Children.Add($partLine)
      }
    } else { [void]$sp.Children.Add((T ((@($bus, (L 'no drive letter')) | Where-Object { $_ }) -join ', ') 11.5 '#8A8A85')) }
    $row.Child = $sp; [void]$u.Disks.Children.Add($row)
  }
  # the visible height is that of the first three drives; more drives scroll (a little room on the right for the scrollbar)
  $hgt = 0.0; foreach ($r in @($u.Disks.Children | Select-Object -First 3)) { $r.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity)); $hgt += $r.DesiredSize.Height }
  if ($hgt -gt 0) { $u.DiskScroll.MaxHeight = [Math]::Ceiling($hgt) + 1 }
  $u.Disks.Margin = $(if ($shown.Count -gt 3) { '0,0,10,0' } else { '0' })
}
function Fill-Overview($i) {
  $script:IsPro = [bool]$i.IsPro
  $con = $i.Console
  $model = if ($con -and $con.model) { $con.model } elseif ($script:IsPro) { 'PlayStation 5 (Pro)' } else { 'PlayStation 5' }
  if ($script:IsPro -and $model -eq 'PlayStation 5') { $model = 'PlayStation 5 (Pro)' }
  $board = if ($con -and $con.board -and $con.board -notmatch 'unknown') { LF 'Board {0}' @($con.board) } elseif ($con -and $con.boardId -and -not $con.chassis) { LF 'Board id {0}' @($con.boardId) } else { '' }   # v1.6: the long board id only when nothing else names the console
  $board = ((@($(if ($con -and $con.systemSoftware) { LF 'System software {0}' @($con.systemSoftware) }), $(if ($con -and $con.chassis) { LF 'Chassis {0}' @($con.chassis) }), $board) | Where-Object { $_ }) -join ', ')
  if ($board) { $board = $board.Substring(0, 1).ToUpper() + $board.Substring(1) }
  $fwRel = if ($i.Firmware -match '(r\d+(\.\d+)+)') { $Matches[1] } else { $i.Firmware }
  $u.Facts.Children.Clear()
  [void]$u.Facts.Children.Add((Fact 'Console' $model $board $true))
  [void]$u.Facts.Children.Add((Fact 'PSWloader' $i.Version (LF 'Firmware {0}' @($fwRel))))
  [void]$u.Facts.Children.Add((Fact 'Windows' "$($i.Windows -replace '^Windows ', '') $($i.WinVer)" "Build $($i.WinBuild)"))
  $script:UpFact = Fact 'Running for' (Get-Uptime $i.Boot) (LF 'since {0}' @($i.Boot.ToString('dd.MM. HH:mm'))); [void]$u.Facts.Children.Add($script:UpFact)
  $u.Specs.Children.Clear()
  $script:CpuSpec = Spec 'Processor' "$($i.Cpu), $(if ($i.Cores) { "$($i.Cores) $(L 'cores'), " })$($i.Threads) $(L 'threads')"; [void]$u.Specs.Children.Add($script:CpuSpec)
  $cuTag = if ($script:IsPro) {
    if ($i.Viola -and $i.Viola.State -eq 1 -and $i.Viola.WgpAfter -ge 30) { L '60 CU · Viola' }
    elseif ($i.Viola -and $i.Viola.State -eq 1 -and $i.Viola.WgpAfter -gt 0) { "$($i.Viola.WgpAfter * 2) CU" }
    elseif ($i.Viola -and $i.Viola.State -eq 2) { L 'Base FW fallback' }
    else { '' }
  } elseif ($i.CuModeApplied -eq 40) { L '40 CU' } else { L '36 CU' }
  $script:GpuSpec = Spec 'Graphics card' ((@($i.Gpu, $cuTag) | Where-Object { $_ }) -join " $([char]0xB7) "); [void]$u.Specs.Children.Add($script:GpuSpec)
  $gpuVerTxt = if ($i.UmdVersion) { "$($i.GpuDriver) $([char]0xB7) UMD $($i.UmdVersion)" } else { "$($i.GpuDriver)" }
  $script:GpuDrvSpec = Spec 'GPU driver' ((@($gpuVerTxt, $(if ($i.Vram) { "$(Size $i.Vram) VRAM" })) | Where-Object { $_ }) -join " $([char]0xB7) "); [void]$u.Specs.Children.Add($script:GpuDrvSpec)
  $script:MemSpec = Spec 'Memory' (L "$(Size $i.RamTotal) usable by Windows"); [void]$u.Specs.Children.Add($script:MemSpec)
  $script:DispSpec = Spec 'Display' ((@($i.Display, $i.Monitor) | Where-Object { $_ }) -join ', '); [void]$u.Specs.Children.Add($script:DispSpec)
  $script:NetSpec = Spec 'Network' $i.Net $true; [void]$u.Specs.Children.Add($script:NetSpec)
  Fill-Disks $i.Disks
  $u.SideVersion.Text = "PSWloader $($i.Version)`n$(LF 'Firmware {0}' @($fwRel))"
}
$script:TipAnim = @{}
function Update-Live([switch]$Sample, [switch]$BackgroundOnly) {
  $th = Read-Thermal
  if (-not $Sample) { if (-not $script:Pc) { $script:Pc = New-Counters }
    $p = $script:Pc
    if ($p.pdh) {
      $p.pdh.Collect()
      $cpuRaw = $p.pdh.Cpu
      $availRaw = $p.pdh.Avail
      $ramRaw = if ($script:Info.RamTotal -gt 0 -and $availRaw -gt 0) { 100 * (1 - $availRaw / $script:Info.RamTotal) } else { 0 }
      $dskRaw = if ($p.pdh.Disk -ge 0) { $p.pdh.Disk } else { $null }
      $rxRaw = $p.pdh.Rx
      $txRaw = $p.pdh.Tx
      $vdRaw = if ($p.pdh.VramDed -ge 0) { $p.pdh.VramDed } else { $null }
      $vs = if ($p.pdh.VramDed -ge 0) { $p.pdh.VramShr } else { 0.0 }
    } else {
      $cpuRaw = if ($p.cpu) { [Math]::Min(100, $p.cpu.NextValue()) } else { 0 }
      $availRaw = if ($p.mem) { $p.mem.NextValue() } else { 0 }
      $ramRaw = if ($script:Info.RamTotal -gt 0 -and $availRaw -gt 0) { 100 * (1 - $availRaw / $script:Info.RamTotal) } else { 0 }
      $dskRaw = if ($p.disk) { [Math]::Max(0, 100 - [Math]::Min(100, $p.disk.NextValue())) } else { $null }
      $rxRaw = 0.0; foreach ($c in $p.rx) { try { $rxRaw += $c.NextValue() } catch { } }
      $txRaw = 0.0; foreach ($c in $p.tx) { try { $txRaw += $c.NextValue() } catch { } }
      $vdRaw = $null; $vs = 0   # the adapter with the most dedicated memory in use (the Basic Render Driver has none)
      for ($k = 0; $k -lt $p.vd.Count; $k++) { try { $d = [double]$p.vd[$k].NextValue(); if ($null -eq $vdRaw -or $d -gt $vdRaw) { $vdRaw = $d; $vs = [double]$p.vs[$k].NextValue() } } catch { } }
    }
    $nowSec = ((Get-Date) - $script:HistT0).TotalSeconds
    $cpuSm = Smooth-Metric 'cpu' $cpuRaw 0.18 0.45 15.0 1.5
    $ramSm = Smooth-Metric 'ram' $ramRaw 0.20 0.50 5.0 0.8
    $avSm = if ($availRaw -gt 0) { Smooth-Metric 'avail' $availRaw 0.20 0.50 256MB 24MB } else { @{ Val = 0; Shown = 0 } }
    $avail = $avSm.Shown
    $dsk = if ($null -ne $dskRaw) { [int][Math]::Round((Smooth-Metric 'disk' $dskRaw 0.16 0.45 25.0 2.0).Shown) } else { $null }
    $rx = (Smooth-Metric 'netRx' $rxRaw 0.18 0.50 262144.0 4096.0).Shown
    $tx = (Smooth-Metric 'netTx' $txRaw 0.18 0.50 262144.0 4096.0).Shown
    $vd = if ($null -ne $vdRaw) { (Smooth-Metric 'vd' $vdRaw 0.20 0.50 128MB 12MB).Shown } else { $null }
    $prevCpu = if ($script:Hist.cpu.V.Count) { $script:Hist.cpu.V[$script:Hist.cpu.V.Count - 1] } else { $cpuSm.Val }
    $prevRam = if ($script:Hist.ram.V.Count) { $script:Hist.ram.V[$script:Hist.ram.V.Count - 1] } else { $ramSm.Val }
    Push $script:Hist.cpu $cpuSm.Val $nowSec; Push $script:Hist.ram $ramSm.Val $nowSec
    $nowDt = Get-Date
    $script:TipAnim['cpu'] = @{ Prev = $prevCpu; Target = $cpuSm.Val; TargetSec = $nowSec; At = $nowDt }
    $script:TipAnim['ram'] = @{ Prev = $prevRam; Target = $ramSm.Val; TargetSec = $nowSec; At = $nowDt }
    $cpuDispVal = $cpuSm.Shown; $ramDispVal = $ramSm.Shown
    if ($th.gfx) {
      $gpuSm = Smooth-Metric 'gpu' ([double]$th.gfx.gfx_busy_permille / 10) 0.18 0.45 15.0 1.5
      $prevGpu = if ($script:Hist.gpu.V.Count) { $script:Hist.gpu.V[$script:Hist.gpu.V.Count - 1] } else { $gpuSm.Val }
      Push $script:Hist.gpu $gpuSm.Val $nowSec
      $script:TipAnim['gpu'] = @{ Prev = $prevGpu; Target = $gpuSm.Val; TargetSec = $nowSec; At = $nowDt }
      $gpuDispVal = $gpuSm.Shown
      $rawGpuMhz = (Smooth-Metric 'gpuMhz' ([double]$th.gfx.gfx_measured_mhz) 0.18 0.45 200.0 30.0).Shown
      $gpuMhzVal = [int]([Math]::Round($rawGpuMhz / 10.0) * 10)
    }
    $tempRaw = if ($th.fan) { $(if ($th.fan.zone0_mainsoc) { [double]$th.fan.zone0_mainsoc } else { [double]$th.fan.tctl_c }) } else { $null }
    if ($null -ne $tempRaw) {
      $tempSm = Smooth-Metric 'temp' $tempRaw 0.18 0.45 5.0 0.7
      $prevTemp = if ($script:Hist.temp.V.Count) { $script:Hist.temp.V[$script:Hist.temp.V.Count - 1] } else { $tempSm.Val }
      Push $script:Hist.temp $tempSm.Val $nowSec
      $script:TipAnim['temp'] = @{ Prev = $prevTemp; Target = $tempSm.Val; TargetSec = $nowSec; At = $nowDt }
      $tempDispVal = $tempSm.Shown
      $dutyDispVal = [int][Math]::Round((Smooth-Metric 'fan' ([double]$th.fan.duty_percent) 0.18 0.45 8.0 1.5).Shown)
    }
    if ($BackgroundOnly) { return }
  } else {
    $avail = $script:Info.RamTotal * (1 - $script:Hist.ram.V[$script:Hist.ram.V.Count - 1] / 100); $dsk = 2; $rx = 14336; $tx = 3072
    if (-not $script:Info.Vram -or [double]$script:Info.Vram -le 0) { $script:Info.Vram = 5120MB }
    $vd = 328MB; $vs = 272MB
    $cpuDispVal = $script:Hist.cpu.V[$script:Hist.cpu.V.Count - 1]
    $ramDispVal = $script:Hist.ram.V[$script:Hist.ram.V.Count - 1]
    $gpuDispVal = $script:Hist.gpu.V[$script:Hist.gpu.V.Count - 1]; $gpuMhzVal = 2219
    $tempDispVal = $script:Hist.temp.V[$script:Hist.temp.V.Count - 1]; $dutyDispVal = 32
  }
  $vramMbShow = if ($null -ne $vd) { if ($Sample) { [int][Math]::Round($vd / 1MB) } else { [int]([Math]::Round(($vd / 1MB) / 4.0) * 4) } } else { 0 }
  $vram = if ($null -ne $vd -and $script:Info.Vram -gt 0) {
    (L '{0} MB / {1} MB in use') -f $vramMbShow, ([int][Math]::Round([double]$script:Info.Vram / 1MB))
  } elseif ($null -ne $vd) {
    (L '{0:0.0} GB VRAM in use') -f (($vd + $vs) / 1GB)
  } else { '' }
  $vtip = if ($null -ne $vd) { (L 'Video memory in use: {0:0.0} GB dedicated + {1:0.0} GB shared (system memory)') -f ($vd / 1GB), ($vs / 1GB) } else { $null }
  if ($null -ne $dsk) { $u.DiskLive.Text = (L 'activity {0} %') -f [int]$dsk }
  if ($script:MemSpec -and $script:Info.RamTotal -gt 0 -and $avail -gt 0) {
    $script:MemSpec.Tag.Text = (L '{0} / {1} used ({2} free)') -f (Size ($script:Info.RamTotal - $avail)), (Size $script:Info.RamTotal), (Size $avail)
  }
  if ($script:NetSpec) { $script:NetSpec.Tag.Text = "$($script:Info.Net)  $([char]0x2193) $(Rate $rx)  $([char]0x2191) $(Rate $tx)"; $script:NetSpec.Tag.ToolTip = $script:NetSpec.Tag.Text }
  if ($script:UpFact) { $script:UpFact.Tag.Text = Get-Uptime $script:Info.Boot }
  $t = $script:T
  $t.cpu.Tag.Value.Text = '{0:0} %' -f $cpuDispVal; $t.cpu.Tag.Sub.Text = "$(if ($script:Info.Cores) { "$($script:Info.Cores) $(L 'cores'), " })$($script:Info.Threads) $(L 'threads')"
  if ($Sample) { Draw-Spark $t.cpu $script:Hist.cpu 0 100 } else { Draw-Spark $t.cpu $script:Hist.cpu 0 100 '%' $prevCpu $nowSec }
  $t.ram.Tag.Value.Text = '{0:0} %' -f $ramDispVal; $t.ram.Tag.Sub.Text = (L '{0} of {1} in use') -f (Size ($script:Info.RamTotal - $avail)), (Size $script:Info.RamTotal)
  if ($Sample) { Draw-Spark $t.ram $script:Hist.ram 0 100 } else { Draw-Spark $t.ram $script:Hist.ram 0 100 '%' $prevRam $nowSec }
  if ($th.gfx -or $Sample) {
    $mhz = $gpuMhzVal
    $t.gpu.Tag.Value.Text = '{0:0} %' -f $gpuDispVal; $t.gpu.Tag.Sub.Text = (@("$mhz MHz", $vram) | Where-Object { $_ }) -join " $([char]0xB7) "; $t.gpu.Tag.Sub.ToolTip = $vtip
    if ($Sample) { Draw-Spark $t.gpu $script:Hist.gpu 0 100 } else { Draw-Spark $t.gpu $script:Hist.gpu 0 100 '%' $prevGpu $nowSec }
  } else { $t.gpu.Tag.Value.Text = '-'; $t.gpu.Tag.Sub.Text = $(if ($vram) { $vram } else { L 'no values from the console yet' }); Clear-Spark $t.gpu }
  if ($th.fan -or $Sample) {
    $duty = $dutyDispVal; $soc = $tempDispVal
    $t.temp.Tag.Value.Text = "{0:0} $([char]0xB0)C" -f $soc; $t.temp.Tag.Sub.Text = (L 'SoC, fan at {0} %') -f $duty
    if ($Sample) { Draw-Spark $t.temp $script:Hist.temp 30 100 "$([char]0xB0)C" } else { Draw-Spark $t.temp $script:Hist.temp 30 100 "$([char]0xB0)C" $prevTemp $nowSec }
    $script:LiveSoC = $soc; $script:LiveFan = $duty
    $u.FanLiveReadout.Text = (L "SoC {0:0.0} $([char]0xB0)C  $([char]0xB7)  Fan {1} %") -f $soc, $duty
    if ($u.PagePower.Visibility -eq 'Visible') { Draw-FanCurve }
  } else { $t.temp.Tag.Value.Text = '-'; $t.temp.Tag.Sub.Text = (L 'no values from the console yet'); Clear-Spark $t.temp }
}

# ---------------------------------------------------------------- health
# v1.2: callers wrap it in @() - Windows PowerShell 5.1 unrolls a one-item result to a PSCustomObject without .Count (otherwise
# Troubleshoot stayed grey with exactly one fixable problem)
# v1.6: display layer - the check names in checks.json stay as they are
# (Troubleshooting and the v1.3 build refer to them). Category order, title, short text for a passed check.
$script:HealthCats = @('PSWloader', 'Security', 'Drivers', 'Cooling & power', 'Storage', 'Network & system', 'Other')
$script:HealthList = @(   # check name, category, title, text when it passed - in display order (consistent names)
  @('PSWloader',            'PSWloader',        'Installed version',   'PSWloader is installed and up to date.'),
  @('Firmware',             'PSWloader',        'Boot firmware',       'Windows was started by the PSWloader firmware.'),
  @('PSWloader Watch',      'PSWloader',        'Background check',    'PSWloader keeps checking the system in the background.'),
  @('Console',              'PSWloader',        'Console',             'The console model was recognised.'),
  @('Hardware',             'PSWloader',        'Same hardware',       'Same console and SSD as at the installation.'),
  @('Restart',              'PSWloader',        'Pending restart',     'Nothing waits for a restart.'),
  @('Secure Boot & CKS',    'Security',         'Secure Boot',         'Secure Boot is on and test signing is off.'),
  @('Test signing',         'Security',         'Test signing',        'Test signing is set up as PSWloader needs it.'),
  @('TPM 2.0',              'Security',         'TPM 2.0',             'The TPM 2.0 device is running.'),
  @('CKS 2026 policy',      'Security',         'Signing policy',      'The PSWloader driver signing policy is active.'),
  @('Signed drivers',       'Security',         'Driver signatures',   'All PSWloader drivers carry a valid signature.'),
  @('Windows Edition',      'Security',         'Windows edition',     'Windows edition is supported.'),
  @('Graphics driver',      'Drivers',          'Graphics driver',     'The PS5 graphics driver is running.'),
  @('Graphics',             'Drivers',          'Graphics driver',     'The PS5 graphics driver is running.'),
  @('Graphics settings',    'Drivers',          'Graphics settings',   'The graphics driver settings are in place.'),
  @('Display mode',         'Drivers',          'Display mode',        'Normal display mode (monitor resolutions enabled).'),
  @('Wi-Fi driver',         'Drivers',          'Wi-Fi driver',        'The Wi-Fi driver is running.'),
  @('Ethernet driver',      'Drivers',          'Ethernet driver',     'The Ethernet driver is running.'),
  @('Bluetooth driver',     'Drivers',          'Bluetooth driver',    'The Bluetooth driver is running.'),
  @('Power and fan driver', 'Drivers',          'Power & fan driver',  'The power and fan driver is running.'),
  @('HDMI audio',           'Drivers',          'HDMI sound',          'HDMI sound works.'),
  @('PCVR / VR readiness',  'Drivers',          'PCVR / VR',           'PCVR and VR settings are ready.'),
  @('PS5 Pro GPU',          'Drivers',          'PS5 Pro GPU',         'All 60 compute units are active.'),
  @('Other devices',        'Drivers',          'Other devices',       'No other device reports a problem.'),
  @('Temperature',          'Cooling & power',  'Temperature',         'The console runs at a normal temperature.'),
  @('Thermal control',      'Cooling & power',  'Fan control',         'The fan follows the temperature.'),
  @('Thermal guard',        'Cooling & power',  'Overheat protection', 'The console is protected against overheating.'),
  @('Power button',         'Cooling & power',  'Power button',        'The power button shuts Windows down cleanly.'),
  @('Internal M.2 SSD',     'Storage',          'Internal SSD',        'The internal SSD reports no problem.'),
  @('Free space',           'Storage',          'Free space',          'There is enough free space on the system drive.'),
  @('USB disk mode',        'Storage',          'USB disk mode',       'USB drives use the stable mode.'),
  @('Drive check',          'Storage',          'Drive test',          'The drive test ran.'),
  @('Network',              'Network & system', 'Network',             'Connected to a network.'),
  @('Wi-Fi',                'Network & system', 'Wi-Fi chip',          'The Wi-Fi chip is answering.'),
  @('Wi-Fi (IW620)',        'Network & system', 'Wi-Fi chip',          'The Wi-Fi chip is answering.'),
  @('Services',             'Network & system', 'Windows services',    'No service stopped unexpectedly in the last 24 hours.'),
  @('Crashes',              'Network & system', 'Crashes',             'No crash in the last 7 days.'),
  @('Start history',        'Network & system', 'Recent starts',       'The recent starts went normally.'))
$script:HealthMap = @{}; $script:HealthOrder = @{}; $k0 = 0
foreach ($e in $script:HealthList) { $script:HealthMap[$e[0]] = @($e[1], $e[2], $e[3]); $script:HealthOrder[$e[0]] = $k0++ }
function Get-HealthOrder($c) { $n = [string]$c.name; if ($n -match '^Drive [A-Z]:$') { $script:HealthOrder['Internal M.2 SSD'] + 0.01 * ([int][char]$n[6] - 64) } elseif ($script:HealthOrder.ContainsKey($n)) { $script:HealthOrder[$n] } else { 999 } }
function Get-HealthView($c) {   # -> category, title, text shown for this check
  $n = [string]$c.name
  if ($n -match '^Drive ([A-Z]:)$') { return @('Storage', "Drive $($Matches[1])", $(if ([int]$c.state -eq 0) { 'Read and write test passed.' } else { [string]$c.detail })) }
  $m = $script:HealthMap[$n]
  if ($m) { @($m[0], $m[1], $(if ([int]$c.state -eq 0) { $m[2] } else { [string]$c.detail })) } else { @('Other', $n, [string]$c.detail) }
}
# v1.9: an installed update waits for its restart(s) (the update worker's status, or the reboot cover marker until ps5-postboot has
# applied everything): the new drivers are not loaded yet, so checks may fail - they show orange (not red), the status says a
# restart is pending, and no Windows notification comes. Normally the full-screen update view covers this time anyway.
$script:BootTime = try { (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch { Get-Date }
function Test-UpdRestartPending {   # v1.9.9: PSWloader-only pending restart (volatile key auto-cleared by kernel on every reboot; immune to Windows Updates & NTP clock jumps)
  try {
    $prk = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\PendingRestart' -ErrorAction SilentlyContinue
    if ($prk) { if ([string]$prk.Reason -eq 'repair') { return 'repair' } else { return 'update' } }
  } catch { }
  $nowBound = (Get-Date).AddMinutes(2)
  try { $st = Get-Content "$env:ProgramData\PSWloader\update\status.json" -Raw -ErrorAction Stop | ConvertFrom-Json
        $stAt = [datetime]$st.at
        if (@('installing', 'restarting') -contains [string]$st.phase -and $stAt -gt $script:BootTime -and $stAt -le $nowBound) { return 'update' } } catch { }
  try { $mf = Get-Item -LiteralPath 'C:\PSWSetup\Update\reboot-pending.txt' -ErrorAction Stop
        if ($mf.LastWriteTime -gt $script:BootTime -and $mf.LastWriteTime -le $nowBound) { return 'update' } } catch { }
  # v1.9.2: a troubleshooting repair of this Windows session that needs a restart (the sign-in check shows no window for it)
  try { $f = Get-Item -LiteralPath $FixResult -ErrorAction Stop
        if ($f.LastWriteTime -gt $script:BootTime -and $f.LastWriteTime -le $nowBound -and (Get-Content -LiteralPath $FixResult -Raw | ConvertFrom-Json).restart) { return 'repair' } } catch { }
  $null
}
function Fill-Health($i) {
  # v1.6: the periodic check (SYSTEM task, every start + every 6 hours) and the
  # live checks of this window (every 30 s) are merged - a live result replaces the periodic one with the same name.
  $ch = $i.Checks; $u.HealthList.Children.Clear()
  $list = New-Object System.Collections.Generic.List[object]
  $pend = [bool]$script:HealthPending; $periodic = @{}
  $live = @($script:LiveChecks); $liveNames = @($live | ForEach-Object { $_.name })
  if ($ch) { foreach ($c in @($ch.checks)) { $periodic[[string]$c.name] = $true; if ($liveNames -notcontains $c.name) { $list.Add($c) } } }
  foreach ($c in $live) { $list.Add($c) }
  $updPend = Test-UpdRestartPending
  if ($updPend) { for ($k = 0; $k -lt $list.Count; $k++) { if ([int]$list[$k].state -ge 2) { $o = $list[$k].PSObject.Copy(); $o.state = 1; $list[$k] = $o } } }
  if (-not $list.Count) {
    $u.StatusDot.Fill = (Br '#7A7A75'); $u.StatusHead.Text = (L 'Not checked yet'); $u.StatusText.Text = ''
    $u.SideDot.Fill = (Br '#7A7A75'); $u.SideState.Text = (L 'Not checked yet')
    $u.HealthSub.Text = (L 'Last check: -'); $u.FixNow.IsEnabled = $false; return }
  $np = @($list | Where-Object { $_.state -eq 2 }).Count; $nn = @($list | Where-Object { $_.state -eq 1 }).Count
  $when = if ($ch) { try { ([datetime]$ch.time).ToString('dd.MM.yyyy HH:mm') } catch { $ch.time } } else { 'not yet' }
  if ($pend) {
    $u.StatusDot.Fill = (Br '#7A7A75'); $u.StatusHead.Text = (L 'Checking ...'); $u.StatusText.Text = ''; $u.StatusText.Visibility = 'Collapsed'
    $u.SideDot.Fill = (Br '#7A7A75'); $u.SideState.Text = (L 'Checking ...')
  } else {
    if ($np) { $col = '#E5534B'; $u.StatusHead.Text = (L "$np problem$(if ($np -gt 1) { 's' })") }
    elseif ($nn) { $col = '#E8A33D'; $u.StatusHead.Text = (L "$nn note$(if ($nn -gt 1) { 's' })") }
    else { $col = '#7BC67E'; $u.StatusHead.Text = (L 'No problems') }
    if ($updPend) { $col = '#E8A33D'; $u.StatusHead.Text = (L 'Restart pending') }
    $u.StatusDot.Fill = (Br $col); $u.SideDot.Fill = (Br $col); $u.SideState.Text = $u.StatusHead.Text
    $u.StatusText.Text = if ($updPend -eq 'repair') { L 'A repair is done - restart Windows to finish it.' } elseif ($updPend) { L 'An update is installed - the restart finishes it.' } else { L "checked $when" }
    $u.StatusText.Visibility = 'Visible'
  }
  Update-OverviewScanUI
  $lt = if ($script:LiveTime) { $script:LiveTime.ToString('HH:mm:ss') } else { '-' }
  $u.HealthSub.Text = (L "Last check: $(if ($script:LiveTime) { $script:LiveTime.ToString('dd.MM.yyyy HH:mm:ss') } else { $when })")   # only this line
  # v1.6.2: during "Check now" every dot of the full check turns grey and gets its colour back as soon as that
  # check is done (check-progress.txt); live checks keep theirs
  $dotState = { param($c) if ($pend -and $periodic.ContainsKey([string]$c.name)) { if ($script:ProgressDone.ContainsKey([string]$c.name)) { [int]$script:ProgressDone[[string]$c.name] } else { -1 } } else { [int]$c.state } }
  if ($pend) { $u.HealthSub.Text = (LF 'Checking ... {0} of {1} done' @($script:ProgressDone.Count, $(if (@($periodic.Keys).Count -gt 0) { @($periodic.Keys).Count } else { 29 }))) }
  $fx = @(Get-Troubleshootable $ch); $u.FixNow.IsEnabled = ($fx.Count -gt 0)
  $bad = @($list | Where-Object { $_.state -ge 1 } | Sort-Object { - $_.state }, { $script:HealthCats.IndexOf((Get-HealthView $_)[0]) }); 
  if ($pend) { $bad = @() }   # the attention list comes back with the new results
  if ($bad.Count) {
    $cap = T (L 'NEEDS ATTENTION') 11 '#8A8A85' 'Segoe UI Semibold'; $cap.Margin = '0,10,0,4'; [void]$u.HealthList.Children.Add($cap)
    foreach ($c in $bad) {
      $row = New-Object System.Windows.Controls.Border; $row.Padding = '0,8'; $row.BorderBrush = (Br '#2A2A2A'); $row.BorderThickness = '0,0,0,1'
      $g = New-Object System.Windows.Controls.Grid
      foreach ($wd in '26', '176', '*') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $wd; $g.ColumnDefinitions.Add($cd) }
      $ic = New-Object System.Windows.Shapes.Ellipse; $ic.Width = 10; $ic.Height = 10; $ic.Margin = '0,5,0,0'; $ic.VerticalAlignment = 'Top'; $ic.HorizontalAlignment = 'Left'
      $ic.Fill = (Br @('#7BC67E', '#E8A33D', '#E5534B')[[int]$c.state])
      $hv = Get-HealthView $c
      $nm = T $hv[1] 13 '#F2F2F0' 'Segoe UI Semibold'; [System.Windows.Controls.Grid]::SetColumn($nm, 1)
      $dt = T $hv[2] 13 '#DADAD5'; [System.Windows.Controls.Grid]::SetColumn($dt, 2)
      [void]$g.Children.Add($ic); [void]$g.Children.Add($nm); [void]$g.Children.Add($dt); $row.Child = $g; [void]$u.HealthList.Children.Add($row)
    }
  }
  # all checks as dots (green / orange / red) with their name; the detail is in the tooltip - only orange and red get a
  # line with the detail above
  # one card per category (title, "n/n OK", rows of dot + name) in a grid of three - no free-floating dots
  $cards = New-Object System.Windows.Controls.Primitives.UniformGrid; $cards.Columns = 3; $cards.Margin = $(if ($bad.Count) { '0,14,0,0' } else { '0,8,0,0' })
  foreach ($cat in $script:HealthCats) {
    $items = @($list | Where-Object { (Get-HealthView $_)[0] -eq $cat } | Sort-Object { Get-HealthOrder $_ })
    if (-not $items.Count) { continue }
    $st = @($items | ForEach-Object { & $dotState $_ }); $nOk = @($st | Where-Object { $_ -eq 0 }).Count; $worst = ($st | Measure-Object -Maximum).Maximum
    $card = New-Object System.Windows.Controls.Border; $card.Background = (Br '#232323'); $card.BorderBrush = (Br '#2E2E2E'); $card.BorderThickness = 1
    $card.CornerRadius = 6; $card.Padding = '14,10,14,10'; $card.Margin = '0,0,10,10'
    $sp3 = New-Object System.Windows.Controls.StackPanel
    $hd = New-Object System.Windows.Controls.DockPanel; $hd.Margin = '0,0,0,6'
    $waiting = @($st | Where-Object { $_ -lt 0 }).Count
    $cnt = T $(if ($waiting) { "$($items.Count - $waiting)/$($items.Count)" } else { "$nOk/$($items.Count) OK" }) 11 $(if ($waiting) { '#7A7A75' } else { @('#7BC67E', '#E8A33D', '#E5534B')[[int]$worst] }) 'Segoe UI Semibold'
    $cnt.VerticalAlignment = 'Center'; [System.Windows.Controls.DockPanel]::SetDock($cnt, 'Right'); [void]$hd.Children.Add($cnt)
    $ht = T $cat.ToUpper() 11 '#9A9A95' 'Segoe UI Semibold'; [void]$hd.Children.Add($ht)
    [void]$sp3.Children.Add($hd)
    foreach ($c in $items) {
      $hv = Get-HealthView $c
      $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'; $row.Margin = '0,3,0,3'; $row.Background = [System.Windows.Media.Brushes]::Transparent
      $row.ToolTip = "$(L $hv[1]): $(L $hv[2])"
      $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 8; $dot.Height = 8; $dot.Margin = '1,1,10,0'; $dot.VerticalAlignment = 'Center'
      $ds = & $dotState $c
      $dot.Fill = (Br $(if ($ds -lt 0) { '#4A4A47' } else { @('#7BC67E', '#E8A33D', '#E5534B')[$ds] }))
      $nm = T $hv[1] 12.5 $(if ($ds -lt 0) { '#7A7A75' } elseif ($ds) { '#F2F2F0' } else { '#C8C8C3' }); $nm.TextWrapping = 'NoWrap'; $nm.TextTrimming = 'CharacterEllipsis'; $nm.VerticalAlignment = 'Center'
      [void]$row.Children.Add($dot); [void]$row.Children.Add($nm); [void]$sp3.Children.Add($row)
    }
    $card.Child = $sp3; [void]$cards.Children.Add($card)
  }
  [void]$u.HealthList.Children.Add($cards)
  if (-not $pend -and -not $updPend) { Send-HealthNotes $list }   # v1.9: no notifications while an update waits for its restart
}

# v1.9.10: live temperature thresholds aligned with PS5 APU TjMax (105 C), Performance TargetC (91 C) and GuardC (95 C)
# so normal 80-92 C 3D gaming never triggers false overheat warnings
function Get-LiveTempCheck {
  $soc = if ($script:Hist -and $script:Hist.temp.V.Count) { [double]$script:Hist.temp.V[$script:Hist.temp.V.Count - 1] } else { 0 }
  if ($soc -le 0) { return $null }
  if ($soc -ge 97) { [pscustomobject]@{ state = 2; name = 'Temperature'; detail = (('SoC at {0:0} ' + [char]0xB0 + 'C - the console is close to its limit. Check that the vents are free.') -f $soc) } }
  elseif ($soc -ge 93) { [pscustomobject]@{ state = 1; name = 'Temperature'; detail = (('SoC at {0:0} ' + [char]0xB0 + 'C - running hot.') -f $soc) } }
  else { [pscustomobject]@{ state = 0; name = 'Temperature'; detail = (('SoC at {0:0} ' + [char]0xB0 + 'C.') -f $soc) } }
}

# v1.6: a Windows notification for every new problem or note - once per problem; it comes again when the
# problem went away and returns. Remembered per user so a standing note does not pop up at every sign-in.
function Send-HealthNotes($List) {
  if ($Preview -or $SelfTest -or -not $script:Tray) { return }
  $key = 'HKCU:\Software\PSWloader'
  $seen = @(); try { $seen = @(((Get-ItemProperty -Path $key -Name DashboardNotified -ErrorAction Stop).DashboardNotified -split "`n") | Where-Object { $_ }) } catch { }
  $now = @($List | Where-Object { $_.state -ge 1 } | ForEach-Object { "$($_.state)|$($_.name)" })
  $new = @($List | Where-Object { $_.state -ge 1 -and $seen -notcontains "$($_.state)|$($_.name)" } | Sort-Object { - $_.state })
  if ($new.Count) {
    $c = $new[0]; $more = if ($new.Count -gt 1) { " (+$($new.Count - 1) more)" } else { '' }
    $hv = Get-HealthView $c; $txt = "$($hv[1]): $($c.detail)"; if ($txt.Length -gt 220) { $txt = $txt.Substring(0, 217) + '...' }
    $script:Tray.ShowBalloonTip(10000, $(if ($c.state -ge 2) { "PSWloader: problem$more" } else { "PSWloader: note$more" }), $txt, $(if ($c.state -ge 2) { 'Error' } else { 'Warning' }))
  }
  if (($now -join "`n") -ne ($seen -join "`n")) { try { if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }; Set-ItemProperty -Path $key -Name DashboardNotified -Value ($now -join "`n") -Type String } catch { } }
}

# ---------------------------------------------------------------- tools (grouped rows)
function Ask([string]$Head, [string]$Text, [string]$Yes) { (Show-PswDialog -Bar 'PSWloader Dashboard' -Head $Head -Text $Text -One $Yes -Two 'Cancel') -eq 1 }
function Say([string]$Head, [string]$Text) { [void](Show-PswDialog -Bar 'PSWloader Dashboard' -Head $Head -Text $Text -One 'Close') }
function Start-UserTask([string]$Name) { try { Start-ScheduledTask -TaskName $Name -ErrorAction Stop; $true } catch { $false } }
function Row([string]$Title, [string]$Text, [string]$Button, [scriptblock]$Do, [bool]$Last = $false, [bool]$Primary = $false) {
  $b = New-Object System.Windows.Controls.Border; $b.Padding = '18,12'; if (-not $Last) { $b.BorderBrush = (Br '#2A2A2A'); $b.BorderThickness = '0,0,0,1' }
  $g = New-Object System.Windows.Controls.Grid
  foreach ($wd in '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $wd; $g.ColumnDefinitions.Add($cd) }
  $sp = New-Object System.Windows.Controls.StackPanel; $sp.VerticalAlignment = 'Center'
  [void]$sp.Children.Add((T $Title 14 '#F2F2F0' 'Segoe UI Semibold')); [void]$sp.Children.Add((T $Text 12.5 '#9A9A95'))
  $st = T '' 12 '#8FB8EC'; $st.Margin = '0,4,0,0'; $st.Visibility = 'Collapsed'; [void]$sp.Children.Add($st)
  $btn = New-Object System.Windows.Controls.Button; $btn.Content = (L $Button); $btn.Style = $root.Resources[$(if ($Primary) { 'Primary' } else { 'Btn' })]; $btn.MinWidth = 150
  $btn.VerticalAlignment = 'Center'; $btn.Margin = '16,0,0,0'; $btn.Add_Click($Do); [System.Windows.Controls.Grid]::SetColumn($btn, 1)
  [void]$g.Children.Add($sp); [void]$g.Children.Add($btn); $b.Child = $g
  $b.Tag = @{ Button = $btn; Status = $st }; $b
}
$script:zip = ''
function Fill-Tools {
  $u.ToolsHelp.Children.Clear()
  # #109: if Safe Display (display rescue: EnableHotplugModeSet=0 or HotplugMode=0) is active, offer a 1-click return to normal display mode
  $kmdHms = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -Name EnableHotplugModeSet -ErrorAction SilentlyContinue).EnableHotplugModeSet
  $pwrHm  = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name HotplugMode -ErrorAction SilentlyContinue).HotplugMode
  if ($kmdHms -eq 0 -or $pwrHm -eq 0) {
    [void]$u.ToolsHelp.Children.Add((Row 'Safe display mode active' 'Display rescue locked Windows to 1920x1080@60. Restore normal display mode to unlock all monitor resolutions.' 'Restore normal' {
      if (Ask 'Restore normal display mode' ((L 'PSWloader restores normal display mode (monitor resolutions enabled) and restarts Windows.') + "`n`n" + (L 'Open programs are closed - save your work first.')) 'Restore & restart') {
        try {
          $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"
          if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force $reqDir | Out-Null }
          ([ordered]@{ displayState = 'normal'; displayRestart = $true; displayOnly = $true } | ConvertTo-Json -Compress) | Set-Content -LiteralPath $reqFile -Encoding UTF8
          if (-not (Start-UserTask 'PSWloader Power')) { Say 'Task missing' 'The PSWloader Power task is missing - use Health > Troubleshoot or run the updater once.' }
        } catch { Say 'Could not restore display mode' $_.Exception.Message }
      }
    } $false $true))
  }
  [void]$u.ToolsHelp.Children.Add((Row 'UEFI Boot Manager' 'Restart straight into it: start another disk, boot order, PSWloader settings.' 'Restart' {
    if (Ask 'UEFI Boot Manager' ((L 'Windows restarts now and opens the PSWloader UEFI Boot Manager.') + "`n`n" + (L 'Open programs are closed - save your work first.')) 'Restart') {
      $t0 = Get-Date
      if (-not (Start-UserTask 'PSWloader Boot Manager')) { Say 'Restart not available' 'The restart task is missing - run the PSWloader updater once.'; return }
      # v1.3 (a click must never fail silently): the task's result decides - Windows restarts within
      # seconds after a good one; a failed one is reported with its code
      for ($i = 0; $i -lt 24; $i++) {
        Start-Sleep -Milliseconds 500
        $ti = Get-ScheduledTaskInfo -TaskName 'PSWloader Boot Manager' -ErrorAction SilentlyContinue
        if ($ti -and $ti.LastRunTime -ge $t0.AddSeconds(-2) -and (Get-ScheduledTask -TaskName 'PSWloader Boot Manager').State -ne 'Running') {
          if ([int64]$ti.LastTaskResult -ne 0) { Say 'Restart failed' ("Windows refused the restart into the UEFI Boot Manager (code 0x{0:X}). Restart Windows normally and press DEL on the PSWloader screen, or create a support zip." -f [int64]$ti.LastTaskResult) }
          break } } } }))
  $script:SupportRow = Row 'Support zip' 'Check PSWloader and collect the logs into one zip for a GitHub issue. Personal details are removed.' 'Create zip' {
    $t = $script:SupportRow.Tag
    $script:SupportStart = Get-Date
    if (-not (Start-UserTask 'PSWloader Support Zip')) { $t.Status.Text = (L 'The support task is missing - run the PSWloader updater once.'); $t.Status.Visibility = 'Visible'; return }
    $t.Button.IsEnabled = $false; $t.Status.Text = (L 'Starting ...'); $t.Status.Visibility = 'Visible'; $script:zip = ''; $script:SupportTimer.Start() } $false $true
  [void]$u.ToolsHelp.Children.Add($script:SupportRow)
  # v1.9.8: clickable crisp vector flag language picker (EN, DE, ES, FR, ZH-CN) -> persists across HKCU + ProgramData + HKLM & reloads on start screen
  $langRow = New-Object System.Windows.Controls.Border; $langRow.Padding = '18,12'; $langRow.BorderBrush = (Br '#2A2A2A'); $langRow.BorderThickness = '0,0,0,1'
  $lg = New-Object System.Windows.Controls.Grid
  foreach ($wd in '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $wd; $lg.ColumnDefinitions.Add($cd) }
  $lsp = New-Object System.Windows.Controls.StackPanel; $lsp.VerticalAlignment = 'Center'
  [void]$lsp.Children.Add((T 'Language' 14 '#F2F2F0' 'Segoe UI Semibold'))
  [void]$lsp.Children.Add((T 'Choose the Dashboard language. PSWloader reloads in the selected language.' 12.5 '#9A9A95'))
  $flags = New-Object System.Windows.Controls.StackPanel; $flags.Orientation = 'Horizontal'; $flags.VerticalAlignment = 'Center'; $flags.Margin = '16,0,0,0'
  [System.Windows.Controls.Grid]::SetColumn($flags, 1)
  $flagBtnTpl = [Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button"><Border x:Name="B" CornerRadius="7" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#2D3B4D"/><Setter TargetName="B" Property="BorderBrush" Value="#5A9EE8"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.82"/></Trigger></ControlTemplate.Triggers></ControlTemplate>')
  $lblEs = "Espa$([char]0x00F1)ol"
  $lblFr = "Fran$([char]0x00E7)ais"
  $lblZhShort = "$([char]0x4E2D)$([char]0x6587)"
  $lblZhTip = "$([char]0x7B80)$([char]0x4F53)$([char]0x4E2D)$([char]0x6587)"
  foreach ($item in @(@('en', 'EN', 'English'), @('de', 'DE', 'Deutsch'), @('es', 'ES', $lblEs), @('fr', 'FR', $lblFr), @('zh-CN', $lblZhShort, $lblZhTip))) {
    $code = $item[0]; $short = $item[1]; $tip = $item[2]; $active = ($script:LangId -eq $code)
    $fb = New-Object System.Windows.Controls.Button; $fb.ToolTip = $tip; $fb.Margin = '6,0,0,0'; $fb.Padding = '10,6'; $fb.Cursor = [System.Windows.Input.Cursors]::Hand
    $fb.Template = $flagBtnTpl
    $fb.Background = (Br $(if ($active) { '#243447' } else { '#222222' }))
    $fb.BorderBrush = (Br $(if ($active) { '#3A86E0' } else { '#383838' }))
    $fb.BorderThickness = $(if ($active) { '1.5' } else { '1' })
    $fsp = New-Object System.Windows.Controls.StackPanel; $fsp.Orientation = 'Horizontal'; $fsp.VerticalAlignment = 'Center'
    $flagEl = New-PswFlagElement $code 28 18
    $flagEl.Margin = '0,0,7,0'
    $lbl = New-Object System.Windows.Controls.TextBlock; $lbl.Text = $short; $lbl.FontSize = 12; $lbl.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'
    $lbl.Foreground = (Br $(if ($active) { '#FFFFFF' } else { '#D4D4D0' })); $lbl.VerticalAlignment = 'Center'
    [void]$fsp.Children.Add($flagEl); [void]$fsp.Children.Add($lbl)
    $fb.Content = $fsp; $fb.Tag = $code
    $fb.Add_Click({
      param($sender, $e)
      $chosen = [string]$sender.Tag
      if ($chosen -eq $script:LangId) { return }
      Set-PswLangCode $chosen
      try { if ($script:Tray) { $script:Tray.Visible = $false; $script:Tray.Dispose() } } catch { }
      try { if ($script:Mutex) { $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose(); $script:Mutex = $null } } catch { }
      Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$($script:SelfPath)`"", '-Page', 'Tools', '-Lang', $chosen) -WindowStyle Hidden
      $script:ReallyExit = $true
      try { if ($script:MainWin) { $script:MainWin.Close() } } catch { }
      [Environment]::Exit(0)
    })
    [void]$flags.Children.Add($fb)
  }
  [void]$lg.Children.Add($lsp); [void]$lg.Children.Add($flags); $langRow.Child = $lg
  [void]$u.ToolsHelp.Children.Add($langRow)

  # v1.4-PRE1.4: Experimental Native USB UASP opt-in toggle (Safe BOT is default for external USB SSD stability)
  $botRow = New-Object System.Windows.Controls.Border; $botRow.Padding = '18,12'; $botRow.BorderBrush = (Br '#2A2A2A'); $botRow.BorderThickness = '0,0,0,1'
  $botDp = New-Object System.Windows.Controls.DockPanel
  $botCb = New-Object System.Windows.Controls.CheckBox; $botCb.Style = $root.Resources['Switch']; $botCb.VerticalAlignment = 'Center'; $botCb.Margin = '16,0,0,0'
  [System.Windows.Controls.DockPanel]::SetDock($botCb, 'Right')
  $botSp = New-Object System.Windows.Controls.StackPanel; $botSp.VerticalAlignment = 'Center'
  [void]$botSp.Children.Add((T 'Native USB UASP mode (experimental)' 14 '#F2F2F0' 'Segoe UI Semibold'))
  [void]$botSp.Children.Add((T 'Default is safe Bulk-Only (BOT). Only enable this to test faster speeds; some USB bridges may crash or corrupt data under load (requires restart).' 12.5 '#9A9A95'))
  $botSt = T '' 12 '#8FB8EC'; $botSt.Margin = '0,4,0,0'; $botSt.Visibility = 'Collapsed'
  [void]$botSp.Children.Add($botSt)
  $nuVal = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name UsbNativeUasp -ErrorAction SilentlyContinue).UsbNativeUasp
  $fbVal = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name UsbForceBot -ErrorAction SilentlyContinue).UsbForceBot
  $ufVal = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name UsbUaspFallback -ErrorAction SilentlyContinue).UsbUaspFallback
  $botCb.IsChecked = [bool]($nuVal -eq 1 -and $fbVal -ne 1 -and $ufVal -ne 1)
  $botCb.Tag = $botSt
  $botCb.Add_Click({
    param($s, $e)
    $stTxt = $s.Tag
    $val = [bool]$s.IsChecked
    $s.IsEnabled = $false
    try {
      $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"
      if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force $reqDir | Out-Null }
      ([ordered]@{ usbNativeUasp = $val; usbBotOnly = $true } | ConvertTo-Json -Compress) | Set-Content -LiteralPath $reqFile -Encoding UTF8
      if (-not (Start-UserTask 'PSWloader Power')) {
        $s.IsChecked = -not $val
        $stTxt.Foreground = (Br '#E55353')
        $stTxt.Text = (L 'The PSWloader Power task is missing - use Health > Troubleshoot or run the updater once.')
        $stTxt.Visibility = 'Visible'
        return
      }
      $wantDw = if ($val) { 1 } else { 0 }
      $deadline = (Get-Date).AddSeconds(5)
      do {
        Start-Sleep -Milliseconds 150
        $curDw = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name UsbNativeUasp -ErrorAction SilentlyContinue).UsbNativeUasp
      } while ($curDw -ne $wantDw -and (Get-Date) -lt $deadline)
      $stTxt.Foreground = (Br '#8FB8EC')
      $stTxt.Text = (L 'Restart required to apply.')
      $stTxt.Visibility = 'Visible'
    } catch {
      $s.IsChecked = -not $val
      $stTxt.Foreground = (Br '#E55353')
      $stTxt.Text = $_.Exception.Message
      $stTxt.Visibility = 'Visible'
    } finally {
      $s.IsEnabled = $true
    }
  })
  [void]$botDp.Children.Add($botCb); [void]$botDp.Children.Add($botSp); $botRow.Child = $botDp
  [void]$u.ToolsHelp.Children.Add($botRow)
  $instDir = "$Data\install"; $instTelFile = "$instDir\winpe-telemetry.json"
  if (Test-Path -LiteralPath $instTelFile) {
    $itDesc = L 'Hardware, port speed, and live copy telemetry saved from Windows PE Setup.'
    try {
      $itObj = Get-Content -LiteralPath $instTelFile -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($itObj -and $itObj.targetPortLabel) {
        $itDesc = ("{0}  ·  {1} MB/s  ·  {2:0.0} GB @ {3:0} MB/s" -f [string]$itObj.targetPortLabel, [int]$itObj.targetReadMBs, ([double]$itObj.writtenMB / 1024.0), [double]$itObj.avgMBs)
      }
    } catch { }
    [void]$u.ToolsHelp.Children.Add((Row 'Installation telemetry' $itDesc 'Open log' { Start-Process explorer.exe "`"$instDir`"" }))
  }
  [void]$u.ToolsHelp.Children.Add((Row 'Report a problem' 'Open an issue on GitHub - attach the support zip.' 'Open GitHub' { Start-Process "https://github.com/$Repo/issues/new" }))
  [void]$u.ToolsHelp.Children.Add((Row 'Support the project' 'PSWloader is a personal project without commercial purpose. A coffee keeps it going.' 'Buy me a coffee' { Start-Process 'https://buymeacoffee.com/mrnative' } $true))
  Fill-WindowsTweaks
}

function Get-HkcuDw([string]$Path, [string]$Name, [int]$Default) {
  try { $v = (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name; if ($null -ne $v) { [int]$v } else { $Default } } catch { $Default }
}
function Get-HkcuStr([string]$Path, [string]$Name, [string]$Default) {
  try { $v = (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name; if ($null -ne $v) { [string]$v } else { $Default } } catch { $Default }
}
function Invoke-ShellRefresh([bool]$RestartExplorer = $false, [bool]$ThemeBroadcast = $false, [bool]$RefreshExplorerWindows = $false) {
  if ($Preview) { return }
  try {
    if (-not ('PswTweaksNative.Api' -as [type])) {
      Add-Type -Namespace PswTweaksNative -Name Api -MemberDefinition @'
[DllImport("shell32.dll")] public static extern void SHChangeNotify(int wEventId, uint uFlags, System.IntPtr dwItem1, System.IntPtr dwItem2);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr SendMessageTimeoutW(System.IntPtr hWnd, uint Msg, System.IntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out System.IntPtr lpdwResult);
[DllImport("user32.dll", SetLastError = true)] public static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, System.IntPtr pvParam, uint fWinIni);
'@ -ErrorAction Stop
    }
    [PswTweaksNative.Api]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
    $outR = [IntPtr]::Zero
    foreach ($msgStr in $(if ($ThemeBroadcast) { @('ImmersiveColorSet', 'WindowsThemeElement') } else { @('ShellState', 'Policy') })) {
      [void][PswTweaksNative.Api]::SendMessageTimeoutW([IntPtr](0xFFFF), 0x001A, [IntPtr]::Zero, $msgStr, 2, 400, [ref]$outR)
    }
  } catch { }
  if ($RefreshExplorerWindows) {
    try { (New-Object -ComObject Shell.Application).Windows() | ForEach-Object { try { $_.Refresh() } catch { } } } catch { }
  }
  if ($RestartExplorer) {
    try {
      Stop-Process -Name 'explorer' -Force -ErrorAction SilentlyContinue
      Start-Sleep -Milliseconds 350
      if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) { Start-Process 'explorer.exe' }
    } catch { }
  }
}

$script:TweaksLoading = $false
function Fill-WindowsTweaks {
  if (-not $u.ToolsTweaks) { return }
  $script:TweaksLoading = $true
  $u.ToolsTweaks.Children.Clear()
  if ($u.ToolsTweaksStatus) { $u.ToolsTweaksStatus.Visibility = 'Collapsed' }

  $specs = @(
    @{ Title = 'Show file extensions'; Desc = 'Always show file name extensions (.exe, .zip, .ini) in File Explorer.'
       Get = { (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'HideFileExt' 1) -eq 0 }
       Set = { param([bool]$on)
         $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
         if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
         Set-ItemProperty $k 'HideFileExt' $(if ($on) { 0 } else { 1 }) -Type DWord -Force
         Invoke-ShellRefresh -RefreshExplorerWindows:$true } },
    @{ Title = 'Show hidden files'; Desc = 'Display hidden files and folders in File Explorer.'
       Get = { (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Hidden' 2) -eq 1 }
       Set = { param([bool]$on)
         $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
         if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
         Set-ItemProperty $k 'Hidden' $(if ($on) { 1 } else { 2 }) -Type DWord -Force
         Invoke-ShellRefresh -RefreshExplorerWindows:$true } },
    @{ Title = 'Open Explorer to This PC'; Desc = 'Start File Explorer directly on This PC (drives) instead of Home.'
       Get = { (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'LaunchTo' 2) -eq 1 }
       Set = { param([bool]$on)
         $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
         if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
         Set-ItemProperty $k 'LaunchTo' $(if ($on) { 1 } else { 2 }) -Type DWord -Force
         Invoke-ShellRefresh } },
    @{ Title = 'Classic Windows 10 context menu'; Desc = 'Restore the full right-click menu immediately without "Show more options" (restarts Explorer).'
       Get = { Test-Path -LiteralPath 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' }
       Set = { param([bool]$on)
         $k = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
         if ($on) { [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32', '', '') }
         else { Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction SilentlyContinue }
         Invoke-ShellRefresh -RestartExplorer:$true } },
    @{ Title = 'Left-aligned taskbar'; Desc = 'Align the Start button and taskbar icons to the left instead of centered.'
       Get = { (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAl' 1) -eq 0 }
       Set = { param([bool]$on)
         $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
         if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
         Set-ItemProperty $k 'TaskbarAl' $(if ($on) { 0 } else { 1 }) -Type DWord -Force
         Invoke-ShellRefresh } },
    @{ Title = 'Dark mode'; Desc = 'Use dark theme for Windows apps and system menus.'
       Get = { (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' 1) -eq 0 -and (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'SystemUsesLightTheme' 1) -eq 0 }
       Set = { param([bool]$on)
         $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
         if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
         $v = $(if ($on) { 0 } else { 1 })
         Set-ItemProperty $k 'AppsUseLightTheme' $v -Type DWord -Force
         Set-ItemProperty $k 'SystemUsesLightTheme' $v -Type DWord -Force
         Invoke-ShellRefresh -ThemeBroadcast:$true } },
    @{ Title = 'Transparency & window animations'; Desc = 'Enable acrylic transparency, taskbar animations, and window minimize/maximize animations.'
       Get = { (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0) -eq 1 -or (Get-HkcuDw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 0) -eq 1 -or (Get-HkcuStr 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0') -eq '1' }
       Set = { param([bool]$on)
         $pk0 = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
         $ak0 = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
         $mk0 = 'HKCU:\Control Panel\Desktop\WindowMetrics'
         if (-not (Test-Path $pk0)) { New-Item $pk0 -Force | Out-Null }; Set-ItemProperty $pk0 'EnableTransparency' $(if ($on) { 1 } else { 0 }) -Type DWord -Force
         if (-not (Test-Path $ak0)) { New-Item $ak0 -Force | Out-Null }; Set-ItemProperty $ak0 'TaskbarAnimations' $(if ($on) { 1 } else { 0 }) -Type DWord -Force
         if (-not (Test-Path $mk0)) { New-Item $mk0 -Force | Out-Null }; Set-ItemProperty $mk0 'MinAnimate' $(if ($on) { '1' } else { '0' }) -Type String -Force
         $pk = 'HKCU:\Software\PSWloader'; if (-not (Test-Path $pk)) { New-Item $pk -Force | Out-Null }; Set-ItemProperty $pk 'TweaksCustomized' 1 -Type DWord -Force
         Invoke-ShellRefresh -ThemeBroadcast:$true
         if (-not $Preview) { try { [void][PswTweaksNative.Api]::SystemParametersInfoW(0x1043, 0, $(if ($on) { [IntPtr]1 } else { [IntPtr]0 }), 3) } catch { } } } }
  )

  for ($idx = 0; $idx -lt $specs.Count; $idx++) {
    $spItem = $specs[$idx]
    $last = ($idx -eq ($specs.Count - 1))
    $b = New-Object System.Windows.Controls.Border; $b.Padding = '18,12'; if (-not $last) { $b.BorderBrush = (Br '#2A2A2A'); $b.BorderThickness = '0,0,0,1' }
    $dp = New-Object System.Windows.Controls.DockPanel
    $cb = New-Object System.Windows.Controls.CheckBox; $cb.Style = $root.Resources['Switch']; $cb.VerticalAlignment = 'Center'; $cb.Margin = '16,0,0,0'
    [System.Windows.Controls.DockPanel]::SetDock($cb, 'Right')
    $cb.IsChecked = [bool](& $spItem.Get)
    $cb.Tag = $spItem
    $cb.Add_Click({ param($s, $e)
      if ($script:TweaksLoading) { return }
      $item = $s.Tag; $val = [bool]$s.IsChecked
      try {
        & $item.Set $val
        if ($u.ToolsTweaksStatus) { $u.ToolsTweaksStatus.Foreground = (Br '#8FB8EC'); $u.ToolsTweaksStatus.Text = (L 'Saved'); $u.ToolsTweaksStatus.Visibility = 'Visible' }
      } catch {
        if ($u.ToolsTweaksStatus) { $u.ToolsTweaksStatus.Foreground = (Br '#E55353'); $u.ToolsTweaksStatus.Text = $_.Exception.Message; $u.ToolsTweaksStatus.Visibility = 'Visible' }
      }
    })
    $txtPanel = New-Object System.Windows.Controls.StackPanel; $txtPanel.VerticalAlignment = 'Center'
    [void]$txtPanel.Children.Add((T $spItem.Title 14 '#F2F2F0' 'Segoe UI Semibold'))
    [void]$txtPanel.Children.Add((T $spItem.Desc 12.5 '#9A9A95'))
    [void]$dp.Children.Add($cb); [void]$dp.Children.Add($txtPanel); $b.Child = $dp
    [void]$u.ToolsTweaks.Children.Add($b)
  }
  $script:TweaksLoading = $false
}
if ($u.ToolsTweaksToggle) {
  $u.ToolsTweaksToggle.Add_Click({
    if ($u.ToolsTweaksBody.Visibility -eq 'Visible') {
      $u.ToolsTweaksBody.Visibility = 'Collapsed'; $u.ToolsTweaksArrow.Text = [string][char]0x25B8
    } else {
      $u.ToolsTweaksBody.Visibility = 'Visible'; $u.ToolsTweaksArrow.Text = [string][char]0x25BE
    }
  })
}

# progress files are written by the SYSTEM tasks (users only read them): lines of an older run do not count
function Read-Progress([string]$File, [datetime]$Since) {
  try { if ((Get-Item -LiteralPath $File -ErrorAction Stop).LastWriteTime -lt $Since.AddSeconds(-2)) { return @() }
        $fs = [IO.File]::Open($File, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $l = @(($sr.ReadToEnd() -split "`r?`n") | Where-Object { $_ }); $sr.Close(); return $l } catch { return @() }
}
# support zip progress (written by the SYSTEM task): "<pct>`t<text>", "ZIP`t<path>" at the end
$script:SupportTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:SupportTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:SupportTimer.Add_Tick({
  $t = $script:SupportRow.Tag
  $lines = Read-Progress $SupportProgress $script:SupportStart
  $last = @($lines | Where-Object { $_ -match '^\d+\t' } | Select-Object -Last 1); $z = @($lines | Where-Object { $_ -match '^ZIP\t' } | Select-Object -Last 1)
  if ($last.Count) { $p = $last[0] -split "`t", 2; $t.Status.Text = "$($p[0]) %  $($p[1])" }
  if ($z.Count) {
    $script:SupportTimer.Stop(); $script:zip = ($z[0] -split "`t", 2)[1]
    $t.Status.Text = LF 'Done: {0}' @($script:zip); $t.Button.IsEnabled = $true
    # "Open folder" and "Open an issue" only open something - the window stays until Close
    [void](Show-PswDialog -Bar 'PSWloader Dashboard' -Head 'Support zip ready' -One 'Open folder' -Two 'Open an issue on GitHub' -Three 'Close' `
           -Text ((L 'Attach this file to an issue on GitHub:') + "`n$($script:zip)`n`n" + (L 'Personal details (user and computer names, Wi-Fi names, MAC addresses, serial numbers) were removed from the files.')) `
           -Stay @{ 1 = { Start-Process explorer.exe "/select,`"$($script:zip)`"" }; 2 = { Start-Process "https://github.com/$Repo/issues/new" } })
    $script:Info = Get-Info; $script:Info.Cores = $script:Cores; Fill-Health $script:Info
  }
})

# check: starts the SYSTEM task "PSWloader Check" and waits for a newer checks.json; $script:AfterCheck runs once it is there
$script:AfterCheck = $null
$script:HealthPending = $false; $script:ProgressDone = @{}; $script:ProgressOrder = New-Object 'System.Collections.Generic.List[int]'
$script:AutoCheckStarted = $false; $script:CheckHadFile = $false
function Update-OverviewScanUI {
  if (-not $u.OverviewScanBtn -or -not $u.OverviewScanProg) { return }
  if (-not $script:HealthPending) {
    $u.OverviewScanProg.Visibility = 'Collapsed'
    $u.OverviewScanBtn.Visibility = 'Visible'
    return
  }
  $u.OverviewScanBtn.Visibility = 'Collapsed'
  $u.OverviewScanProg.Visibility = 'Visible'
  $u.OverviewScanDots.Children.Clear()
  $tot = if ($script:Info -and $script:Info.Checks -and @($script:Info.Checks.checks).Count -gt 0) { @($script:Info.Checks.checks).Count } else { 29 }
  $done = $script:ProgressDone.Count
  if ($done -gt $tot) { $tot = $done }
  $maxDots = 29
  $skip = [Math]::Max(0, $script:ProgressOrder.Count - $maxDots)
  for ($idx = $skip; $idx -lt $script:ProgressOrder.Count; $idx++) {
    $stVal = $script:ProgressOrder[$idx]
    $d = New-Object System.Windows.Shapes.Ellipse; $d.Width = 5; $d.Height = 5; $d.Margin = '0,0,2,0'; $d.VerticalAlignment = 'Center'
    $d.Fill = (Br @('#7BC67E', '#E8A33D', '#E5534B')[[Math]::Max(0, [Math]::Min(2, $stVal))])
    [void]$u.OverviewScanDots.Children.Add($d)
  }
  if ($done -lt $tot) {
    $cur = New-Object System.Windows.Shapes.Ellipse; $cur.Width = 5; $cur.Height = 5; $cur.Margin = '1,0,0,0'; $cur.VerticalAlignment = 'Center'
    $cur.Fill = (Br '#3A86E0')
    [void]$u.OverviewScanDots.Children.Add($cur)
  }
  $u.OverviewScanCount.Text = "$done/$tot"
}
$script:CheckTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:CheckTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$script:CheckTimer.Add_Tick({
  $f = Get-Item -LiteralPath $ChecksFile -ErrorAction SilentlyContinue
  $fresh = [bool]($f -and ((-not $script:CheckHadFile) -or ($f.LastWriteTime -gt $script:CheckStart)))
  $secs = [int]((Get-Date) - $script:CheckStart).TotalSeconds
  $n0 = $script:ProgressDone.Count
  foreach ($l in @(Read-Progress $CheckProgress $script:CheckStart)) {
    if ($l -like "CHECK`t*") {
      $p = $l -split "`t", 4
      if ($p.Count -ge 3) {
        if (-not $script:ProgressDone.ContainsKey($p[2])) { [void]$script:ProgressOrder.Add([int]$p[1]) }
        $script:ProgressDone[$p[2]] = [int]$p[1]
      }
    }
  }
  if ($script:ProgressDone.Count -ne $n0 -and -not $fresh -and $script:Info) {
    Update-OverviewScanUI
    if ($u.PageHealth.Visibility -eq 'Visible') { Fill-Health $script:Info }
  }
  if ($fresh -or $secs -gt 90) {
    $script:HealthPending = $false
    $script:CheckTimer.Stop(); $u.CheckNow.IsEnabled = $true; $u.CheckNow.Content = (L 'Check now')
    $script:Info = Get-Info; $script:Info.Cores = $script:Cores; Fill-Health $script:Info; Fill-Overview $script:Info; Update-OverviewScanUI
    if (-not $fresh) { $u.HealthSub.Text = (L 'The check did not finish within 90 seconds - the results shown are from the last finished check. Create a support zip if this repeats.') }
    if ($script:AfterCheck) { $a = $script:AfterCheck; $script:AfterCheck = $null; & $a } }
  else { $u.CheckNow.Content = (LF 'Checking ... {0} s' @($secs)) }
})
# v1.3 (after "Check now" the old results must not look current): while a check runs, every result of the last check is
# marked pending and greyed out, and the status says the check is running; the new results replace them when it is done
function Set-HealthPending {
  $u.StatusDot.Fill = (Br '#7A7A75'); $u.StatusHead.Text = (L 'Checking ...'); $u.StatusText.Text = ''; $u.StatusText.Visibility = 'Collapsed'
  $u.SideDot.Fill = (Br '#7A7A75'); $u.SideState.Text = (L 'Checking ...')
  $script:HealthPending = $true; $script:ProgressDone = @{}; $script:ProgressOrder.Clear()
  Update-OverviewScanUI
  if ($script:Info) { Fill-Health $script:Info }
}
function Start-Check {
  if ($script:HealthPending) { return }
  $script:CheckHadFile = (Test-Path -LiteralPath $ChecksFile)
  $script:CheckStart = (Get-Date).AddSeconds(-2)
  if (-not (Start-UserTask 'PSWloader Check')) { $u.HealthSub.Text = (L 'The check task is missing - run the PSWloader updater once.'); $script:AfterCheck = $null; return }
  $u.CheckNow.IsEnabled = $false; $u.FixNow.IsEnabled = $false; $u.CheckNow.Content = (L 'Checking ...'); Set-HealthPending; $script:CheckTimer.Start()
}
$u.CheckNow.Add_Click({ Start-Check })

# troubleshooting: fresh check -> the findings it can work on -> confirm -> SYSTEM task "PSWloader Fix" (PSWFix.ps1: cause, repair,
# verify) -> report window. v1.6.3: real repairs and a report; no longer experimental
$FixReport = Join-Path $Data 'logs\fix-report.txt'
$u.FixRepRestart.Add_Click({ & shutdown.exe /r /t 5 /c 'PSWloader troubleshooting' })
$u.FixRepOpen.Add_Click({ if (Test-Path -LiteralPath $FixReport) { Start-Process notepad.exe -ArgumentList "`"$FixReport`"" } })
$u.FixRepClose.Add_Click({ Show-Page 'Health' })
function Format-FixSentence([string]$s) {
  if (-not $s) { return '' }
  $t = L $s
  if ($t.Length -gt 0) { $t = $t.Substring(0, 1).ToUpper() + $t.Substring(1) }
  $t
}
function Show-FixReport($res) {
  $items = @(); if ($res) { if ($res.items) { $items = @($res.items) } else { $items = @(@($res.actions) | ForEach-Object { [pscustomobject]@{ check = $_.name; result = $(if ($_.ok) { 'fixed' } else { 'failed' }); cause = ''; action = $_.detail; next = '' } }) } }
  $look = @{ fixed = @('#7BC67E', (L 'Repaired')); restart = @('#3A86E0', (L 'Restart needed')); failed = @('#E5534B', (L 'Not repaired')); manual = @('#E8A33D', (L 'Needs you')) }
  $u.FixRepCards.Children.Clear()
  foreach ($it in $items) {
    $lk = $look[[string]$it.result]; if (-not $lk) { $lk = @('#7A7A75', (L ([string]$it.result))) }
    $title = L ((Get-HealthView ([pscustomobject]@{ name = $it.check; state = 1; detail = '' }))[1])
    $card = New-Object System.Windows.Controls.Border
    $card.Background = (Br '#242424'); $card.BorderBrush = (Br '#333333'); $card.BorderThickness = '1'
    $card.CornerRadius = '8'; $card.Padding = '16,12,16,13'; $card.Margin = '0,0,0,10'
    $sp = New-Object System.Windows.Controls.StackPanel
    $hdr = New-Object System.Windows.Controls.Grid
    foreach ($wd in 'Auto', '*', 'Auto') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $wd; $hdr.ColumnDefinitions.Add($cd) }
    $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 9; $dot.Height = 9; $dot.Fill = (Br $lk[0]); $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,0,10,0'
    $tbTitle = New-Object System.Windows.Controls.TextBlock; $tbTitle.Text = $title; $tbTitle.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $tbTitle.FontSize = 14; $tbTitle.Foreground = (Br '#F2F2F0'); $tbTitle.VerticalAlignment = 'Center'; $tbTitle.TextWrapping = 'Wrap'; [System.Windows.Controls.Grid]::SetColumn($tbTitle, 1)
    $badge = New-Object System.Windows.Controls.Border; $badge.Background = (Br '#1B1B1B'); $badge.CornerRadius = '4'; $badge.Padding = '8,3'; $badge.Margin = '12,0,0,0'; $badge.VerticalAlignment = 'Center'; [System.Windows.Controls.Grid]::SetColumn($badge, 2)
    $tbBadge = New-Object System.Windows.Controls.TextBlock; $tbBadge.Text = $lk[1]; $tbBadge.FontSize = 12; $tbBadge.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $tbBadge.Foreground = (Br $lk[0])
    $badge.Child = $tbBadge
    [void]$hdr.Children.Add($dot); [void]$hdr.Children.Add($tbTitle); [void]$hdr.Children.Add($badge)
    [void]$sp.Children.Add($hdr)
    $det = New-Object System.Windows.Controls.Grid; $det.Margin = '19,6,0,0'
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = 'Auto'; $c0.MinWidth = 96
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = '*'
    $det.ColumnDefinitions.Add($c0); $det.ColumnDefinitions.Add($c1)
    $r = 0
    foreach ($f in @(@((L 'Cause'), $it.cause), @((L 'Done'), $it.action), @((L 'Next'), $it.next))) {
      if (-not $f[1]) { continue }
      $rd = New-Object System.Windows.Controls.RowDefinition; $rd.Height = 'Auto'; $det.RowDefinitions.Add($rd)
      $lb = New-Object System.Windows.Controls.TextBlock; $lb.Text = $f[0]; $lb.FontSize = 12.5; $lb.Foreground = (Br '#8A8A85'); $lb.Margin = '0,4,14,0'; $lb.VerticalAlignment = 'Top'
      [System.Windows.Controls.Grid]::SetRow($lb, $r); [System.Windows.Controls.Grid]::SetColumn($lb, 0)
      $vl = New-Object System.Windows.Controls.TextBlock; $vl.Text = (Format-FixSentence ([string]$f[1])); $vl.FontSize = 12.5; $vl.Foreground = (Br '#DADAD5'); $vl.TextWrapping = 'Wrap'; $vl.Margin = '0,4,0,0'
      [System.Windows.Controls.Grid]::SetRow($vl, $r); [System.Windows.Controls.Grid]::SetColumn($vl, 1)
      [void]$det.Children.Add($lb); [void]$det.Children.Add($vl); $r++
    }
    if ($r -gt 0) { [void]$sp.Children.Add($det) }
    $card.Child = $sp
    [void]$u.FixRepCards.Children.Add($card)
  }
  $cnt = @{}; foreach ($it in $items) { $cnt[[string]$it.result] = 1 + [int]$cnt[[string]$it.result] }
  $sumTpl = @{ fixed = '{0} repaired'; restart = '{0} need a restart'; manual = '{0} need you'; failed = '{0} not repaired' }
  $sum = @(foreach ($k in 'fixed', 'restart', 'manual', 'failed') { if ($cnt[$k]) { LF $sumTpl[$k] @($cnt[$k]) } }) -join "  $([char]0xB7)  "
  $head = if (-not $items.Count) { L 'No problem found' } elseif ($cnt['failed'] -or $cnt['manual']) { L 'Troubleshooting finished - some findings need you' } elseif ($res.restart) { L 'Troubleshooting finished - restart to complete' } else { L 'Troubleshooting finished - all repaired' }
  $text = if (-not $res) { L 'No result - see C:\ProgramData\PSWloader\logs\fix.log.' } elseif (-not $items.Count) { L 'The check found nothing that troubleshooting has to work on.' } else { LF '{0}.  The report is also in the support zip.' @($sum) }
  $u.FixRepHead.Text = $head
  $u.FixRepSub.Text = $text
  $u.FixRepOpen.Content = (L 'Open report')
  $u.FixRepOpen.Visibility = if (Test-Path -LiteralPath $FixReport) { 'Visible' } else { 'Collapsed' }
  if ($res -and $res.restart) {
    $u.FixRepRestart.Content = (L 'Restart now'); $u.FixRepRestart.Visibility = 'Visible'
    $u.FixRepClose.Content = (L 'Later'); $u.FixRepClose.Background = (Br '#262626'); $u.FixRepClose.BorderBrush = (Br '#454545'); $u.FixRepClose.Foreground = (Br '#F2F2F0')
  } else {
    $u.FixRepRestart.Visibility = 'Collapsed'
    $u.FixRepClose.Content = (L 'Close'); $u.FixRepClose.Background = (Br $Blue); $u.FixRepClose.BorderBrush = (Br $Blue); $u.FixRepClose.Foreground = (Br '#FFFFFF')
  }
  Show-Page 'FixReport'
  if ($script:FixPreview) {
    $root.Measure([System.Windows.Size]::new(980, 680)); $root.Arrange([System.Windows.Rect]::new(0, 0, 980, 680)); $root.UpdateLayout()
    $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new(1960, 1360, 192, 192, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($root); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($script:FixPreview); $enc.Save($fs); $fs.Close()
  }
}
function Get-Troubleshootable($ch) { @(@($ch.checks) | Where-Object { [int]$_.state -ge 2 -or ($_.fix -and $_.fix -ne 'restart' -and [int]$_.state -ge 1) -or ([string]$_.name -eq 'Crashes' -and [int]$_.state -ge 1) }) }
$script:FixTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:FixTimer.Interval = [TimeSpan]::FromMilliseconds(600)
$script:FixTimer.Add_Tick({
  $lines = Read-Progress $FixProgress $script:FixStart
  $last = @($lines | Where-Object { $_ -match '^\d+\t' } | Select-Object -Last 1)
  if ($last.Count) { $p = $last[0] -split "`t", 2; $u.HealthSub.Text = (LF 'Troubleshooting: {0} %  {1}' @($p[0], (L $p[1]))) }
  if ($lines -contains 'DONE' -or ((Get-Date) - $script:FixStart).TotalMinutes -gt 12) {
    $script:FixTimer.Stop(); $u.CheckNow.IsEnabled = $true
    $res = $null; try { $f = Get-Item -LiteralPath $FixResult -ErrorAction Stop; if ($f.LastWriteTime -ge $script:FixStart.AddSeconds(-2)) { $res = Get-Content $FixResult -Raw | ConvertFrom-Json } } catch { }
    $script:Info = Get-Info; $script:Info.Cores = $script:Cores; Fill-Health $script:Info; Fill-Overview $script:Info
    Show-FixReport $res
  }
})
# v1.7: "Support project" opens the Support page (thank you, Buy Me a Coffee button, QR code)
$SupportUrl = 'https://buymeacoffee.com/mrnative'
# QR code of $SupportUrl (qrencode -s 10 -m 0 -l M, 29 modules, 290 x 290 px) - the same as in the welcome window
$qrPng = 'iVBORw0KGgoAAAANSUhEUgAAASIAAAEiAQMAAABncE31AAAABlBMVEUAAAD///+l2Z/dAAAAAnRSTlP//8i138cAAAAJcEhZcwAACxIAAAsSAdLdfvwAAAGVSURBVGiB7ZnLDYQwDEQtbQEpidYpiQKQvGT8C3uO9zQ+RAE/TiN/EXH7qJ7jFjmueXteqF7hO4RUC3XoNPiGmgE13h5JNVFTCNPlUQi6xO1Bp3Sk/kAhFAYUElJ/pVSnLtPOmahI9VORmZzX+/2lkmqj3D5LLYgjfKR6KP0xtETmq5ekWiiEA1IRXBUnXpZJdVKovrgOHLeLc4p3p1E7SG2nALzMxMk4MR1JNVBWh6cQ0KU60ajNpJooe4AhRynqMOKkthGkWqgApuUYhnZUYhGR0UNqL2W7HqsAdViIeJWeOpJqoNysDschi0y3VNUgtZWqGKmk5MXYOlFSfdQp1YlCHJ9+zeGdKKkOKtY8tWnOPVstgUi1ULHWV13FyTFMSfVRPgBAlxGjQGYr+0hJtVCatvBemzVChFQLFeZNqPlkrHz1TKT2UgfkedWCRTB8TqqLqj9ZGRi+eZAIEVLNlN18CshKIetejlQTZX2RqoYvouNXR1LbqMhM3n9e4pZTwCt/kdpIuXlV8H+MORS8d0OkdlJfix6mko20RWEAAAAASUVORK5CYII='
$qr = New-Object System.Windows.Media.Imaging.BitmapImage
$qr.BeginInit(); $qr.StreamSource = New-Object IO.MemoryStream (, [Convert]::FromBase64String($qrPng)); $qr.CacheOption = 'OnLoad'; $qr.EndInit(); $qr.Freeze()
$u.SupportQr.Source = $qr
$u.SupportOpen.Add_Click({ Start-Process $SupportUrl })
$u.SideSupport.Add_Click({ Show-Page 'Support' })
$DiscordUrl = 'https://discord.gg/ZjMVUx9AzB'
$discordQrPng = 'iVBORw0KGgoAAAANSUhEUgAAASIAAAEiAQMAAABncE31AAAABlBMVEUAAAD///+l2Z/dAAAAAnRSTlP//8i138cAAAAJcEhZcwAACxIAAAsSAdLdfvwAAAGYSURBVGiB7ZjLjcMwDEQJuACXpNZdkgsIwJX4lRc5epDL8GAk1pMvA3JIikQcKnKq2m+9zo+o3nk2hBSEGrriPjTOdD6udWmsdytIwaglxHozFfqIyTQpEbvp0pFCU62QvSP1G0q8MpFCU1mZwhC6KH2tX6RepCLi7PHIM1IYSvdIV1CrTB2kIFRmgnjraeXJMmY+sjwNUhDKvcDPzB80RoGwZTNoUhjKYnmB9gDgVB6QAlFRikyXNf2GTMFP6fyIFIDSavvdh0WqEUprcB1JvU5JLXy8PBlVKRLfIIWhIhPMjE2Q+iuPWYEUgKoeqLXSmoiDIwWhasuQNhCjQFPuyKRepx6d6Op8tAeAmAxIgSjfL/cYthnCfWSHRApC6XO9mUVJJLWy/CCFoFwNH7Sq9/ebFnadFITSivDm6kSHS7PNyKTepTJ631B7tjYJUhhqmDx3zrw1CuzeTApEbR1/9kVydmWyxCEFpi7PjtAlK5MIKTj1vyh5E5pbH1IIaqtMsjehvnvL7CAFoCJCl5zAUqGa00i9Tv0BJSl5kcUpUU4AAAAASUVORK5CYII='
$discordQr = New-Object System.Windows.Media.Imaging.BitmapImage
$discordQr.BeginInit(); $discordQr.StreamSource = New-Object IO.MemoryStream (, [Convert]::FromBase64String($discordQrPng)); $discordQr.CacheOption = 'OnLoad'; $discordQr.EndInit(); $discordQr.Freeze()
function Show-DiscordDialog {
  $e = { param($t) [Security.SecurityElement]::Escape($t) }
  $discRoot = [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" MaxWidth="560" Background="#1B1B1B" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="DBtn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Height" Value="36"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="18,0"/>
      <Setter Property="Foreground" Value="#F2F2F0"/><Setter Property="Background" Value="#262626"/><Setter Property="BorderBrush" Value="#454545"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" CornerRadius="6" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.75"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <ScrollViewer Grid.Row="0" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
  <Grid Margin="30,24,30,22">
    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <StackPanel Margin="0,0,24,0" VerticalAlignment="Center">
      <Border Background="#5865F2" CornerRadius="5" Padding="10,4" HorizontalAlignment="Left" Margin="0,0,0,14">
        <StackPanel Orientation="Horizontal">
          <Viewbox Width="16" Height="13" Margin="0,0,7,0" VerticalAlignment="Center"><Canvas Width="24" Height="24"><Path Fill="#FFFFFF" Data="M20.317 4.3698a19.7913 19.7913 0 00-4.8851-1.5152.0741.0741 0 00-.0785.0371c-.211.3753-.4447.8648-.6083 1.2495-1.8447-.2762-3.68-.2762-5.4868 0-.1636-.3933-.4058-.8742-.6177-1.2495a.077.077 0 00-.0785-.037 19.7363 19.7363 0 00-4.8852 1.515.0699.0699 0 00-.0321.0277C.5334 9.0458-.319 13.5799.0992 18.0578a.0824.0824 0 00.0312.0561c2.0528 1.5076 4.0413 2.4228 5.9929 3.0294a.0777.0777 0 00.0842-.0276c.4616-.6304.8731-1.2952 1.226-1.9942a.076.076 0 00-.0416-.1057c-.6528-.2476-1.2743-.5495-1.8722-.8923a.077.077 0 01-.0076-.1277c.1258-.0943.2517-.1923.3718-.2914a.0743.0743 0 01.0776-.0105c3.9278 1.7933 8.18 1.7933 12.0614 0a.0739.0739 0 01.0785.0095c.1202.099.246.1981.3728.2924a.077.077 0 01-.0066.1276 12.2986 12.2986 0 01-1.873.8914.0766.0766 0 00-.0407.1067c.3604.698.7719 1.3628 1.225 1.9932a.076.076 0 00.0842.0286c1.961-.6067 3.9495-1.5219 6.0023-3.0294a.077.077 0 00.0313-.0552c.5004-5.177-.8382-9.6739-3.5485-13.6604a.061.061 0 00-.0312-.0286zM8.02 15.3312c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9555-2.4189 2.157-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.9555 2.4189-2.1569 2.4189zm7.9748 0c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9554-2.4189 2.1569-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.946 2.4189-2.1568 2.4189Z"/></Canvas></Viewbox>
          <TextBlock Text="Discord" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#FFFFFF" VerticalAlignment="Center"/>
        </StackPanel>
      </Border>
      <TextBlock Text="$(& $e (L 'PSWloader Community'))" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="20" Foreground="#F2F2F0" TextWrapping="Wrap"/>
      <TextBlock Text="$(& $e (L 'Open the invite link in your browser, or scan the QR code with your phone.'))" FontSize="13.5" LineHeight="20" Foreground="#B4B4AE" TextWrapping="Wrap" Margin="0,8,0,16"/>
      <Border Background="#151515" BorderBrush="#303030" BorderThickness="1" CornerRadius="5" Padding="10,7" Margin="0,0,0,14">
        <TextBlock Text="$DiscordUrl" FontFamily="Consolas, Segoe UI" FontSize="12.5" Foreground="#DADAD5"/>
      </Border>
      <StackPanel Orientation="Horizontal">
        <Button x:Name="DiscOpen" Style="{StaticResource DBtn}" Background="#5865F2" BorderBrush="#5865F2" Foreground="#FFFFFF" Content="$(& $e (L 'Open Discord'))"/>
        <Button x:Name="DiscCopy" Style="{StaticResource DBtn}" Margin="10,0,0,0" Content="$(& $e (L 'Copy link'))"/>
      </StackPanel>
    </StackPanel>
    <Border Grid.Column="1" VerticalAlignment="Center" Background="#242424" BorderBrush="#333333" BorderThickness="1" CornerRadius="10" Padding="12,12,12,8">
      <StackPanel>
        <Border Background="White" CornerRadius="6" Padding="10"><Image x:Name="DiscQr" Width="136" Height="136" RenderOptions.BitmapScalingMode="NearestNeighbor"/></Border>
        <TextBlock Text="$(& $e (L 'Scan with Phone'))" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="12.5" Foreground="#B4B4AE" HorizontalAlignment="Center" Margin="0,7,0,0"/>
      </StackPanel>
    </Border>
  </Grid>
  </ScrollViewer>
  <Border Grid.Row="1" Background="#151515" BorderBrush="#2C2C2C" BorderThickness="0,1,0,0" Padding="30,14,30,16">
    <Button x:Name="DiscClose" Style="{StaticResource DBtn}" MinWidth="100" HorizontalAlignment="Left" IsCancel="True" Content="$(& $e (L 'Close'))"/>
  </Border>
</Grid>
"@)
  $discRoot.FindName('DiscQr').Source = $discordQr
  $discRoot.FindName('DiscOpen').Add_Click({ Start-Process $DiscordUrl })
  $discRoot.FindName('DiscCopy').Add_Click({ try { [Windows.Clipboard]::SetText($DiscordUrl); $this.Content = (L 'Copied') } catch { } })
  $frame = New-Object System.Windows.Threading.DispatcherFrame
  $prevFrame = $script:ModalFrame
  $prevChild = $u.ModalHost.Child
  $script:ModalFrame = $frame
  $discRoot.FindName('DiscClose').Add_Click({ if ($script:ModalFrame) { $script:ModalFrame.Continue = $false } })
  $u.ModalHost.Child = $discRoot
  $u.ModalOverlay.Visibility = 'Visible'
  try { [System.Windows.Threading.Dispatcher]::PushFrame($frame) } finally {
    $script:ModalFrame = $prevFrame
    if ($prevChild) { $u.ModalHost.Child = $prevChild } else { $u.ModalHost.Child = $null; $u.ModalOverlay.Visibility = 'Collapsed' }
  }
}
$u.SideDiscord.Add_Click({ Show-DiscordDialog })
$u.SupportDiscord.Add_Click({ Show-DiscordDialog })
$u.FixNow.Add_Click({
  $script:AfterCheck = {
    $fx = @(Get-Troubleshootable $script:Info.Checks)
    if (-not $fx.Count) { Say 'Nothing to troubleshoot' 'The fresh check found no problem.'; return }
    $plan = ($fx | Select-Object -First 6 | ForEach-Object { $hv = Get-HealthView $_; "-  $(L $hv[1]): $(L $hv[2])" }) -join "`n"
    if ($fx.Count -gt 6) { $plan += "`n" + (LF '-  and {0} more' @($fx.Count - 6)) }
    if (-not (Ask 'Troubleshoot' ((L 'PSWloader looks for the cause of each finding, repairs what it can, checks again and shows a report:') + "`n`n$plan`n`n" + (L 'Drivers may be installed again, and some repairs need a restart.')) 'Start')) { return }
    $script:FixStart = Get-Date
    if (-not (Start-UserTask 'PSWloader Fix')) { Say 'Troubleshooting not available' 'The task is missing - run the PSWloader updater once.'; return }
    $u.CheckNow.IsEnabled = $false; $u.FixNow.IsEnabled = $false; $u.HealthSub.Text = (L 'Troubleshooting: starting ...'); $script:FixTimer.Start()
  }
  Start-Check
})

# updates: newest GitHub release vs version.json; with the beta switch on, pre-releases count too. The switch is kept per user
# (HKCU\Software\PSWloader BetaUpdates) and PSWUpdateCheck.ps1 - the sign-in check and "Download and install" - reads the same value.
function Compare-PswVersion([string]$A, [string]$B) {   # -1 / 0 / 1, $null when one of them is not a version; a release ranks above its own betas (as in PSWUpdate.ps1)
    $re = '^\s*[vV]?(\d+(?:\.\d+)*)(?:-(\S+))?\s*$'
    if ($A -notmatch $re -or $B -notmatch $re) { return $null }
    $p = foreach ($v in $A, $B) {
        [void]($v -match $re)
        $n = @($Matches[1].Split('.') | ForEach-Object { [int]$_ }); while ($n.Count -lt 3) { $n += 0 }
        if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 3 -and $n[2] -eq 31) { $n = @(1, 3, 3, 1) }   # historical hotfix 1.3.3.1
        , @($n, $Matches[2]) }
    for ($i = 0; $i -lt [Math]::Max($p[0][0].Count, $p[1][0].Count); $i++) {
        $x = if ($i -lt $p[0][0].Count) { $p[0][0][$i] } else { 0 }; $y = if ($i -lt $p[1][0].Count) { $p[1][0][$i] } else { 0 }
        if ($x -ne $y) { return [Math]::Sign($x - $y) } }
    if ($p[0][1] -eq $p[1][1]) { return 0 }
    if ($A -eq 'v1.4-PRE1' -and $B -match '^v1\.4-PRE1-rev\d+$') { return 1 }
    if ($B -eq 'v1.4-PRE1' -and $A -match '^v1\.4-PRE1-rev\d+$') { return -1 }
    if (-not $p[0][1]) { return 1 }; if (-not $p[1][1]) { return -1 }
    # rev1: natural pre-release ordering (beta-r10 > beta-r9, beta-rev2 > beta-rev1)
    $ma = [regex]::Matches($p[0][1], '\d+|\D+'); $mb = [regex]::Matches($p[1][1], '\d+|\D+')
    for ($i = 0; $i -lt [Math]::Max($ma.Count, $mb.Count); $i++) {
      if ($i -ge $ma.Count) { return -1 }; if ($i -ge $mb.Count) { return 1 }
      $ta = $ma[$i].Value; $tb = $mb[$i].Value
      if ($ta -match '^\d+$' -and $tb -match '^\d+$') { $na = [int64]$ta; $nb = [int64]$tb; if ($na -ne $nb) { return [Math]::Sign($na - $nb) } }
      elseif ($ta -ne $tb) { return [Math]::Sign([string]::Compare($ta, $tb, [StringComparison]::OrdinalIgnoreCase)) }
    }
    return 0
}
$BetaKey = 'HKCU:\Software\PSWloader'
$u.UpdBeta.IsChecked = ((Get-ItemProperty -Path $BetaKey -Name BetaUpdates -ErrorAction SilentlyContinue).BetaUpdates -eq 1)
function Find-Update {
  if ($script:UpdBusy) { return }   # v1.9: a download or install is running - its state stays on the page
  $rs = Restore-UpdState
  if ($rs -eq 'busy' -or $rs -eq 'ready') { if ($rs -eq 'busy') { $u.UpdInstall.IsEnabled = $false }; return }   # v1.9.7: keep already-staged local/GitHub package ready
  $beta = [bool]$u.UpdBeta.IsChecked
  $u.UpdState.Text = (L 'Looking for updates ...'); $u.UpdInstall.IsEnabled = $false; $u.UpdInstall.Style = $root.Resources['Btn']
  $u.UpdLatestCap.Text = (L 'NEWEST VERSION')
  # v1.9: PSWUpdater.exe started by hand hands its version over (HKCU UpdLocalVersion/UpdLocalExe): that release is offered
  $loc = [string](Get-ItemProperty -Path $BetaKey -Name UpdLocalVersion -ErrorAction SilentlyContinue).UpdLocalVersion
  if ($loc -notmatch '^v\d+(\.\d+){1,3}(-[A-Za-z0-9._-]+)?$') { $loc = '' }
  if ($loc) { try { Remove-ItemProperty -Path $BetaKey -Name UpdLocalVersion -ErrorAction Stop } catch { }
              $script:UpdLocalExe = [string](Get-ItemProperty -Path $BetaKey -Name UpdLocalExe -ErrorAction SilentlyContinue).UpdLocalExe
              $u.UpdLatestCap.Text = (L 'VERSION OF THE STARTED UPDATER') }
  $script:UpdLegacy = $false
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $hdr = @{ 'User-Agent' = 'PSWloader-Dashboard' }
    if ($loc) { $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/tags/$loc" -Headers $hdr -TimeoutSec 15 }
    else {
      # v1.9: one list for both - the stable releases always, the pre-releases with the switch on; the newest by version wins,
      # so a newer stable release is offered over an older pre-release (and the other way round).
      # v1.3.1: Windows PowerShell 5.1 puts the JSON array of Invoke-RestMethod into the pipeline as ONE object - filtered
      # directly, $_ was the whole list and nothing passed ("No release found."). Through a variable the array is enumerated.
      $resp = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases?per_page=50" -Headers $hdr -TimeoutSec 15
      $all = @($resp | Where-Object { $_.tag_name -and -not $_.draft -and ($beta -or -not $_.prerelease) })
      $rel = $null; foreach ($r in $all) { if (-not $rel -or (Compare-PswVersion ([string]$r.tag_name) ([string]$rel.tag_name)) -gt 0) { $rel = $r } }
    }
    if (-not $rel) { $u.UpdLatest.Text = '-'; $u.UpdLatestDate.Text = ''; $u.UpdState.Text = (L 'No release found.'); return }
    if ($script:UpdReady -and $script:UpdReadyTag -ne [string]$rel.tag_name) { $script:UpdReady = $false }   # another release than the prepared one
    $script:UpdRel = $rel
    $u.UpdLatest.Text = "$($rel.tag_name)$(if ($rel.prerelease) { '  (' + (L 'pre-release') + ')' })"; $u.UpdLatestDate.Text = try { LF 'published {0}' @(([datetime]$rel.published_at).ToString('dd.MM.yyyy')) } catch { '' }
    $cmp = Compare-PswVersion ([string]$rel.tag_name) ([string]$script:Info.Version)
    if ($null -ne $cmp -and ($cmp -gt 0 -or ($loc -and $cmp -ge 0))) {   # v1.9.11: allow upgrade or manual local reinstall of same version (still blocks downgrades)
      $isReinstall = ($cmp -eq 0)
      if ($isReinstall -and $script:UpdLocalExe -and (Test-Path -LiteralPath $script:UpdLocalExe)) {
        $script:UpdLegacy = $true
        $u.UpdState.Text = LF 'PSWloader {0} is already installed. Click to reinstall it via the Dashboard.' @($rel.tag_name)
        $u.UpdInstall.Content = (L 'Reinstall update')
      } else {
        $u.UpdState.Text = if ($rel.prerelease) { LF 'PSWloader {0} is available - a pre-release, experimental, at your own risk.' @($rel.tag_name) } else { LF 'PSWloader {0} is available.' @($rel.tag_name) }
        $u.UpdInstall.Content = (L 'Download update')
      }
      $u.UpdInstall.IsEnabled = $true; $u.UpdInstall.Style = $root.Resources['Primary'] }
    elseif ($null -eq $cmp) { $u.UpdState.Text = LF 'The installed version ({0}) could not be compared with {1}.' @($script:Info.Version, $rel.tag_name) }
    else { $u.UpdState.Text = (L 'PSWloader is up to date.') }
  } catch {
    $u.UpdState.Text = (L 'GitHub could not be reached - check the network connection.')
    if ($loc -and $script:UpdLocalExe -and (Test-Path -LiteralPath $script:UpdLocalExe)) {   # v1.9.7: unpublished/offline local updater -> stage into Dashboard native flow
      $script:UpdLegacy = $true; $u.UpdLatest.Text = $loc; $u.UpdInstall.Content = (L 'Prepare local update'); $u.UpdInstall.IsEnabled = $true; $u.UpdInstall.Style = $root.Resources['Primary']
      $u.UpdState.Text = LF "PSWloader {0} is not published on GitHub yet. Click 'Prepare local update' to stage it into the Dashboard." @($loc) }
  }
}
$u.UpdCheck.Add_Click({ Find-Update })
# automatic update check at sign-in: per user (HKCU AutoUpdateCheck); without it the machine-wide updater.json counts
$autoVal = (Get-ItemProperty -Path $BetaKey -Name AutoUpdateCheck -ErrorAction SilentlyContinue).AutoUpdateCheck
if ($null -eq $autoVal) { $autoVal = 1; try { $j = Get-Content "$Data\updater.json" -Raw | ConvertFrom-Json; if ($null -ne $j.autoCheck -and -not [bool]$j.autoCheck) { $autoVal = 0 } } catch { } }
$u.UpdAuto.IsChecked = ([int]$autoVal -ne 0)
$u.UpdAuto.Add_Click({
  try { if (-not (Test-Path $BetaKey)) { New-Item -Path $BetaKey -Force | Out-Null }
        Set-ItemProperty -Path $BetaKey -Name AutoUpdateCheck -Value ([int][bool]$this.IsChecked) -Type DWord } catch { } })
# start with Windows: per user (HKCU DashboardAutostart, 0 = off); the Run entry itself belongs to PSWSetup (all users)
$u.ToolAutostart.IsChecked = ((Get-ItemProperty -Path $BetaKey -Name DashboardAutostart -ErrorAction SilentlyContinue).DashboardAutostart -ne 0)
$u.ToolAutostart.Add_Click({
  try { if (-not (Test-Path $BetaKey)) { New-Item -Path $BetaKey -Force | Out-Null }
        Set-ItemProperty -Path $BetaKey -Name DashboardAutostart -Value ([int][bool]$this.IsChecked) -Type DWord } catch { } })
# v1.8.8: all 40 GPU compute units (base PS5). The GPU driver reads CuMode (40 = all, 24 = as shipped) at its start, keeps
# what it applied in CuModeLastApplied and turns the setting off by itself (CuMode 24 + CuModeClosedReason) after a start
# with all units that did not run 3 minutes without a GPU reset. Written by the PSWloader Power task (SYSTEM).
# The switch opens a confirmation page in the window (risks, restart needed): Restart now saves and restarts, Close cancels.
# r4: the driver keeps CuMode and its records in its settings store (active StateV2 generation\Data); Parameters only
# before its first start.
function Get-CuKey {
  $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  $act = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
  if ($act -and (Test-Path "$sv2\Generations\$act\Data")) { "$sv2\Generations\$act\Data" } else { 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' }
}
function Update-CuUi {
  $p = Get-ItemProperty -Path (Get-CuKey) -ErrorAction SilentlyContinue
  $want = ($p -and $p.CuMode -eq 40); $last = $(if ($p) { $p.CuModeLastApplied } else { $null })
  $u.CuUnlock.IsChecked = $want
  $eff = $script:PwrPreset -eq 'efficiency'   # v1.9.2: Efficiency runs the 36 base units - the switch works in Performance only
  $u.CuUnlock.IsEnabled = -not $eff
  $u.CuNote.Text = $(if ($eff) { L 'Performance only' } elseif ($want -and $last -ne 40) { L 'after restart' } elseif (-not $want -and $last -eq 40) { L 'off after restart' }
    elseif (-not $want -and $p -and $null -ne $p.CuModeClosedReason) { L 'turned off automatically' } else { '' })
}
function Update-ConsoleModeUi {
  $isPro = [bool]$script:IsPro
  if ($isPro) {
    $u.CuRow.Visibility = 'Collapsed'; $u.CuLine.Visibility = 'Collapsed'
    $u.ProGpuRow.Visibility = 'Visible'; $u.ProGpuLine.Visibility = 'Visible'
    $u.PwrEffDesc.Text = L "CPU up to 2.4 GHz, GPU up to 1.8 GHz, clocks down when idle $([char]0xB7) Quietest, saves power"
    $u.PwrOcDesc.Text  = L "CPU up to 3.5 GHz, GPU up to 2.35 GHz (60 CU), clocks down when idle $([char]0xB7) Default"
    if ($u.GfxFsrDesc) { $u.GfxFsrDesc.Text = L 'Enables FSR 4 driver path in supported games (except anti-cheat titles).' }
    $vi = if ($script:Info) { $script:Info.Viola } else { $null }
    if ($vi -and $vi.State -eq 1 -and $vi.WgpAfter -ge 30) {
      $u.ProGpuDot.Fill = Br '#3EC96A'
      $u.ProGpuText.Text = L "PS5 Pro Viola $([char]0xB7) 60 GPU units active"
      $u.ProGpuText.Foreground = Br '#D8F5E3'
    } elseif ($vi -and $vi.State -eq 1 -and $vi.WgpAfter -gt 0) {
      $u.ProGpuDot.Fill = Br '#E8A33D'
      $u.ProGpuText.Text = (L 'PS5 Pro Viola · {0} of 60 units active') -f ($vi.WgpAfter * 2)
      $u.ProGpuText.Foreground = Br '#F5DCA8'
    } elseif ($vi -and $vi.State -eq 2) {
      $u.ProGpuDot.Fill = Br '#E55353'
      $u.ProGpuText.Text = L 'PS5 Pro fallback · Base firmware active'
      $u.ProGpuText.Foreground = Br '#F5B8B8'
    } else {
      $u.ProGpuDot.Fill = Br '#3A86E0'
      $u.ProGpuText.Text = L 'PS5 Pro Viola · 60 GPU units'
      $u.ProGpuText.Foreground = Br '#D8E8FA'
    }
  } else {
    $u.CuRow.Visibility = 'Visible'; $u.CuLine.Visibility = 'Visible'
    $u.ProGpuRow.Visibility = 'Collapsed'; $u.ProGpuLine.Visibility = 'Collapsed'
    $u.PwrEffDesc.Text = L "CPU up to 2.4 GHz, GPU up to 1.6 GHz, clocks down when idle $([char]0xB7) Quietest, saves power"
    $u.PwrOcDesc.Text  = L "CPU up to 3.5 GHz, GPU up to 2.23 GHz, clocks down when idle $([char]0xB7) Default"
    if ($u.GfxFsrDesc) { $u.GfxFsrDesc.Text = L 'Uses RDNA 2 driver path in FSR 4 games (except anti-cheat titles).' }
  }
}
function Set-CuMode([bool]$On, $Extra = $null) {   # $true when the PSWloader Power task wrote it; $Extra: power/fan settings in the same request
  $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"
  $req = [ordered]@{ cuUnlock = $On }
  if ($Extra) { foreach ($k in $Extra.Keys) { $req[$k] = $Extra[$k] } } else { $req.cuOnly = $true }
  try { if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force $reqDir | Out-Null }
        Set-Content -LiteralPath $reqFile -Value ($req | ConvertTo-Json -Compress) -Encoding UTF8 } catch { return $false }
  if (-not (Start-UserTask 'PSWloader Power')) { return $false }
  $deadline = (Get-Date).AddSeconds(8)   # the task writes CuMode within a second
  do { Start-Sleep -Milliseconds 250; $cm = (Get-ItemProperty -Path (Get-CuKey) -Name CuMode -ErrorAction SilentlyContinue).CuMode } while (($cm -eq 40) -ne $On -and (Get-Date) -lt $deadline)
  ($cm -eq 40) -eq $On
}
$script:IsPro = $false
try {
  $gpuPnp = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { [string]$_.PNPDeviceID }) -join ' '
  if ($gpuPnp -match 'VEN_1002&DEV_13D[AC]') { $script:IsPro = $true }
} catch { }
Update-CuUi
Update-ConsoleModeUi
# v1.3.4-pre1: Dedicated GPU memory (VRAM) unified inside Graphics tab (1.0..8.0 GB in 0.5 GB steps, FAT32-free via \PS5UEFI.CFG + warm restart)
function Get-ActiveVramGb {
  try {
    $cls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0000'
    $q = (Get-ItemProperty -Path $cls -Name 'HardwareInformation.qwMemorySize' -ErrorAction SilentlyContinue).'HardwareInformation.qwMemorySize'
    if ($q -and $q -gt 0) { return [Math]::Round(($q / 1GB) * 2.0) / 2.0 }
  } catch { }
  return 6.0
}
function Get-VramZone([double]$Gb) {
  if ($Gb -le 3.5) { return @{ Color = '#E89A3C'; Text = (L 'Not recommended for gaming') } }
  elseif ($Gb -le 6.0) { return @{ Color = '#3EC96A'; Text = (L 'Recommended for gaming') } }
  else { return @{ Color = '#E55353'; Text = (L 'Not recommended to use') } }
}
$script:VramInv = [System.Globalization.CultureInfo]::InvariantCulture
function Update-VramUi([double]$SelGb = -1) {
  $cur = Get-ActiveVramGb
  if ($SelGb -lt 1.0) { $SelGb = [Math]::Max(1.0, [Math]::Min(8.0, [Math]::Round($cur * 2.0) / 2.0)) }
  $SelGb = [Math]::Max(1.0, [Math]::Min(8.0, [Math]::Round($SelGb * 2.0) / 2.0))
  $script:VramSelected = $SelGb
  $z = Get-VramZone $SelGb
  $curTxt = $cur.ToString('0.0', $script:VramInv); $selTxt = $SelGb.ToString('0.0', $script:VramInv)
  $totalPool = if ($script:Info -and $script:Info.RamTotal -gt 0) { [Math]::Round(($script:Info.RamTotal / 1GB) + $cur, 1) } elseif ($script:IsPro) { 16.7 } else { 14.7 }
  $ramEst = [Math]::Max(1.0, [Math]::Round($totalPool - $SelGb, 1)).ToString('0.0', $script:VramInv)
  $u.VramActive.Text = ((L 'Currently {0} GB') -f $curTxt)
  $u.VramVal.Text = "$selTxt GB"
  $u.VramVal.Foreground = Br $z.Color
  $u.VramSplit.Text = ((L '(~{0} GB system memory)') -f $ramEst)
  $u.VramDot.Fill = Br $z.Color
  $u.VramZoneText.Text = $z.Text
  $u.VramZoneText.Foreground = Br $z.Color
  $u.VramMinus.IsEnabled = ($SelGb -gt 1.0)
  $u.VramPlus.IsEnabled = ($SelGb -lt 8.0)
}
function Open-VramPage {
  $cur = Get-ActiveVramGb
  $sel = [Math]::Max(1.0, [Math]::Min(8.0, [Math]::Round($cur * 2.0) / 2.0))
  $script:VramSyncing = $true; $u.VramSlider.Value = $sel; $script:VramSyncing = $false
  $u.VramFoot.Foreground = Br '#9A9A95'
  $u.VramFoot.Text = (L 'Takes effect after a restart.')
  $u.VramRestart.Visibility = 'Collapsed'
  Update-VramUi $sel
  Show-Page 'Graphics'
  if ($u.GfxScroll) { $u.GfxScroll.ScrollToTop() }
}
function Invoke-VramApply([bool]$RestartNow = $false) {
  $gb = [double]$script:VramSelected
  $gbTxt = $gb.ToString('0.0', $script:VramInv)
  $mb = [int][Math]::Round($gb * 1024.0)
  $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"; $stFile = "$Data\dashboard\vram-status.json"
  Remove-Item -LiteralPath $stFile -Force -ErrorAction SilentlyContinue
  $u.VramApply.IsEnabled = $false; $u.VramRestart.IsEnabled = $false
  $u.VramFoot.Foreground = Br '#9A9A95'
  $u.VramFoot.Text = (L 'Saving...')
  try {
    if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force -Path $reqDir | Out-Null }
    Set-Content -LiteralPath $reqFile -Value (@{ vramMb = $mb; vramGb = $gb; vramRestart = $RestartNow; vramOnly = $true } | ConvertTo-Json -Compress) -Encoding UTF8
  } catch {
    $u.VramFoot.Foreground = Br '#E55353'; $u.VramFoot.Text = (L 'Could not write VRAM request.')
    $u.VramApply.IsEnabled = $true; $u.VramRestart.IsEnabled = $true; return
  }
  if (-not (Start-UserTask 'PSWloader Power')) {
    $u.VramFoot.Foreground = Br '#E55353'; $u.VramFoot.Text = (L 'Could not start the PSWloader Power helper task.')
    $u.VramApply.IsEnabled = $true; $u.VramRestart.IsEnabled = $true; return
  }
  $deadline = (Get-Date).AddSeconds(8)
  while (-not (Test-Path -LiteralPath $stFile) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
  $res = if (Test-Path -LiteralPath $stFile) { try { Get-Content -LiteralPath $stFile -Raw | ConvertFrom-Json } catch { $null } } else { $null }
  $u.VramApply.IsEnabled = $true; $u.VramRestart.IsEnabled = $true
  if ($res -and $res.ok) {
    $u.VramFoot.Foreground = Br '#3EC96A'
    $u.VramFoot.Text = ((L 'Saved ({0} GB). Restart Windows to apply.') -f $gbTxt)
    $u.VramRestart.Visibility = 'Visible'
  } else {
    $why = if ($res -and $res.reason) { [string]$res.reason } else { 'timeout' }
    $u.VramFoot.Foreground = Br '#E55353'
    $u.VramFoot.Text = ((L 'Could not save VRAM setting ({0}).') -f $why)
  }
}
$u.VramSlider.Add_ValueChanged({
  if ($script:VramSyncing) { return }
  $v = [Math]::Round([double]$u.VramSlider.Value * 2.0) / 2.0
  $u.VramFoot.Foreground = Br '#9A9A95'; $u.VramFoot.Text = (L 'Takes effect after a restart.'); $u.VramRestart.Visibility = 'Collapsed'
  Update-VramUi $v
})
$u.VramMinus.Add_Click({
  $v = [Math]::Max(1.0, [Math]::Round(([double]$script:VramSelected - 0.5) * 2.0) / 2.0)
  $script:VramSyncing = $true; $u.VramSlider.Value = $v; $script:VramSyncing = $false
  $u.VramFoot.Foreground = Br '#9A9A95'; $u.VramFoot.Text = (L 'Takes effect after a restart.'); $u.VramRestart.Visibility = 'Collapsed'
  Update-VramUi $v
})
$u.VramPlus.Add_Click({
  $v = [Math]::Min(8.0, [Math]::Round(([double]$script:VramSelected + 0.5) * 2.0) / 2.0)
  $script:VramSyncing = $true; $u.VramSlider.Value = $v; $script:VramSyncing = $false
  $u.VramFoot.Foreground = Br '#9A9A95'; $u.VramFoot.Text = (L 'Takes effect after a restart.'); $u.VramRestart.Visibility = 'Collapsed'
  Update-VramUi $v
})
$u.VramApply.Add_Click({ Invoke-VramApply $false })
$u.VramRestart.Add_Click({ Invoke-VramApply $true })
Update-VramUi
$u.CuUnlock.Add_Click({   # the switch only asks; the confirmation page decides
  $script:CuWant = [bool]$this.IsChecked; $script:CuToEff = $false
  if ($script:CuWant) {
    $u.CuHead.Text = (L 'Unlock all 40 GPU units?')
    $u.CuIntro.Text = (L 'The PS5 GPU has 40 compute units; 4 of them are switched off at the factory. Turning them on gives up to about 10 % more GPU power in demanding games.')
    $u.CuRisk.Visibility = 'Visible'
    $u.CuFoot.Text = (L 'Windows has to restart to turn them on.')
  } else {
    $u.CuHead.Text = (L 'Turn the extra GPU units off?')
    $u.CuIntro.Text = (L 'Are you sure you want to go back to the 36 GPU units the PS5 ships with?')
    $u.CuRisk.Visibility = 'Collapsed'
    $u.CuFoot.Text = (L 'Windows has to restart to turn them off. If you had picture errors or crashes, switch the console off completely once after that.')
  }
  $u.PagePower.Visibility = 'Collapsed'; $u.PageCu.Visibility = 'Visible'
})
# v1.9.2: with all 40 units on, Efficiency (36 base units) needs a restart: the same confirmation page asks; Close keeps Performance
function Open-CuEffPage {
  $script:CuWant = $false; $script:CuToEff = $true
  $u.CuHead.Text = (L 'Switch to Efficiency?')
  $u.CuIntro.Text = (L 'Efficiency uses the 36 GPU units the PS5 ships with. Switching turns all 40 GPU units off; you can turn them on again in Performance.')
  $u.CuRisk.Visibility = 'Collapsed'
  $u.CuFoot.Text = (L 'Windows has to restart to turn the extra units off. Without a restart the preset stays on Performance.')
  $u.PagePower.Visibility = 'Collapsed'; $u.PageCu.Visibility = 'Visible'
}
function Close-CuPage { $u.PageCu.Visibility = 'Collapsed'; Show-Page 'Power' }
function Confirm-Cu {   # only together with the restart; Close leaves everything as it was
  $on = [bool]$script:CuWant; $extra = $null
  if ($script:CuToEff) {   # Efficiency + units off in one request, then the restart
    if ($script:FanPreset -ne 3) { $script:FanPreset = 0; Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d }
    $extra = [ordered]@{ powerPreset = 'efficiency'; fanPreset = $script:FanPreset; customCurve = @(Export-FanCurve8)
                         customTemps = @($script:FanTemps.ToArray()); customDuties = @($script:FanDuties.ToArray()) }
  }
  $t0 = (Get-Date).ToUniversalTime()
  if (-not (Set-CuMode $on $extra)) { Close-CuPage; Set-PwrStatus (L 'The setting could not be saved - run the PSWloader updater once.'); return }
  if ($script:CuToEff) {
    # r4: Set-CuMode returns when CuMode is written (the first step of the request); the preset is saved after it (ThermalManager
    # -SetPreset -> PS5UEFI.CFG, then power-state.json). The restart came before that, so Windows started in Performance (36 units).
    $ok = $false; $deadline = (Get-Date).AddSeconds(30)
    do { Start-Sleep -Milliseconds 500
         try { $ps = Get-Content -LiteralPath (Join-Path $DashData 'power-state.json') -Raw -ErrorAction Stop | ConvertFrom-Json
               $ok = [string]$ps.powerPreset -eq 'efficiency' -and ([datetime]$ps.appliedAt).ToUniversalTime() -gt $t0 } catch { } }
    while (-not $ok -and (Get-Date) -lt $deadline)
    $script:PwrPreset = 'efficiency'; $script:CuToEff = $false; Update-PowerFanButtons; Draw-FanCurve
    if (-not $ok) { Close-CuPage; Update-CuUi; Set-PwrStatus (L 'Efficiency is still being saved - restart Windows in a minute to finish.'); return }
  }
  Close-CuPage; Update-CuUi
  Set-PwrStatus (L $(if ($on) { 'Restarting - all 40 GPU units on ...' } else { 'Restarting - all 40 GPU units off ...' }))
  Start-Process shutdown.exe -ArgumentList '/r /t 0' -WindowStyle Hidden
}
$u.CuRestart.Add_Click({ Confirm-Cu })
$u.CuCancel.Add_Click({ Close-CuPage; Update-CuUi })
$u.UpdBeta.Add_Click({
  try { if (-not (Test-Path $BetaKey)) { New-Item -Path $BetaKey -Force | Out-Null }
        Set-ItemProperty -Path $BetaKey -Name BetaUpdates -Value ([int][bool]$this.IsChecked) -Type DWord } catch { }
  Find-Update })
# v1.9 (PSWloader v1.3.2): the update in this window, without an administrator prompt. "Download update" asks the SYSTEM task
# "PSWloader Update" (PSWUpdateRun.ps1) to fetch the package of this release from GitHub and check it - only the release name
# goes into the request, the task downloads from the PSWloader releases itself; the page follows its status.json (download
# progress, check), then "Start update" (v1.9.2: the only button) starts the install and the full-screen update screen
# (PSWUpdateScreen.ps1: live steps, keyboard and mouse paused); the task restarts Windows by itself, after the restart this page
# shows the result (result.json). Without the task (an installation before v1.3.2) the old way: the updater with a prompt.
$UpdReqDir = "$Data\update-req"; $UpdStatusFile = "$Data\update\status.json"; $UpdResultFile = "$Data\update\result.json"
$script:UpdBusy = $false; $script:UpdRel = $null
function Read-JsonFile([string]$p) { try { if (Test-Path -LiteralPath $p) { return (Get-Content -LiteralPath $p -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json) } } catch { }; $null }
function Set-UpdView([string]$View) {
  $u.UpdProg.Visibility = if ($View -eq 'prog') { 'Visible' } else { 'Collapsed' }
  $u.UpdAsk.Visibility = if ($View -eq 'ask') { 'Visible' } else { 'Collapsed' }
  $u.UpdResult.Visibility = if ($View -eq 'result') { 'Visible' } else { 'Collapsed' }
}
function Set-UpdBar([int]$Pct, [string]$Text) {
  $p = [Math]::Max(0, [Math]::Min(100, $Pct)); $w = $u.UpdTrack.ActualWidth; if ($w -le 0) { $w = 560 }
  $u.UpdBar.Width = if ($Pct -lt 0) { 0 } else { $w * $p / 100 }; $u.UpdPct.Text = if ($Pct -lt 0) { '' } else { "$p %" }; $u.UpdProgText.Text = $Text
}
function Request-Update([hashtable]$Req) {
  try { New-Item -ItemType Directory -Force $UpdReqDir | Out-Null
        ($Req | ConvertTo-Json) | Set-Content -LiteralPath "$UpdReqDir\request.json" -Encoding UTF8 -ErrorAction Stop } catch { return $false }
  $script:UpdReqAt = Get-Date
  Start-UserTask 'PSWloader Update'
}
$script:UpdElfUrl = ''
$script:CachedOemStrings = $null
function Parse-PswFwRev([string]$s) {
  if ($s -match 'r(\d+)\.(\d+)\.(\d+)') { return ([int64]$Matches[1] * 1000000 + [int64]$Matches[2] * 1000 + [int64]$Matches[3]) }
  return $null
}
function Get-PswBootInfo {
  $oems = @()
  if ($script:Info -and $script:Info.OemStrings) {
    $oems = @($script:Info.OemStrings)
  } else {
    if ($null -eq $script:CachedOemStrings) {
      try { $script:CachedOemStrings = @((Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).OEMStringArray) } catch { $script:CachedOemStrings = @() }
    }
    $oems = @($script:CachedOemStrings)
  }
  $bootMode = ''; $bootRev = ''
  foreach ($o in $oems) { if ([string]$o -match '^PSW_BOOT=(elf|esp):(r\d+\.\d+\.\d+)$') { $bootMode = $Matches[1]; $bootRev = $Matches[2]; break } }
  $bootVal = if ($bootRev) { Parse-PswFwRev $bootRev } else { $null }
  return @{ mode = $bootMode; rev = $bootRev; val = $bootVal }
}
function Test-ElfUpdateNeeded([string]$NeedRev, [bool]$PayloadChanged) {
  if (-not $PayloadChanged -and -not $NeedRev) { return $false }
  $needVal = Parse-PswFwRev $NeedRev
  $bi = Get-PswBootInfo
  if ($bi.mode -eq 'elf' -and $null -ne $bi.val -and ($null -eq $needVal -or $bi.val -ge $needVal)) { return $false }
  $confRev = [string](Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name 'ConfirmedElfRev' -ErrorAction SilentlyContinue).ConfirmedElfRev
  $confVal = if ($confRev) { Parse-PswFwRev $confRev } else { $null }
  if ($null -ne $confVal -and ($null -eq $needVal -or $confVal -ge $needVal)) { return $false }
  if ($bi.mode -eq 'esp' -and $null -ne $bi.val -and ($null -eq $needVal -or $bi.val -ge $needVal)) {
    $isPro = if ($script:Info -and $null -ne $script:Info.IsPro) {
      [bool]$script:Info.IsPro
    } else {
      [bool](@(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'DEV_13D[AC]' }).Count)
    }
    if (-not $isPro) { return $false }
    $violaFw = if ($script:Info -and $script:Info.Viola) {
      [int]$script:Info.Viola.Fw
    } else {
      $vf = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name 'ViolaFirmware' -ErrorAction SilentlyContinue).ViolaFirmware
      if ($null -ne $vf) { [int]$vf } else { -1 }
    }
    if ($violaFw -eq 1) { return $false }
  }
  if (-not $bi.mode -and $script:Info -and $script:Info.Firmware) {
    $fwVal = Parse-PswFwRev ([string]$script:Info.Firmware)
    if ($null -ne $fwVal -and ($null -eq $needVal -or $fwVal -ge $needVal)) { return $false }
  }
  return $true
}
function Update-ElfWarn {
  $vj = if ($script:Info -and $script:Info.VersionJson) { $script:Info.VersionJson } else { Read-JsonFile "$Data\version.json" }
  $needRev = if ($vj -and $vj.elfRequiredRev) { [string]$vj.elfRequiredRev } elseif ($vj -and $vj.payloadChanged) { [string]$vj.minFirmware } else { '' }
  if (-not $needRev) { $u.UpdElfWarn.Visibility = 'Collapsed'; return }
  $bi = Get-PswBootInfo
  if (-not (Test-ElfUpdateNeeded $needRev ([bool]($vj -and $vj.payloadChanged)))) {
    $u.UpdElfWarn.Visibility = 'Collapsed'; return
  }
  $elfVer = if ($vj -and $vj.elfRequiredVersion) { [string]$vj.elfRequiredVersion } elseif ($vj -and $vj.version) { [string]$vj.version } else { 'latest' }
  $script:UpdElfUrl = "https://github.com/$Repo/releases/tag/$elfVer"
  $u.UpdElfWarnHead.Text = (L 'PSWloader.elf update required')
  $u.UpdElfWarnText.Text = if ($bi.mode -eq 'esp') {
    (L 'This console started the updated firmware from your Windows drive, so GameOS still uses an older PSWloader.elf. Replace PSWloader.elf in your PS5 Payload Manager with the one from PSWloader {0} and start Windows from GameOS once.') -f $elfVer
  } else {
    (L 'An updated PSWloader.elf from PSWloader {0} (firmware {1} or newer) is required. Replace PSWloader.elf in your PS5 Payload Manager and start Windows from GameOS.') -f $elfVer, $needRev
  }
  $u.UpdElfWarn.Visibility = 'Visible'
}
$u.UpdElfOpen.Add_Click({
  $targetUrl = if ($script:UpdElfUrl) { $script:UpdElfUrl } else { "https://github.com/$Repo/releases" }
  Start-Process $targetUrl
})
function Show-UpdResult {
  Update-ElfWarn
  $r = Read-JsonFile $UpdResultFile; if (-not $r -or -not $r.at) { return $false }
  $k = 'HKCU:\Software\PSWloader'
  $seen = [string](Get-ItemProperty -Path $k -Name UpdResultShown -ErrorAction SilentlyContinue).UpdResultShown
  if ($seen -eq [string]$r.at) { return $false }
  $ok = $r.status -eq 'OK' -or $r.status -eq 'WARN'
  $u.UpdResultHead.Text = if ($ok) { (L 'PSWloader {0} is installed') -f $r.version } else { (L 'The update to PSWloader {0} did not finish') -f $r.version }
  $txt = if ($ok) { (L 'Updated from {0} to {1}.') -f $r.previous, $r.version } else { (L 'Nothing was restarted. The log is in C:\PSWSetup\Update.') }
  $u.UpdNews.Visibility = 'Collapsed'
  $w = @($r.warnings | Where-Object { $_ }); if ($w.Count) { $txt += "`n" + (L 'Notes') + ': ' + ($w -join '; ') }
  $resNeedRev = if ($r.elfRequiredRev) { [string]$r.elfRequiredRev } else { $vj0 = Read-JsonFile "$Data\version.json"; if ($vj0 -and $vj0.elfRequiredRev) { [string]$vj0.elfRequiredRev } elseif ($vj0 -and $vj0.minFirmware) { [string]$vj0.minFirmware } else { '' } }
  if ($ok -and (Test-ElfUpdateNeeded $resNeedRev ([bool]$r.payloadChanged))) { $txt += "`n`n" + (L 'Important: This release also updates PSWloader.elf - please replace PSWloader.elf in your PS5 Payload Manager.') }
  $u.UpdResultText.Text = $txt
  $u.UpdResult.Background = (Br $(if ($ok) { '#1E2A20' } else { '#2E2020' })); $u.UpdResult.BorderBrush = (Br $(if ($ok) { '#4E9A58' } else { '#C0504D' }))
  Set-UpdView 'result'
  try { if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }; Set-ItemProperty -Path $k -Name UpdResultShown -Value ([string]$r.at) -Type String } catch { }
  $true
}
function Apply-UpdStatus($st) {
  if (-not $st) { return }
  switch ([string]$st.phase) {
    'downloading' { $script:UpdBusy = $true; Set-UpdView 'prog'; Set-UpdBar ([int]$st.percent) (L ([string]$st.text)); $u.UpdState.Text = (L "Downloading PSWloader $($st.version) ...") }
    'verifying'   { $script:UpdBusy = $true; Set-UpdView 'prog'; Set-UpdBar 100 (L ([string]$st.text)); $u.UpdState.Text = (L 'Checking the package ...') }
    'ready'       { $script:UpdBusy = $false; $script:UpdTimer.Stop(); $script:UpdLegacy = $false; Set-UpdView 'ask'
                    $u.UpdLatest.Text = [string]$st.version
                    $u.UpdAskHead.Text = if ([string]$st.source -eq 'local') { (L 'PSWloader {0} is ready to install.') -f $st.version } else { (L "PSWloader $($st.version) is downloaded") }
                    $askMsg = L 'Start update: the screen switches to the update view, keyboard and mouse pause, and the console restarts by itself when the update is installed. Save your work first.'
                    $stNeedRev = if ($st.elfRequiredRev) { [string]$st.elfRequiredRev } else { $pv0 = Read-JsonFile "$Data\update\pkg\payload\version.json"; if ($pv0 -and $pv0.elfRequiredRev) { [string]$pv0.elfRequiredRev } elseif ($pv0 -and $pv0.minFirmware) { [string]$pv0.minFirmware } else { '' } }
                    if (Test-ElfUpdateNeeded $stNeedRev ([bool]$st.payloadChanged)) { $askMsg += "`n`n" + (L 'Important: This release also updates PSWloader.elf - please replace PSWloader.elf in your PS5 Payload Manager after the restart.') }
                    $u.UpdAskText.Text = $askMsg
                    $u.UpdState.Text = (L "PSWloader $($st.version) is ready to install."); $u.UpdInstall.Content = (L 'Start update'); $u.UpdInstall.IsEnabled = $true; $u.UpdInstall.Style = $root.Resources['Primary']; $script:UpdReady = $true; $script:UpdReadyTag = [string]$st.version }
    'installing'  { $script:UpdBusy = $true; Set-UpdView 'prog'; Set-UpdBar ([int]$st.percent) (L ([string]$st.text)); $u.UpdState.Text = (L "Installing PSWloader $($st.version) ...") }
    'restarting'  { $script:UpdBusy = $true; Set-UpdView 'prog'; Set-UpdBar 100 (L 'The console restarts now.'); $u.UpdState.Text = (L 'The update is installed - restarting ...') }
    'failed'      { $script:UpdBusy = $false; $script:UpdTimer.Stop(); Set-UpdView ''; $u.UpdState.Text = (L ([string]$st.text)); $u.UpdInstall.Content = (L 'Try again'); $u.UpdInstall.IsEnabled = [bool]$script:UpdRel }
  }
}
$script:UpdTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:UpdTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$script:UpdTimer.Add_Tick({
  try {
    # the task ignores a start while its previous run is still ending (IgnoreNew): a request nobody took is started again
    if ($script:UpdReqAt -and (Test-Path -LiteralPath "$UpdReqDir\request.json") -and ((Get-Date) - $script:UpdReqAt).TotalSeconds -ge 5) {
      $script:UpdReqAt = Get-Date; [void](Start-UserTask 'PSWloader Update') }
    $st = Read-JsonFile $UpdStatusFile
    if (-not $st) { return }
    if ($script:UpdSince -and [datetime]$st.at -lt $script:UpdSince) { return }   # the status before our request
    Apply-UpdStatus $st
  } catch { }
})
function Start-UpdDownload {
  if (-not $script:UpdRel) { return }
  $script:UpdSince = (Get-Date).AddSeconds(-2); $script:UpdReady = $false
  if (-not (Request-Update @{ action = 'prepare'; tag = [string]$script:UpdRel.tag_name })) {
    # an installation without the task "PSWloader Update" (before v1.3.2): the updater as before, it asks for administrator rights
    $chk = "$Data\updater\PSWUpdateCheck.ps1"
    if (Test-Path $chk) { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$chk`" -Force -Legacy" }
    else { Start-Process "https://github.com/$Repo/releases/latest" }
    return }
  $script:UpdBusy = $true; $u.UpdInstall.IsEnabled = $false; Set-UpdView 'prog'; Set-UpdBar 0 'Starting the download ...'
  $script:UpdTimer.Start()
}
function Start-UpdInstall {
  $script:UpdSince = (Get-Date).AddSeconds(-2)
  if (-not (Request-Update @{ action = 'start' })) { $u.UpdState.Text = (L 'The update task did not start - run the PSWloader updater once.'); return }
  $script:UpdBusy = $true; $script:UpdReady = $false; $u.UpdInstall.IsEnabled = $false; Set-UpdView 'prog'; Set-UpdBar 0 'Starting the install ...'
  $scr = "$env:ProgramFiles\PSWloader\PSWUpdateScreen.ps1"
  if (Test-Path $scr) { Start-Process "$env:SystemRoot\System32\conhost.exe" -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scr`"" -WindowStyle Hidden }
  $script:UpdTimer.Start()
}
$u.UpdInstall.Add_Click({
  if ($script:UpdReady) { $script:UpdLegacy = $false; Set-UpdView ''; Start-UpdInstall; return }   # v1.9.12: staged ready package always starts immediately
  if ($script:UpdLegacy -and $script:UpdLocalExe -and (Test-Path -LiteralPath $script:UpdLocalExe)) { Start-Process -FilePath $script:UpdLocalExe -ArgumentList '/stage-dashboard' -WorkingDirectory (Split-Path $script:UpdLocalExe); return }
  Start-UpdDownload })
function Take-OpenPage {   # v1.9: HKCU OpenPage = a page another program asked for (PSWUpdateCheck, PSWUpdater.exe)
  $k = 'HKCU:\Software\PSWloader'; $v = [string](Get-ItemProperty -Path $k -Name OpenPage -ErrorAction SilentlyContinue).OpenPage
  if ($v) { try { Remove-ItemProperty -Path $k -Name OpenPage -ErrorAction Stop } catch { } }
  if (@('Overview', 'Power', 'Health', 'Tools', 'Updates', 'Support', 'WhatsNew') -contains $v) { $v } else { '' }
}
function Restore-UpdState {   # v1.9.11: check active/staged package BEFORE Show-UpdResult, and allow >= 0 (upgrade + same-version reinstall)
  $st = Read-JsonFile $UpdStatusFile
  $inst = [string](Read-JsonFile "$Data\version.json").version
  if ($st -and $st.phase -eq 'ready' -and (Test-Path "$Data\update\pkg") -and (Compare-PswVersion ([string]$st.version) $inst) -ge 0) { $script:UpdSince = $null; Apply-UpdStatus $st; return 'ready' }
  if ($st -and @('downloading', 'verifying', 'installing') -contains [string]$st.phase -and ((Get-Date) - [datetime]$st.at).TotalMinutes -lt 10) { $script:UpdSince = $null; Apply-UpdStatus $st; $script:UpdTimer.Start(); return 'busy' }
  if (Show-UpdResult) { return 'result' }
  ''
}
# v1.9.2: "What's new" page. psw-welcome.ps1 -NewsJson keeps the news (one place for them): the releases after the previous
# installed version, newest first. A pre-release has none.
function Test-PswPreRelease { [string](Read-JsonFile "$Data\version.json").version -match '-' }
function Fill-News {
  $u.NewsCards.Children.Clear()
  $s = @("$PSScriptRoot\psw-welcome.ps1", "$Data\psw-welcome.ps1") | Where-Object { Test-Path $_ } | Select-Object -First 1
  $n = $null
  if ($s) { try { $n = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $s -NewsJson | Out-String) | ConvertFrom-Json } catch { } }
  $u.NewsVer.Text = if ($n) { [string]$n.version } else { [string](Read-JsonFile "$Data\version.json").version }
  $secs = @($(if ($n) { $n.sections }))
  if (-not $secs.Count) { $t = T 'PSWloader is up to date.' 13 '#B4B4AE'; $t.Margin = '0,0,0,12'; [void]$u.NewsCards.Children.Add($t); return }
  foreach ($sec in $secs) {
    if ($secs.Count -gt 1) { $c = T ([string]$sec.version) 12 '#8FB8EA' 'Segoe UI Semibold'; $c.Margin = '0,0,0,8'; [void]$u.NewsCards.Children.Add($c) }
    $g = New-Object System.Windows.Controls.Primitives.UniformGrid; $g.Columns = $(if (@($sec.items).Count -eq 1) { 1 } else { 2 }); $g.Margin = '0,0,-10,6'
    foreach ($it in @($sec.items)) {   # the look of the old window: a card with a thin PSWloader-blue bar on the left
      $b = New-Object System.Windows.Controls.Border; $b.Background = (Br '#242424'); $b.BorderBrush = (Br '#333333'); $b.BorderThickness = '1'; $b.CornerRadius = '8'; $b.Margin = '0,0,10,10'; $b.ClipToBounds = $true
      $gr = New-Object System.Windows.Controls.Grid
      foreach ($w0 in 4, -1) { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $(if ($w0 -gt 0) { [System.Windows.GridLength]::new($w0) } else { [System.Windows.GridLength]::new(1, 'Star') }); [void]$gr.ColumnDefinitions.Add($cd) }
      $bar = New-Object System.Windows.Controls.Border; $bar.Background = (Br '#3A86E0'); $bar.CornerRadius = '8,0,0,8'; [void]$gr.Children.Add($bar)
      $sp = New-Object System.Windows.Controls.StackPanel; $sp.Margin = '14,11,12,11'; [System.Windows.Controls.Grid]::SetColumn($sp, 1)
      $h = T ([string]$it.title) 14 '#F2F2F0' 'Segoe UI Semibold'; $h.TextWrapping = 'Wrap'; [void]$sp.Children.Add($h)
      $d = T ([string]$it.text) 12.5 '#B4B4AE'; $d.TextWrapping = 'Wrap'; $d.Margin = '0,2,0,0'; [void]$sp.Children.Add($d)
      [void]$gr.Children.Add($sp); $b.Child = $gr; [void]$g.Children.Add($b)
    }
    [void]$u.NewsCards.Children.Add($g)
  }
}
$u.UpdNews.Add_Click({ Show-Page 'WhatsNew' })

# ---------------------------------------------------------------- power & fan (v1.6: interactive gaming curve editor + named system-wide profiles + live apply)
$script:PwrPreset = 'oc'   # v1.3: Performance is the default, Balanced/Standard removed
$script:FanPreset = 0
$script:MaxFanProfiles = 5
$script:FanProfiles = New-Object 'System.Collections.Generic.List[hashtable]'
$script:ActiveFanProfileId = 'default'
$script:LastCustomProfileId = ''
$script:LiveSoC = $null; $script:LiveFan = $null
$script:FanCurvePresets = @{
  0 = @{ t = @(55,72,79,84,88,91,94,96); d = @(10,10,14,20,26,33,48,100) }   # Default (whisper-quiet GameOS-like smooth curve)
}
$script:FanTemps  = [System.Collections.Generic.List[int]]::new([int[]]@(55,72,79,84,88,91,94,96))
$script:FanDuties = [System.Collections.Generic.List[int]]::new([int[]]@(10,10,14,20,26,33,48,100))
$script:FanDragIdx = -1
$script:FanHoverIdx = -1
$script:FanDirty = $false
$script:FanAppliedPreset = 0
$script:FanAppliedProfileId = 'default'
$script:FanAppliedTemps = @($script:FanCurvePresets[0].t)
$script:FanAppliedDuties = @($script:FanCurvePresets[0].d)

function Test-FanMatchesApplied {
  if ($script:FanPreset -ne $script:FanAppliedPreset) { return $false }
  if ($script:FanPreset -ne 3) { return $true }
  if ([string]$script:ActiveFanProfileId -ne [string]$script:FanAppliedProfileId) { return $false }
  if ($script:FanTemps.Count -ne @($script:FanAppliedTemps).Count -or $script:FanDuties.Count -ne @($script:FanAppliedDuties).Count) { return $false }
  for ($i = 0; $i -lt $script:FanTemps.Count; $i++) {
    if ([int]$script:FanTemps[$i] -ne [int]$script:FanAppliedTemps[$i] -or [int]$script:FanDuties[$i] -ne [int]$script:FanAppliedDuties[$i]) { return $false }
  }
  return $true
}
function Update-FanApplyButton {
  if ($script:FanPreset -ne 3) {
    $u.FanApply.Visibility = 'Hidden'
    return
  }
  $u.FanApply.Visibility = 'Visible'
  $need = [bool]($script:FanDirty -or -not (Test-FanMatchesApplied))
  $u.FanApply.IsEnabled = $need
  $u.FanApply.Style = $root.Resources[$(if ($need) { 'Primary' } else { 'Btn' })]
}

function Set-PwrStatus([string]$Text) {
  $u.PwrStatus.Text = $Text
  $u.FanFooter.Visibility = $(if ($script:FanPreset -eq 3 -or -not [string]::IsNullOrWhiteSpace($Text)) { 'Visible' } else { 'Hidden' })
}
function Set-FanPoints([int[]]$Temps, [int[]]$Duties) {
  $script:FanTemps.Clear(); $script:FanDuties.Clear()
  $n = [Math]::Min($Temps.Count, $Duties.Count)
  for ($i = 0; $i -lt $n; $i++) { [void]$script:FanTemps.Add([int]$Temps[$i]); [void]$script:FanDuties.Add([int]$Duties[$i]) }
}
function Get-ActiveFanProfile {
  if ($script:FanPreset -ne 3 -or -not $script:ActiveFanProfileId -or $script:ActiveFanProfileId -eq 'default') { return $null }
  foreach ($p in $script:FanProfiles) { if ($p.id -eq $script:ActiveFanProfileId) { return $p } }
  $null
}
function Get-ActiveFanProfileName {
  if ($script:FanPreset -ne 3) { return (L 'Default') }
  $ap = Get-ActiveFanProfile
  if ($ap) { return [string]$ap.name }
  return (L 'Custom')
}
function Ensure-ActiveCustomProfile {
  $ap = Get-ActiveFanProfile
  if ($ap) { return $ap }
  if ($script:LastCustomProfileId) {
    foreach ($p in $script:FanProfiles) {
      if ($p.id -eq $script:LastCustomProfileId) {
        $script:ActiveFanProfileId = $p.id; return $p
      }
    }
  }
  if ($script:FanProfiles.Count -gt 0) {
    $script:ActiveFanProfileId = $script:FanProfiles[0].id
    $script:LastCustomProfileId = $script:ActiveFanProfileId
    return $script:FanProfiles[0]
  }
  $np = @{ id = 'prof-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)); name = (LF 'Custom {0}' @(1)); temps = @($script:FanCurvePresets[0].t); duties = @($script:FanCurvePresets[0].d) }
  [void]$script:FanProfiles.Add($np)
  $script:ActiveFanProfileId = $np.id
  $script:LastCustomProfileId = $np.id
  return $np
}
function Save-ActiveCustomPointsToProfile {
  if ($script:FanPreset -ne 3) { return }
  $ap = Ensure-ActiveCustomProfile
  $ap.temps = @($script:FanTemps.ToArray())
  $ap.duties = @($script:FanDuties.ToArray())
}
function Sort-FanProfiles {
  $sorted = @($script:FanProfiles | Sort-Object { ([string]$_.name).ToLowerInvariant() })
  $script:FanProfiles.Clear()
  foreach ($s in $sorted) { [void]$script:FanProfiles.Add($s) }
}
function Select-FanProfile([string]$ProfileId, [bool]$ApplyNow = $false) {
  Save-ActiveCustomPointsToProfile
  $hit = $null
  foreach ($p in $script:FanProfiles) { if ($p.id -eq $ProfileId) { $hit = $p; break } }
  if (-not $hit) { return }
  $script:FanPreset = 3
  $script:ActiveFanProfileId = $hit.id
  $script:LastCustomProfileId = $hit.id
  Set-FanPoints $hit.temps $hit.duties
  $script:FanHoverIdx = -1; $script:FanDragIdx = -1; $script:FanDirty = (-not $ApplyNow -and -not (Test-FanMatchesApplied))
  Update-PowerFanButtons; Draw-FanCurve
  if ($ApplyNow) { Apply-PowerFan }
}
function Remove-ActiveFanProfile {
  $ap = Get-ActiveFanProfile; if (-not $ap) { return }
  $idx = $script:FanProfiles.IndexOf($ap)
  if ($idx -ge 0) { $script:FanProfiles.RemoveAt($idx) }
  $fellBackToDefault = $false
  if ($script:FanProfiles.Count -gt 0) {
    $nxt = $script:FanProfiles[[Math]::Min($idx, $script:FanProfiles.Count - 1)]
    $script:FanPreset = 3
    $script:ActiveFanProfileId = $nxt.id
    $script:LastCustomProfileId = $nxt.id
    Set-FanPoints $nxt.temps $nxt.duties
    $script:FanDirty = -not (Test-FanMatchesApplied)
  } else {
    $script:FanPreset = 0
    $script:ActiveFanProfileId = 'default'
    $script:LastCustomProfileId = ''
    Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d
    $script:FanDirty = $false
    $fellBackToDefault = $true
  }
  Update-PowerFanButtons; Draw-FanCurve
  if ($fellBackToDefault) { Apply-PowerFan }
}
function Update-FanProfilesUi {
  Sort-FanProfiles
  $isCust = ($script:FanPreset -eq 3)
  $u.FanProfileBar.Visibility = $(if ($isCust) { 'Visible' } else { 'Hidden' })
  $u.FanHint.Visibility       = $(if ($isCust) { 'Visible' } else { 'Hidden' })
  $u.FanReset.Visibility      = $(if ($isCust) { 'Visible' } else { 'Hidden' })
  $u.FanFooter.Visibility     = $(if ($isCust -or -not [string]::IsNullOrWhiteSpace($u.PwrStatus.Text)) { 'Visible' } else { 'Hidden' })
  Update-FanApplyButton
  if (-not $isCust) {
    $u.FanCanvas.Cursor = [System.Windows.Input.Cursors]::Arrow
    return
  }
  $u.FanCanvas.Cursor = [System.Windows.Input.Cursors]::Cross
  $u.FanProfList.Children.Clear()
  foreach ($p in $script:FanProfiles) {
    $isAct = ($p.id -eq $script:ActiveFanProfileId)
    $chip = New-Object System.Windows.Controls.Button
    $chip.Style = $root.Resources[$(if ($isAct) { 'Primary' } else { 'Btn' })]
    $chip.Height = 24; $chip.Padding = '10,0'; $chip.FontSize = 11.5; $chip.Margin = '0,0,6,0'
    $chip.Content = [string]$p.name
    $chip.Tag = [string]$p.id
    if (-not $isAct) {
      $chip.Background = Br '#242424'; $chip.BorderBrush = Br '#3A3A3A'; $chip.Foreground = Br '#DADAD5'
    }
    $chip.Add_Click({ Select-FanProfile ([string]$this.Tag) $false })
    [void]$u.FanProfList.Children.Add($chip)
  }
  $u.FanProfAdd.Visibility = $(if ($script:FanProfiles.Count -lt $script:MaxFanProfiles) { 'Visible' } else { 'Collapsed' })
  $ap = Get-ActiveFanProfile
  $actVis = $(if ($ap) { 'Visible' } else { 'Collapsed' })
  $u.FanProfRename.Visibility = $actVis
  $u.FanProfDelete.Visibility = $actVis
}
function Open-FanProfileModal([string]$Mode) {
  if ($Mode -eq 'new' -and $script:FanProfiles.Count -ge $script:MaxFanProfiles) {
    Set-PwrStatus (LF 'Maximum {0} custom fan profiles reached.' @($script:MaxFanProfiles)); return
  }
  $ap = if ($Mode -eq 'rename') { Get-ActiveFanProfile } else { $null }
  if ($Mode -eq 'rename' -and -not $ap) { return }
  $e = { param($t) [Security.SecurityElement]::Escape($t) -replace "`n", '&#x0a;' }
  $titleTxt = if ($Mode -eq 'rename') { L 'Rename fan profile' } else { L 'New fan profile' }
  $subTxt = if ($Mode -eq 'rename') { L 'Up to 20 characters.' } else { LF 'Create up to {0} custom profiles.' @($script:MaxFanProfiles) }
  $defName = if ($Mode -eq 'rename') { [string]$ap.name } else { LF 'Profile {0}' @($script:FanProfiles.Count + 1) }
  $okLbl = if ($Mode -eq 'rename') { L 'Save' } else { L 'Create' }
  $dlg = [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#1B1B1B" Width="460" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="MBtn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Height" Value="36"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="18,0"/>
      <Setter Property="Foreground" Value="#F2F2F0"/><Setter Property="Background" Value="#2A2A2A"/><Setter Property="BorderBrush" Value="#3E3E3E"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" CornerRadius="6" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="MPrim" TargetType="Button" BasedOn="{StaticResource MBtn}"><Setter Property="Background" Value="$Blue"/><Setter Property="BorderBrush" Value="$Blue"/><Setter Property="Foreground" Value="#FFFFFF"/></Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Margin="26,22,26,20">
    <TextBlock FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="19" Foreground="#F2F2F0" Text="$(& $e $titleTxt)"/>
    <TextBlock FontSize="12.5" Foreground="#9A9A95" Margin="0,5,0,16" TextWrapping="Wrap" Text="$(& $e $subTxt)"/>
    <TextBlock FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="11.5" Foreground="#8A8A85" Text="$(& $e (L 'Profile name'))" Margin="0,0,0,6"/>
    <Border Background="#141414" BorderBrush="#3A3A3A" BorderThickness="1" CornerRadius="6" Padding="10,7">
      <TextBox x:Name="ProfNameBox" MaxLength="20" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" Foreground="#F2F2F0" Background="Transparent" BorderThickness="0" CaretBrush="#F2F2F0" Text="$(& $e $defName)"/>
    </Border>
  </StackPanel>
  <Border Grid.Row="1" Background="#151515" BorderBrush="#2C2C2C" BorderThickness="0,1,0,0" Padding="26,12,26,14">
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
      <Button x:Name="ProfCancel" Style="{StaticResource MBtn}" MinWidth="92" IsCancel="True" Content="$(& $e (L 'Cancel'))" Margin="0,0,8,0"/>
      <Button x:Name="ProfOk" Style="{StaticResource MPrim}" MinWidth="96" IsDefault="True" Content="$(& $e $okLbl)"/>
    </StackPanel>
  </Border>
</Grid>
"@)
  $script:ProfConfirmed = $false
  $tb = $dlg.FindName('ProfNameBox')
  $dlg.FindName('ProfOk').Add_Click({
    $nm = $tb.Text.Trim()
    if (-not $nm) { $tb.Focus(); return }
    $script:ProfConfirmed = $true
    $script:ProfChosenName = $nm
    if ($script:ModalFrame) { $script:ModalFrame.Continue = $false }
  })
  $dlg.FindName('ProfCancel').Add_Click({ if ($script:ModalFrame) { $script:ModalFrame.Continue = $false } })
  $frame = New-Object System.Windows.Threading.DispatcherFrame
  $prevFrame = $script:ModalFrame; $prevChild = $u.ModalHost.Child; $script:ModalFrame = $frame
  $u.ModalHost.Child = $dlg; $u.ModalOverlay.Visibility = 'Visible'
  $dlg.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Input, [Action]{ $tb.Focus(); $tb.SelectAll() }) | Out-Null
  try { [System.Windows.Threading.Dispatcher]::PushFrame($frame) } finally {
    $script:ModalFrame = $prevFrame
    if ($prevChild) { $u.ModalHost.Child = $prevChild } else { $u.ModalHost.Child = $null; $u.ModalOverlay.Visibility = 'Collapsed' }
  }
  if (-not $script:ProfConfirmed) { return }
  $finalName = $script:ProfChosenName
  if ($finalName.Length -gt 20) { $finalName = $finalName.Substring(0, 20).Trim() }
  if ($Mode -eq 'rename') {
    $ap.name = $finalName
    $script:FanDirty = $true
    Update-PowerFanButtons
  } else {
    Save-ActiveCustomPointsToProfile
    $np = @{ id = 'prof-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)); name = $finalName; temps = @($script:FanCurvePresets[0].t); duties = @($script:FanCurvePresets[0].d) }
    [void]$script:FanProfiles.Add($np)
    $script:FanPreset = 3
    $script:ActiveFanProfileId = $np.id
    $script:LastCustomProfileId = $np.id
    Set-FanPoints $np.temps $np.duties
    $script:FanDirty = $true
    Update-PowerFanButtons; Draw-FanCurve
  }
}
function Set-PowerCardStyle($Card, [bool]$Active) {
  $Card.Background = (Br $(if ($Active) { '#1D2B3D' } else { '#242424' }))
  $Card.BorderBrush = (Br $(if ($Active) { $Blue } else { '#343434' }))
  $Card.BorderThickness = if ($Active) { '1.5' } else { '1' }
  $sp = $Card.Child
  if ($sp -and $sp.Children.Count -ge 2) {
    $sp.Children[0].Foreground = (Br $(if ($Active) { '#FFFFFF' } else { '#E6E6E2' }))
    $sp.Children[1].Foreground = (Br $(if ($Active) { '#BBD6F7' } else { '#8E8E88' }))
  }
}
function Update-PowerFanButtons {
  Update-CuUi   # v1.9.2: the 40-unit switch follows the preset
  Set-PowerCardStyle $u.PwrEff ($script:PwrPreset -eq 'efficiency')
  Set-PowerCardStyle $u.PwrOc  ($script:PwrPreset -ne 'efficiency')   # a stored 'standard' counts as Performance
  $u.FanDefault.Style = $root.Resources[$(if ($script:FanPreset -ne 3) { 'Primary' } else { 'Btn' })]
  $u.FanCustom.Style  = $root.Resources[$(if ($script:FanPreset -eq 3) { 'Primary' } else { 'Btn' })]
  Update-FanProfilesUi
}
function Get-FanPlotMetrics {
  $w = $u.FanCanvas.ActualWidth; $h = $u.FanCanvas.ActualHeight
  if ($w -lt 80) { $w = 780 }; if ($h -lt 80) { $h = 300 }
  $ml = 42.0; $mr = 18.0; $mt = 16.0; $mb = 28.0
  @{ w = $w; h = $h; ml = $ml; mr = $mr; mt = $mt; mb = $mb; pw = ($w - $ml - $mr); ph = ($h - $mt - $mb); tMin = 35.0; tMax = 95.0 }
}
function Draw-FanCurve {
  $c = $u.FanCanvas; $c.Children.Clear()
  $m = Get-FanPlotMetrics
  $ml = $m.ml; $mt = $m.mt; $pw = $m.pw; $ph = $m.ph; $tMin = $m.tMin; $tMax = $m.tMax
  $xOf = { param($tc) $ml + (([Math]::Max($tMin, [Math]::Min($tMax, [double]$tc)) - $tMin) / ($tMax - $tMin)) * $pw }
  $yOf = { param($dp) $mt + (1.0 - ([Math]::Max(0.0, [Math]::Min(100.0, [double]$dp)) / 100.0)) * $ph }
  $cnt = $script:FanTemps.Count; if ($cnt -lt 2) { return }

  # Thermal safety zone (>= 90 C)
  $x90 = & $xOf 90
  $safe = New-Object System.Windows.Shapes.Rectangle
  $safe.Width = [Math]::Max(0, ($ml + $pw) - $x90); $safe.Height = $ph; $safe.Fill = (Br '#1AE5534B')
  [System.Windows.Controls.Canvas]::SetLeft($safe, $x90); [System.Windows.Controls.Canvas]::SetTop($safe, $mt)
  [void]$c.Children.Add($safe)

  # Horizontal grid (0..100%)
  foreach ($dp in 0, 20, 40, 60, 80, 100) {
    $y = & $yOf $dp
    $ln = New-Object System.Windows.Shapes.Line; $ln.X1 = $ml; $ln.X2 = $ml + $pw; $ln.Y1 = $y; $ln.Y2 = $y
    $ln.Stroke = (Br $(if ($dp -eq 0) { '#383838' } else { '#242424' })); $ln.StrokeThickness = 1; [void]$c.Children.Add($ln)
    $lb = T "$dp%" 10.5 '#7E7E78'; $lb.Width = 34; $lb.TextAlignment = 'Right'
    [System.Windows.Controls.Canvas]::SetLeft($lb, 2); [System.Windows.Controls.Canvas]::SetTop($lb, $y - 7); [void]$c.Children.Add($lb)
  }
  # Vertical grid (40..90 C)
  foreach ($tc in 40, 50, 60, 70, 80, 90) {
    $x = & $xOf $tc
    $ln = New-Object System.Windows.Shapes.Line; $ln.X1 = $x; $ln.X2 = $x; $ln.Y1 = $mt; $ln.Y2 = $mt + $ph
    $ln.Stroke = (Br $(if ($tc -eq 90) { '#663432' } else { '#242424' })); $ln.StrokeThickness = 1; [void]$c.Children.Add($ln)
    $lb = T "$tc$([char]0xB0)C" 10.5 $(if ($tc -eq 90) { '#E06C65' } else { '#7E7E78' })
    [System.Windows.Controls.Canvas]::SetLeft($lb, $x - 14); [System.Windows.Controls.Canvas]::SetTop($lb, $mt + $ph + 6); [void]$c.Children.Add($lb)
  }
  # Curve fill + line
  $pts = New-Object System.Windows.Media.PointCollection
  $fill = New-Object System.Windows.Media.PointCollection
  $x0 = & $xOf $tMin; $y0 = & $yOf $script:FanDuties[0]
  [void]$pts.Add((New-Object System.Windows.Point($x0, $y0)))
  [void]$fill.Add((New-Object System.Windows.Point($x0, ($mt + $ph))))
  [void]$fill.Add((New-Object System.Windows.Point($x0, $y0)))
  for ($i = 0; $i -lt $cnt; $i++) {
    $pt = New-Object System.Windows.Point((& $xOf $script:FanTemps[$i]), (& $yOf $script:FanDuties[$i]))
    [void]$pts.Add($pt); [void]$fill.Add($pt)
  }
  $xe = & $xOf $tMax; $ye = & $yOf 100
  [void]$pts.Add((New-Object System.Windows.Point($xe, $ye)))
  [void]$fill.Add((New-Object System.Windows.Point($xe, $ye)))
  [void]$fill.Add((New-Object System.Windows.Point($xe, ($mt + $ph))))
  $pg = New-Object System.Windows.Shapes.Polygon; $pg.Points = $fill; $pg.Fill = (Br '#283A86E0'); [void]$c.Children.Add($pg)
  $pl = New-Object System.Windows.Shapes.Polyline; $pl.Points = $pts; $pl.Stroke = (Br $Blue); $pl.StrokeThickness = 2.5; $pl.StrokeLineJoin = 'Round'; [void]$c.Children.Add($pl)

  # Live SoC / Fan crosshair + dot
  if ($null -ne $script:LiveSoC -and $null -ne $script:LiveFan) {
    $lx = & $xOf $script:LiveSoC; $ly = & $yOf $script:LiveFan
    $vl = New-Object System.Windows.Shapes.Line; $vl.X1 = $lx; $vl.X2 = $lx; $vl.Y1 = $mt; $vl.Y2 = $mt + $ph
    $vl.Stroke = (Br '#444EC97A'); $vl.StrokeThickness = 1; $vl.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse('3 3'); [void]$c.Children.Add($vl)
    $hl = New-Object System.Windows.Shapes.Line; $hl.X1 = $ml; $hl.X2 = $ml + $pw; $hl.Y1 = $ly; $hl.Y2 = $ly
    $hl.Stroke = (Br '#444EC97A'); $hl.StrokeThickness = 1; $hl.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse('3 3'); [void]$c.Children.Add($hl)
    $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 10; $dot.Height = 10
    $dot.Fill = (Br '#4EC97A'); $dot.Stroke = (Br '#121212'); $dot.StrokeThickness = 2
    [System.Windows.Controls.Canvas]::SetLeft($dot, $lx - 5); [System.Windows.Controls.Canvas]::SetTop($dot, $ly - 5); [void]$c.Children.Add($dot)
  }

  # Control points (Default is strictly read-only; Custom allows dragging/adding/removing)
  $last = $cnt - 1
  $isCust = ($script:FanPreset -eq 3)
  for ($i = 0; $i -lt $cnt; $i++) {
    $px = & $xOf $script:FanTemps[$i]; $py = & $yOf $script:FanDuties[$i]
    $active = ($isCust -and ($i -eq $script:FanDragIdx -or $i -eq $script:FanHoverIdx))
    if ($active) {
      $halo = New-Object System.Windows.Shapes.Ellipse; $halo.Width = 22; $halo.Height = 22
      $halo.Fill = (Br $(if ($i -eq $last) { '#33E5534B' } else { '#383A86E0' }))
      [System.Windows.Controls.Canvas]::SetLeft($halo, $px - 11); [System.Windows.Controls.Canvas]::SetTop($halo, $py - 11); [void]$c.Children.Add($halo)
    }
    $sz = if (-not $isCust) { 7.0 } elseif ($active) { 13.0 } else { 11.0 }
    $el = New-Object System.Windows.Shapes.Ellipse; $el.Width = $sz; $el.Height = $sz
    $el.Fill = (Br $(if ($i -eq $last) { '#E5534B' } elseif ($active) { '#FFFFFF' } else { '#EAEAE5' }))
    $el.Stroke = (Br $(if ($i -eq $last) { '#FF8A84' } else { $Blue })); $el.StrokeThickness = $(if ($isCust) { 2.2 } else { 1.8 })
    [System.Windows.Controls.Canvas]::SetLeft($el, $px - $sz / 2); [System.Windows.Controls.Canvas]::SetTop($el, $py - $sz / 2)
    [void]$c.Children.Add($el)
  }

  # Floating callout badge for active/hovered point (Custom mode only)
  $ti = if (-not $isCust) { -1 } elseif ($script:FanDragIdx -ge 0) { $script:FanDragIdx } else { $script:FanHoverIdx }
  if ($ti -ge 0 -and $ti -lt $cnt) {
    $px = & $xOf $script:FanTemps[$ti]; $py = & $yOf $script:FanDuties[$ti]
    $tipTxt = "P$($ti + 1)/$cnt : $($script:FanTemps[$ti]) $([char]0xB0)C  $([char]0xB7)  $($script:FanDuties[$ti]) %$(if ($ti -eq $last) { ' (max)' })"
    $tip = New-Object System.Windows.Controls.Border; $tip.Background = (Br '#E6222222'); $tip.BorderBrush = (Br $Blue)
    $tip.BorderThickness = 1; $tip.CornerRadius = '4'; $tip.Padding = '8,3'
    $tip.Child = (T $tipTxt 11.5 '#FFFFFF' 'Segoe UI Semibold')
    $tx = [Math]::Max($ml + 4, [Math]::Min($ml + $pw - 165, $px - 70))
    $ty = if ($py -lt ($mt + 38)) { $py + 14 } else { $py - 32 }
    [System.Windows.Controls.Canvas]::SetLeft($tip, $tx); [System.Windows.Controls.Canvas]::SetTop($tip, $ty)
    [void]$c.Children.Add($tip)
  }
}
function Find-NearestFanPoint([double]$X, [double]$Y) {
  $m = Get-FanPlotMetrics; $best = -1; $bestD = 22.0; $cnt = $script:FanTemps.Count
  for ($i = 0; $i -lt $cnt; $i++) {
    $px = $m.ml + (([double]$script:FanTemps[$i] - $m.tMin) / ($m.tMax - $m.tMin)) * $m.pw
    $py = $m.mt + (1.0 - ([double]$script:FanDuties[$i] / 100.0)) * $m.ph
    $dist = [Math]::Sqrt(($X - $px) * ($X - $px) + ($Y - $py) * ($Y - $py))
    if ($dist -lt $bestD) { $bestD = $dist; $best = $i }
  }
  $best
}
function Move-FanPoint([int]$Idx, [double]$X, [double]$Y) {
  $cnt = $script:FanTemps.Count; $last = $cnt - 1
  if ($Idx -lt 0 -or $Idx -gt $last) { return }
  if ([double]::IsNaN($X) -or [double]::IsNaN($Y) -or [double]::IsInfinity($X) -or [double]::IsInfinity($Y)) { return }   # v1.7.2: no [int] cast of NaN
  $m = Get-FanPlotMetrics
  $tc = [int][Math]::Round($m.tMin + (($X - $m.ml) / $m.pw) * ($m.tMax - $m.tMin))
  $dp = [int][Math]::Round((1.0 - (($Y - $m.mt) / $m.ph)) * 100.0)
  $tLo = if ($Idx -eq 0) { 35 } else { $script:FanTemps[$Idx - 1] + 1 }
  $tHi = if ($Idx -eq $last) { 95 } else { $script:FanTemps[$Idx + 1] - 1 }
  $script:FanTemps[$Idx] = [Math]::Max($tLo, [Math]::Min($tHi, $tc))
  if ($Idx -eq $last) { $script:FanDuties[$last] = 100 }
  else {
    $dp = [Math]::Max(10, [Math]::Min(100, $dp))
    $script:FanDuties[$Idx] = $dp
    for ($k = $Idx + 1; $k -lt $cnt; $k++) { if ($script:FanDuties[$k] -lt $dp) { $script:FanDuties[$k] = $dp } }
    for ($k = $Idx - 1; $k -ge 0; $k--) { if ($script:FanDuties[$k] -gt $dp) { $script:FanDuties[$k] = $dp } }
    $script:FanDuties[$last] = 100
  }
  $script:FanPreset = 3; $script:FanDirty = $true
  Save-ActiveCustomPointsToProfile
  Update-PowerFanButtons; Draw-FanCurve
  Set-PwrStatus ''
}
function Add-FanPointAt([double]$X, [double]$Y) {
  if ([double]::IsNaN($X) -or [double]::IsNaN($Y) -or [double]::IsInfinity($X) -or [double]::IsInfinity($Y)) { return -1 }   # v1.7.2
  $cnt = $script:FanTemps.Count
  if ($cnt -ge 8) { Set-PwrStatus (L 'Maximum 8 points reached - right-click any point to remove one first.'); return -1 }
  $m = Get-FanPlotMetrics
  if ($X -lt $m.ml -or $X -gt ($m.ml + $m.pw) -or $Y -lt $m.mt -or $Y -gt ($m.mt + $m.ph)) { return -1 }
  $tc = [int][Math]::Max(35, [Math]::Min(94, [Math]::Round($m.tMin + (($X - $m.ml) / $m.pw) * ($m.tMax - $m.tMin))))
  $dp = [int][Math]::Max(10, [Math]::Min(100, [Math]::Round((1.0 - (($Y - $m.mt) / $m.ph)) * 100.0)))
  # Avoid exact duplicate temperature
  if ($script:FanTemps.Contains($tc)) {
    if (-not $script:FanTemps.Contains($tc + 1) -and ($tc + 1) -lt $script:FanTemps[$cnt - 1]) { $tc++ }
    elseif (-not $script:FanTemps.Contains($tc - 1) -and ($tc - 1) -ge 35) { $tc-- }
    else { return -1 }
  }
  $ins = 0; while ($ins -lt ($cnt - 1) -and $script:FanTemps[$ins] -lt $tc) { $ins++ }
  $script:FanTemps.Insert($ins, $tc); $script:FanDuties.Insert($ins, $dp)
  $cnt = $script:FanTemps.Count
  for ($k = $ins + 1; $k -lt $cnt; $k++) { if ($script:FanDuties[$k] -lt $dp) { $script:FanDuties[$k] = $dp } }
  for ($k = $ins - 1; $k -ge 0; $k--) { if ($script:FanDuties[$k] -gt $dp) { $script:FanDuties[$k] = $dp } }
  $script:FanDuties[$cnt - 1] = 100
  $script:FanPreset = 3; $script:FanDirty = $true
  Save-ActiveCustomPointsToProfile
  Update-PowerFanButtons; Draw-FanCurve
  Set-PwrStatus ''
  $ins
}
function Remove-FanPointAt([int]$Idx) {
  $cnt = $script:FanTemps.Count
  if ($cnt -le 2) { Set-PwrStatus (L 'At least 2 points are required.'); return }
  if ($Idx -lt 0 -or $Idx -ge ($cnt - 1)) { Set-PwrStatus (L 'The 100 % thermal safety point cannot be removed.'); return }
  $script:FanTemps.RemoveAt($Idx); $script:FanDuties.RemoveAt($Idx)
  $script:FanHoverIdx = -1; $script:FanPreset = 3; $script:FanDirty = -not (Test-FanMatchesApplied)
  Save-ActiveCustomPointsToProfile
  Update-PowerFanButtons; Draw-FanCurve
  Set-PwrStatus ''
}
function Export-FanCurve8([int[]]$Temps = $null, [int[]]$Duties = $null) {
  # Resample 2..8 user points cleanly to the 8 monotonic points ps5pwr.sys expects (40..95 C, 10..100%)
  $tSrc = if ($Temps -and $Temps.Count -ge 2) { $Temps } else { @($script:FanTemps.ToArray()) }
  $dSrc = if ($Duties -and $Duties.Count -ge 2) { $Duties } else { @($script:FanDuties.ToArray()) }
  $cnt = [Math]::Min($tSrc.Count, $dSrc.Count)
  $tOut = New-Object int[] 8; $dOut = New-Object int[] 8
  if ($cnt -eq 8) {
    for ($i = 0; $i -lt 8; $i++) { $tOut[$i] = [Math]::Max(40, [Math]::Min(95, $tSrc[$i])); $dOut[$i] = $dSrc[$i] }
  } else {
    $t0 = [double]$tSrc[0]; $tN = [double]$tSrc[$cnt - 1]
    for ($i = 0; $i -lt 8; $i++) {
      $tc = if ($i -eq 0) { $t0 } elseif ($i -eq 7) { $tN } else { $t0 + ($tN - $t0) * ($i / 7.0) }
      $j = 0; while ($j -lt ($cnt - 2) -and $tSrc[$j + 1] -lt $tc) { $j++ }
      $xa = [double]$tSrc[$j]; $xb = [double]$tSrc[$j + 1]
      $ya = [double]$dSrc[$j]; $yb = [double]$dSrc[$j + 1]
      $f = if ($xb -gt $xa) { [Math]::Max(0.0, [Math]::Min(1.0, ($tc - $xa) / ($xb - $xa))) } else { 0.0 }
      $tOut[$i] = [int][Math]::Max(40, [Math]::Min(95, [Math]::Round($tc)))
      $dOut[$i] = [int][Math]::Max(10, [Math]::Min(100, [Math]::Round($ya + $f * ($yb - $ya))))
    }
  }
  $dOut[7] = 100
  @($tOut + $dOut)
}
function Load-PowerFanState {
  $pwrKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
  $script:FanProfiles.Clear()
  $script:ActiveFanProfileId = 'default'
  $script:LastCustomProfileId = ''
  $regCustomT = $null; $regCustomD = $null
  try {
    $fp = (Get-ItemProperty -Path $pwrKey -Name 'FanPreset' -EA SilentlyContinue).FanPreset
    $script:FanPreset = if ($null -ne $fp -and [int]$fp -eq 3) { 3 } else { 0 }
    $bin = (Get-ItemProperty -Path $pwrKey -Name 'FanCustomCurve' -EA SilentlyContinue).FanCustomCurve
    if ($bin -and $bin.Length -eq 16) {
      $regCustomT = @(0..7 | ForEach-Object { [int]$bin[$_] })
      $regCustomD = @(8..15 | ForEach-Object { [int]$bin[$_] })
    }
  } catch { }
  $stCustomT = $null; $stCustomD = $null
  try {
    $stFile = "$DashData\power-state.json"
    if (Test-Path -LiteralPath $stFile) {
      $st = Get-Content -LiteralPath $stFile -Raw | ConvertFrom-Json
      if ($st.powerPreset -in 'efficiency','standard','oc') { $script:PwrPreset = $(if ([string]$st.powerPreset -eq 'efficiency') { 'efficiency' } else { 'oc' }) }
      if ($st.fanProfiles) {
        foreach ($pr in @($st.fanProfiles)) {
          if ($script:FanProfiles.Count -ge $script:MaxFanProfiles) { break }
          if (-not $pr -or -not $pr.id -or -not $pr.temps -or -not $pr.duties) { continue }
          $pid0 = ([string]$pr.id).Trim(); if (-not $pid0 -or $pid0 -eq 'default') { continue }
          $pnm = ([string]$pr.name).Trim(); if (-not $pnm) { $pnm = LF 'Profile {0}' @($script:FanProfiles.Count + 1) }
          if ($pnm.Length -gt 20) { $pnm = $pnm.Substring(0, 20).Trim() }
          $pt = @($pr.temps | ForEach-Object { [int]$_ }); $pd = @($pr.duties | ForEach-Object { [int]$_ })
          if ($pt.Count -ge 2 -and $pd.Count -ge 2) {
            [void]$script:FanProfiles.Add(@{ id = $pid0; name = $pnm; temps = $pt; duties = $pd })
          }
        }
      }
      if ($st.activeFanProfileId -and [string]$st.activeFanProfileId -ne 'default') {
        $script:LastCustomProfileId = [string]$st.activeFanProfileId
      }
      if ($st.customTemps -and $st.customDuties -and @($st.customTemps).Count -ge 2) {
        $stCustomT = @($st.customTemps | ForEach-Object { [int]$_ })
        $stCustomD = @($st.customDuties | ForEach-Object { [int]$_ })
      }
    } else {
      $tmLog = 'C:\ps5-work\thermal-manager.jsonl'
      if (Test-Path -LiteralPath $tmLog) {
        $pl = Select-String -Path $tmLog -Pattern '"event":"preset"' | Select-Object -Last 1
        if ($pl -and $pl.Line -match '"preset":"(efficiency|standard|oc)"') { $script:PwrPreset = $(if ($Matches[1] -eq 'efficiency') { 'efficiency' } else { 'oc' }) }
      }
    }
  } catch { }
  if ($script:FanProfiles.Count -eq 0 -and ($script:FanPreset -eq 3 -or ($stCustomT -and $stCustomD) -or ($regCustomT -and $regCustomD))) {
    $migT = if ($stCustomT) { $stCustomT } elseif ($regCustomT) { $regCustomT } else { $script:FanCurvePresets[0].t }
    $migD = if ($stCustomD) { $stCustomD } elseif ($regCustomD) { $regCustomD } else { $script:FanCurvePresets[0].d }
    $mp = @{ id = 'prof-1'; name = (LF 'Custom {0}' @(1)); temps = $migT; duties = $migD }
    [void]$script:FanProfiles.Add($mp)
    $script:LastCustomProfileId = $mp.id
  }
  if ($script:FanPreset -eq 3) {
    $hit = $null
    if ($script:LastCustomProfileId) { foreach ($p in $script:FanProfiles) { if ($p.id -eq $script:LastCustomProfileId) { $hit = $p; break } } }
    if (-not $hit -and $script:FanProfiles.Count -gt 0) { $hit = $script:FanProfiles[0] }
    if ($hit) {
      $script:ActiveFanProfileId = $hit.id; $script:LastCustomProfileId = $hit.id
      Set-FanPoints $hit.temps $hit.duties
    } elseif ($stCustomT -and $stCustomD) {
      Set-FanPoints $stCustomT $stCustomD
    } elseif ($regCustomT -and $regCustomD) {
      Set-FanPoints $regCustomT $regCustomD
    } else {
      Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d
    }
  } else {
    $script:ActiveFanProfileId = 'default'
    Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d
  }
  $script:FanAppliedPreset = $script:FanPreset
  $script:FanAppliedProfileId = [string]$script:ActiveFanProfileId
  $script:FanAppliedTemps = @($script:FanTemps.ToArray())
  $script:FanAppliedDuties = @($script:FanDuties.ToArray())
  $script:FanDirty = $false
  try {   # v1.7.3: console light as the driver keeps it (Led\Color / Brightness, v1.8: Mix), else the default ice blue 50 %
    $lc = (Get-ItemProperty -Path "$pwrKey\Led" -Name 'Color' -EA SilentlyContinue).Color; $lb = (Get-ItemProperty -Path "$pwrKey\Led" -Name 'Brightness' -EA SilentlyContinue).Brightness
    $lm = (Get-ItemProperty -Path "$pwrKey\Led" -Name 'Mix' -EA SilentlyContinue).Mix
    if ($null -ne $lc -and [int]$lc -ge 0 -and [int]$lc -le 4) { $script:LedColor = @('blue', 'white', 'amber', 'ice', 'mix')[[int]$lc] }
    if ($null -ne $lb) { $script:LedLevel = [Math]::Max(0, [Math]::Min(100, [int]$lb)) }
    if ($null -ne $lm) { $m = @(([int]$lm -band 0xff), (([int]$lm -shr 8) -band 0xff), (([int]$lm -shr 16) -band 0xff)); if (($m | Measure-Object -Maximum).Maximum -le 100) { $script:LedMix = $m } }
    # v1.8.3: Purple is a fixed mix (colour 4 for driver and firmware); the own mix is kept in MixCustom (only the Dashboard reads it)
    if ($script:LedColor -eq 'mix' -and $null -ne $lm -and [int]$lm -eq $LedPurpleVal) { $script:LedColor = 'purple' }
    $lcm = (Get-ItemProperty -Path "$pwrKey\Led" -Name 'MixCustom' -EA SilentlyContinue).MixCustom
    if ($null -ne $lcm) { $m = @(([int]$lcm -band 0xff), (([int]$lcm -shr 8) -band 0xff), (([int]$lcm -shr 16) -band 0xff)); if (($m | Measure-Object -Maximum).Maximum -le 100) { $script:LedMix = $m } }
    elseif ($script:LedColor -eq 'purple') { $script:LedMix = @(100, 100, 0) }
  } catch { }
  $script:LedLoading = $true; $u.LedSlider.Value = $script:LedLevel; $script:LedLoading = $false; Update-LedKnob; Update-LedUi
  Update-PowerFanButtons; Draw-FanCurve
}
# v1.7.3 (live, without Apply, saved permanently): the console light is written straight to
# ps5pwr Parameters\Led (ps5pwr 1.23 creates it writable for users and applies a change at once); a running slider writes
# at most every 40 ms and its last value always. Without that key (older driver) the SYSTEM task "PSWloader Power" sets it.
$script:LedColor = 'ice'; $script:LedLevel = 50; $script:LedLoading = $false; $script:LedLastWrite = [datetime]::MinValue   # v1.8: default ice blue 50 %, as ps5pwr/firmware
$script:LedMix = @(100, 100, 0)   # v1.8: own mix blue/white/amber in % (Led\Mix = blue | white << 8 | amber << 16)
$LedPurpleMix = @(26, 15, 100); $LedPurpleVal = 26 -bor (15 -shl 8) -bor (100 -shl 16)   # v1.8.3: preset Purple = a fixed mix
$LedKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters\Led'
# v1.8.2: the colour sphere is a colour wheel (make-led-sphere.py v1.1 draws it with the same formula): the angle is the hue -
# blue at the top, orange bottom right, white bottom left, half way between two poles both at 100 % (e.g. ice blue); towards the
# centre the third channel comes in, (1 - r)^2 (centre = all three). Colour shown = what the LEDs look like together: blue +
# orange is purple/pink (PS5 Linux presets "purple", "pink_violet", "salmon_pink"), perceived strength = share^0.6 * gain.
$LedSphereR = 90.0
$LedOrder = @(0, 2, 1)   # channel at -90, 30, 150 degrees: blue, orange, white
function Get-LedMixAt([double]$x, [double]$y) {
  $r = [Math]::Min(1.0, [Math]::Sqrt($x * $x + $y * $y) / $LedSphereR)
  $a = ([Math]::Atan2($y, $x) * 180.0 / [Math]::PI + 90.0 + 360.0) % 360.0
  $seg = [int][Math]::Floor($a / 120.0) % 3; $tt = ($a - 120.0 * $seg) / 120.0
  $rim = @(0.0, 0.0, 0.0)
  $rim[$LedOrder[$seg]] = [Math]::Min(1.0, 2.0 * (1.0 - $tt)); $rim[$LedOrder[($seg + 1) % 3]] = [Math]::Min(1.0, 2.0 * $tt)
  $c = (1.0 - $r) * (1.0 - $r)
  @($rim | ForEach-Object { [int][Math]::Round(100.0 * ($_ + (1.0 - $_) * $c)) }) }
function Get-LedMixPoint($m) {   # inverse: the point of a mix
  $mx = [double][Math]::Max($m[0], [Math]::Max($m[1], $m[2])); if ($mx -le 0) { return @(0.0, 0.0) }
  $f = @($m | ForEach-Object { [double]$_ / $mx }); $c = [Math]::Min($f[0], [Math]::Min($f[1], $f[2]))
  if ($c -ge 0.999) { return @(0.0, 0.0) }
  $r = 1.0 - [Math]::Sqrt($c); $rim = @($f | ForEach-Object { ($_ - $c) / (1.0 - $c) })
  $z = 0; for ($i = 1; $i -lt 3; $i++) { if ($rim[$i] -lt $rim[$z]) { $z = $i } }
  $k = ([array]::IndexOf($LedOrder, $z) + 1) % 3; $mA = $rim[$LedOrder[$k]]; $mB = $rim[$LedOrder[($k + 1) % 3]]
  $tt = if ($mA -ge $mB) { $mB / 2.0 } else { 1.0 - $mA / 2.0 }
  $th = (120.0 * $k + 120.0 * $tt - 90.0) * [Math]::PI / 180.0
  @(($r * $LedSphereR * [Math]::Cos($th)), ($r * $LedSphereR * [Math]::Sin($th))) }
function Get-LedMixHex($m) {     # what the three LEDs look like together, brightest channel = 255 (as the sphere)
  $c = @(0.0, 0.0, 0.0); $led = @(@(40, 90, 255), @(255, 248, 240), @(255, 80, 0)); $gain = @(1.0, 0.7, 0.6)
  for ($i = 0; $i -lt 3; $i++) { $s = [Math]::Pow([Math]::Max(0.0, [double]$m[$i] / 100.0), 0.6) * $gain[$i]; for ($k = 0; $k -lt 3; $k++) { $c[$k] += $s * $led[$i][$k] } }
  $mx = [Math]::Max($c[0], [Math]::Max($c[1], $c[2])); if ($mx -le 0) { return '#2A2A2A' }
  '#{0:X2}{1:X2}{2:X2}' -f [int](255 * $c[0] / $mx), [int](255 * $c[1] / $mx), [int](255 * $c[2] / $mx) }
function Update-LedKnob {
  $pt = Get-LedMixPoint $script:LedMix
  [System.Windows.Controls.Canvas]::SetLeft($u.LedKnob, $LedSphereR + $pt[0] - 8); [System.Windows.Controls.Canvas]::SetTop($u.LedKnob, $LedSphereR + $pt[1] - 8)
  $u.LedKnob.Fill = (Br (Get-LedMixHex $script:LedMix))
  $u.LedMixB.Text = '{0} %' -f $script:LedMix[0]; $u.LedMixW.Text = '{0} %' -f $script:LedMix[1]; $u.LedMixA.Text = '{0} %' -f $script:LedMix[2] }
function Update-LedUi {
  $u.LedMixRing.Visibility = $(if ($script:LedColor -eq 'mix') { 'Visible' } else { 'Collapsed' })   # v1.8.4: the sphere icon is not a preset button
  $u.LedName.Text = (L (@{ blue = 'Blue'; white = 'White'; amber = 'Amber'; ice = 'Ice blue'; purple = 'Purple'; mix = 'Own mix' }[$script:LedColor]))
  $u.LedPct.Text = $(if ($script:LedLevel -le 0) { L 'Off' } else { '{0} %' -f [int]$script:LedLevel })
  foreach ($k in @(@('blue', $u.LedBlue), @('white', $u.LedWhite), @('amber', $u.LedAmber), @('ice', $u.LedIce), @('purple', $u.LedPurple))) { $k[1].Style = $root.Resources[$(if ($script:LedColor -eq $k[0]) { 'Primary' } else { 'Btn' })] }
}
function Write-Led {
  $ci = @{ blue = 0; white = 1; amber = 2; ice = 3; mix = 4; purple = 4 }[$script:LedColor]
  try {   # .NET with exactly "set value" (users have only that on the key; Set-ItemProperty asks for more and was refused)
    if (-not $script:LedRk) { $script:LedRk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters\Led', [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]'SetValue, QueryValues') }
    if (-not $script:LedRk) { return $false }
    $own = [int]($script:LedMix[0] -bor ($script:LedMix[1] -shl 8) -bor ($script:LedMix[2] -shl 16))
    if ($script:LedColor -eq 'purple') { $script:LedRk.SetValue('Mix', [int]$LedPurpleVal, [Microsoft.Win32.RegistryValueKind]::DWord) }   # v1.8.3: preset
    elseif ($ci -eq 4) { $script:LedRk.SetValue('Mix', $own, [Microsoft.Win32.RegistryValueKind]::DWord); $script:LedRk.SetValue('MixCustom', $own, [Microsoft.Win32.RegistryValueKind]::DWord) }   # v1.8: before Color - the driver reads both on the change
    $script:LedRk.SetValue('Color', [int]$ci, [Microsoft.Win32.RegistryValueKind]::DWord)
    $script:LedRk.SetValue('Brightness', [int]$script:LedLevel, [Microsoft.Win32.RegistryValueKind]::DWord)
    $script:LedLastWrite = Get-Date
    $cTxt = if ($script:LedColor -eq 'purple') { L 'Purple' } elseif ($ci -eq 4) { LF 'Mix (blue {0} %, white {1} %, amber {2} %)' @($script:LedMix[0], $script:LedMix[1], $script:LedMix[2]) } else { L (@{ blue = 'Blue'; white = 'White'; amber = 'Amber'; ice = 'Ice blue' }[$script:LedColor]) }
    $lTxt = if ($script:LedLevel -le 0) { L 'off' } else { "$([int]$script:LedLevel) %" }
    Set-PwrStatus (LF 'Console light: {0}, {1} - saved.' @($cTxt, $lTxt))
    return $true
  } catch { try { $script:LedRk.Close() } catch { }; $script:LedRk = $null; return $false }
}
$script:LedTimer = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Normal); $script:LedTimer.Interval = [TimeSpan]::FromMilliseconds(45)
$script:LedTimer.Add_Tick({ $script:LedTimer.Stop(); if (-not (Write-Led)) { Apply-Led } })   # the last value of a fast slider move
function Apply-Led {   # fallback: older ps5pwr without the user-writable key - one SYSTEM task run
  if ((Get-ScheduledTask -TaskName 'PSWloader Power' -ErrorAction SilentlyContinue).State -eq 'Running') { $script:LedTimer.Interval = [TimeSpan]::FromMilliseconds(600); $script:LedTimer.Start(); return }
  $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"
  try { if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force $reqDir | Out-Null }
        $lcN = if ($script:LedColor -eq 'purple') { 'mix' } else { $script:LedColor }; $lmN = if ($script:LedColor -eq 'purple') { $LedPurpleMix } else { $script:LedMix }   # v1.8.3
        Set-Content -LiteralPath $reqFile -Value (([ordered]@{ ledColor = $lcN; ledBrightness = [int]$script:LedLevel; ledMix = @($lmN); ledOnly = $true }) | ConvertTo-Json -Compress) -Encoding UTF8 } catch { return }
  if (Start-UserTask 'PSWloader Power') {
    $cTxt = L ((Get-Culture).TextInfo.ToTitleCase($script:LedColor))
    Set-PwrStatus (LF 'Console light: {0}, {1} - saved.' @($cTxt, "$([int]$script:LedLevel) %"))
  }
}
function Request-Led {   # real time: write now unless the last write was under 40 ms ago - then the timer writes the last value
  if (((Get-Date) - $script:LedLastWrite).TotalMilliseconds -ge 40 -and (Write-Led)) { return }
  $script:LedTimer.Interval = [TimeSpan]::FromMilliseconds(45); $script:LedTimer.Stop(); $script:LedTimer.Start()
}
# the slider follows the mouse while the left button is held - anywhere on the screen, back and forth as often as needed.
# A 16 ms timer reads the real cursor position and button state, so it depends on no WPF mouse capture
# (the capture version stopped after the first change on the console).
function Set-LedFromScreen {
  try {
    $cp = [System.Windows.Forms.Cursor]::Position
    $pt = $u.LedSlider.PointFromScreen([System.Windows.Point]::new($cp.X, $cp.Y))
    $w = [Math]::Max(1, $u.LedSlider.ActualWidth - 16)
    $v = [Math]::Round([Math]::Max(0, [Math]::Min(100, 100 * ($pt.X - 8) / $w)))
    if ($v -ne $u.LedSlider.Value) { $u.LedSlider.Value = $v }
  } catch { }
}
$script:LedDrag = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Input); $script:LedDrag.Interval = [TimeSpan]::FromMilliseconds(16)
$script:LedDrag.Add_Tick({
  if ([System.Windows.Forms.Control]::MouseButtons -band [System.Windows.Forms.MouseButtons]::Left) { Set-LedFromScreen }
  else { $script:LedDrag.Stop(); $script:LedTimer.Stop(); [void](Write-Led) } })   # released: the final value is written at once
# v1.8: the point on the sphere follows the mouse the same way (held button, polled cursor; outside the circle = its edge)
function Set-LedMixFromScreen {
  try {
    $cp = [System.Windows.Forms.Cursor]::Position
    $pt = $u.LedSphere.PointFromScreen([System.Windows.Point]::new($cp.X, $cp.Y))
    $x = $pt.X - $LedSphereR; $y = $pt.Y - $LedSphereR; $r = [Math]::Sqrt($x * $x + $y * $y); $max = $LedSphereR - 6
    if ($r -gt $max) { $x = $x * $max / $r; $y = $y * $max / $r }
    $m = Get-LedMixAt $x $y
    $pt2 = Get-LedMixPoint $m
    $changed = ($m[0] -ne $script:LedMix[0] -or $m[1] -ne $script:LedMix[1] -or $m[2] -ne $script:LedMix[2] -or $script:LedColor -ne 'mix')
    $script:LedMix = $m; $script:LedColor = 'mix'
    Update-LedKnob; [System.Windows.Controls.Canvas]::SetLeft($u.LedKnob, $LedSphereR + $x - 8); [System.Windows.Controls.Canvas]::SetTop($u.LedKnob, $LedSphereR + $y - 8)   # the knob stays under the mouse
    if ($changed) { Update-LedUi; Request-Led }
  } catch { }
}
$script:LedMixDrag = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Input); $script:LedMixDrag.Interval = [TimeSpan]::FromMilliseconds(16)
$script:LedMixDrag.Add_Tick({
  if ([System.Windows.Forms.Control]::MouseButtons -band [System.Windows.Forms.MouseButtons]::Left) { Set-LedMixFromScreen }
  else { $script:LedMixDrag.Stop(); $script:LedTimer.Stop(); [void](Write-Led) } })
$LedSpherePng = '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'   # make-led-sphere.py
$ledSphereImg = New-Object System.Windows.Media.Imaging.BitmapImage
$ledSphereImg.BeginInit(); $ledSphereImg.StreamSource = New-Object IO.MemoryStream (, [Convert]::FromBase64String($LedSpherePng)); $ledSphereImg.CacheOption = 'OnLoad'; $ledSphereImg.EndInit(); $ledSphereImg.Freeze()
$u.LedSphere.Fill = New-Object System.Windows.Media.ImageBrush $ledSphereImg
$u.LedMixIcon.Fill = New-Object System.Windows.Media.ImageBrush $ledSphereImg   # v1.8.4: the Mix button is the sphere itself
function Apply-PowerFan([switch]$PowerOnly) {
  if (-not $PowerOnly) { Save-ActiveCustomPointsToProfile }
  $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"
  try { if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force $reqDir | Out-Null } } catch { }
  $usePreset = if ($PowerOnly) { $script:FanAppliedPreset } else { $script:FanPreset }
  $useActId = if ($usePreset -eq 3 -and $(if ($PowerOnly) { $script:FanAppliedProfileId } else { $script:ActiveFanProfileId })) {
    [string]$(if ($PowerOnly) { $script:FanAppliedProfileId } else { $script:ActiveFanProfileId })
  } else { 'default' }
  $useT = if ($PowerOnly) { @($script:FanAppliedTemps) } else { @($script:FanTemps.ToArray()) }
  $useD = if ($PowerOnly) { @($script:FanAppliedDuties) } else { @($script:FanDuties.ToArray()) }
  $profsPayload = @($script:FanProfiles | ForEach-Object {
    [ordered]@{ id = [string]$_.id; name = [string]$_.name; temps = @($_.temps); duties = @($_.duties) }
  })
  $payload = [ordered]@{
    powerPreset        = $script:PwrPreset
    fanPreset          = $usePreset
    activeFanProfileId = $useActId
    fanProfiles        = $profsPayload
    customCurve        = @(Export-FanCurve8 $useT $useD)
    customTemps        = $useT
    customDuties       = $useD
  }
  try { Set-Content -LiteralPath $reqFile -Value ($payload | ConvertTo-Json -Depth 5 -Compress) -Encoding UTF8 }
  catch { Set-PwrStatus (LF 'Could not write request: {0}' @($_.Exception.Message)); return }
  $appliedOk = $false
  if (Start-UserTask 'PSWloader Power') {
    $appliedOk = $true
  } else {
    $helper = @("$PSScriptRoot\PSWPowerApply.ps1", "$env:ProgramFiles\PSWloader\PSWPowerApply.ps1") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($helper) {
      try {
        Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$helper`" -RequestFile `"$reqFile`""
        $appliedOk = $true
      } catch { Set-PwrStatus (L 'Cancelled or administrator rights required.') }
    } else { Set-PwrStatus (L 'PSWloader Power task missing - run the PSWloader updater once.') }
  }
  if ($appliedOk -and -not $PowerOnly) {
    $script:FanAppliedPreset = $script:FanPreset
    $script:FanAppliedProfileId = [string]$script:ActiveFanProfileId
    $script:FanAppliedTemps = @($script:FanTemps.ToArray())
    $script:FanAppliedDuties = @($script:FanDuties.ToArray())
    $script:FanDirty = $false
    Update-FanApplyButton
    Set-PwrStatus ''
  } elseif ($appliedOk) {
    Set-PwrStatus ''
  }
}
$u.FanCanvas.Add_SizeChanged({ if ($u.PagePower.Visibility -eq 'Visible') { Draw-FanCurve } })
$u.FanCanvas.Add_MouseLeftButtonDown({
  if ($script:FanPreset -ne 3) { $u.FanCanvas.Cursor = [System.Windows.Input.Cursors]::Arrow; return }
  $_.Handled = $true
  $pos = $_.GetPosition($u.FanCanvas)
  $idx = Find-NearestFanPoint $pos.X $pos.Y
  if ($idx -lt 0) { $idx = Add-FanPointAt $pos.X $pos.Y }
  if ($idx -ge 0) {
    $script:FanDragIdx = $idx
    [void]$u.FanCanvas.CaptureMouse()
    Draw-FanCurve
  }
})
$u.FanCanvas.Add_MouseRightButtonDown({
  if ($script:FanPreset -ne 3) { $u.FanCanvas.Cursor = [System.Windows.Input.Cursors]::Arrow; return }
  $_.Handled = $true
  $pos = $_.GetPosition($u.FanCanvas)
  $idx = Find-NearestFanPoint $pos.X $pos.Y
  if ($idx -ge 0) { Remove-FanPointAt $idx }
})
$u.FanCanvas.Add_MouseMove({
  if ($script:FanPreset -ne 3) {
    $u.FanCanvas.Cursor = [System.Windows.Input.Cursors]::Arrow
    if ($script:FanHoverIdx -ge 0 -or $script:FanDragIdx -ge 0) {
      $script:FanHoverIdx = -1; $script:FanDragIdx = -1; Draw-FanCurve
    }
    return
  }
  $pos = $_.GetPosition($u.FanCanvas)
  if ($script:FanDragIdx -ge 0) {
    $_.Handled = $true
    Move-FanPoint $script:FanDragIdx $pos.X $pos.Y
  } else {
    $h = Find-NearestFanPoint $pos.X $pos.Y
    if ($h -ne $script:FanHoverIdx) {
      $script:FanHoverIdx = $h
      $u.FanCanvas.Cursor = if ($h -ge 0) { [System.Windows.Input.Cursors]::Hand } else { [System.Windows.Input.Cursors]::Cross }
      Draw-FanCurve
    }
  }
})
$u.FanCanvas.Add_MouseLeftButtonUp({
  if ($script:FanDragIdx -ge 0) {
    $_.Handled = $true
    $script:FanDragIdx = -1
    $u.FanCanvas.ReleaseMouseCapture()
    $script:FanDirty = ($script:FanPreset -eq 3 -and -not (Test-FanMatchesApplied))
    Update-FanApplyButton
    Draw-FanCurve
  }
})
$u.FanCanvas.Add_MouseLeave({
  if ($script:FanDragIdx -lt 0 -and $script:FanHoverIdx -ge 0) {
    $script:FanHoverIdx = -1; Draw-FanCurve
  }
})
$u.PwrEff.Add_MouseLeftButtonDown({ $_.Handled = $true
  if ($script:PwrPreset -ne 'efficiency' -and $u.CuUnlock.IsChecked) { Open-CuEffPage; return }   # v1.9.2: 40 units on -> restart page
  $script:PwrPreset = 'efficiency'; if ($script:FanPreset -ne 3) { $script:FanPreset = 0; Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d }; Update-PowerFanButtons; Draw-FanCurve; Apply-PowerFan -PowerOnly })
$u.PwrOc.Add_MouseLeftButtonDown({ $_.Handled = $true; $script:PwrPreset = 'oc'; if ($script:FanPreset -ne 3) { $script:FanPreset = 0; Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d }; Update-PowerFanButtons; Draw-FanCurve; Apply-PowerFan -PowerOnly })
$u.FanDefault.Add_Click({
  Save-ActiveCustomPointsToProfile
  $script:FanPreset = 0; $script:ActiveFanProfileId = 'default'
  $script:FanHoverIdx = -1; $script:FanDragIdx = -1; $script:FanDirty = $false
  Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d
  Update-PowerFanButtons; Draw-FanCurve; Apply-PowerFan
})
$u.FanCustom.Add_Click({
  $script:FanPreset = 3
  $ap = Ensure-ActiveCustomProfile
  $script:FanHoverIdx = -1; $script:FanDragIdx = -1
  Set-FanPoints $ap.temps $ap.duties
  $script:FanDirty = -not (Test-FanMatchesApplied)
  Update-PowerFanButtons; Draw-FanCurve; Set-PwrStatus ''
})
$u.FanProfAdd.Add_Click({ Open-FanProfileModal 'new' })
$u.FanProfRename.Add_Click({ Open-FanProfileModal 'rename' })
$u.FanProfDelete.Add_Click({ Remove-ActiveFanProfile })
$u.FanApply.Add_Click({ if ($script:FanPreset -eq 3) { Apply-PowerFan } })
$u.FanReset.Add_Click({
  if ($script:FanPreset -ne 3) { return }
  $ap = Ensure-ActiveCustomProfile
  $script:FanHoverIdx = -1; $script:FanDragIdx = -1
  Set-FanPoints $script:FanCurvePresets[0].t $script:FanCurvePresets[0].d
  Save-ActiveCustomPointsToProfile
  $script:FanDirty = -not (Test-FanMatchesApplied)
  Update-PowerFanButtons; Draw-FanCurve; Set-PwrStatus ''
})
$u.LedBlue.Add_Click({ $script:LedColor = 'blue'; Update-LedUi; Request-Led })
$u.LedWhite.Add_Click({ $script:LedColor = 'white'; Update-LedUi; Request-Led })
$u.LedAmber.Add_Click({ $script:LedColor = 'amber'; Update-LedUi; Request-Led })
$u.LedIce.Add_Click({ $script:LedColor = 'ice'; Update-LedUi; Request-Led })
$u.LedPurple.Add_Click({ $script:LedColor = 'purple'; Update-LedUi; Request-Led })   # v1.8.3
$u.LedMix.Add_Click({ $script:LedColor = 'mix'; Update-LedKnob; Update-LedUi; Request-Led; $u.LedMixPop.IsOpen = $true })   # v1.8: the own mix at once, the sphere to change it
$u.LedSphere.Add_PreviewMouseLeftButtonDown({ $_.Handled = $true; Set-LedMixFromScreen; $script:LedMixDrag.Start() })
$u.LedSlider.Add_ValueChanged({ $script:LedLevel = [int][Math]::Round($u.LedSlider.Value); Update-LedUi; if (-not $script:LedLoading) { Request-Led } })
$u.LedSlider.Add_PreviewMouseLeftButtonDown({ $_.Handled = $true; Set-LedFromScreen; $script:LedDrag.Start() })   # no window drag, no thumb drag - the timer follows the mouse
Load-PowerFanState

$u.NavOverview.Add_Checked({ Show-Page 'Overview' }); $u.NavPower.Add_Checked({ Show-Page 'Power' }); $u.NavGraphics.Add_Checked({ Show-Page 'Graphics' }); $u.NavController.Add_Checked({ Show-Page 'Controller' }); $u.NavHealth.Add_Checked({ Show-Page 'Health' })
$u.NavTools.Add_Checked({ Show-Page 'Tools' }); $u.NavUpdates.Add_Checked({ Show-Page 'Updates' })

# ---------------------------------------------------------------- controller page (DualSense RGB Spectrum, RGB Flow & Desktop Control)
$script:CtrlRegPath = 'HKCU:\Software\PSWloader\Controller'
$script:CtrlStatusPath = 'HKCU:\Software\PSWloader\Controller\Status'
$script:CtrlMode = 0        # 0=Default (Console LED sync), 1=Static, 2=RGB Flow
$script:CtrlRgb = 0x32C3FF  # 0xRRGGBB
$script:CtrlBright = 100
$script:CtrlSpeed = 40
$script:CtrlDesktop = $true
$script:CtrlSens = 100
$script:CtrlLoading = $false
$script:CtrlWheelR = 78.0

function Convert-HsvToRgb([double]$hDeg, [double]$s, [double]$v) {
  $h = (($hDeg % 360.0) + 360.0) % 360.0
  $c = $v * $s; $x = $c * (1.0 - [Math]::Abs((($h / 60.0) % 2.0) - 1.0)); $m = $v - $c
  $r = 0.0; $g = 0.0; $b = 0.0
  if ($h -lt 60) { $r = $c; $g = $x } elseif ($h -lt 120) { $r = $x; $g = $c } elseif ($h -lt 180) { $g = $c; $b = $x }
  elseif ($h -lt 240) { $g = $x; $b = $c } elseif ($h -lt 300) { $r = $x; $b = $c } else { $r = $c; $b = $x }
  @([int][Math]::Round([Math]::Max(0, [Math]::Min(255, ($r + $m) * 255))),
    [int][Math]::Round([Math]::Max(0, [Math]::Min(255, ($g + $m) * 255))),
    [int][Math]::Round([Math]::Max(0, [Math]::Min(255, ($b + $m) * 255))))
}
function Convert-RgbToHsv([int]$r, [int]$g, [int]$b) {
  $rf = $r / 255.0; $gf = $g / 255.0; $bf = $b / 255.0
  $mx = [Math]::Max($rf, [Math]::Max($gf, $bf)); $mn = [Math]::Min($rf, [Math]::Min($gf, $bf)); $d = $mx - $mn
  $h = 0.0
  if ($d -gt 0.0001) {
    if ($mx -eq $rf) { $h = 60.0 * ((($gf - $bf) / $d) % 6.0) }
    elseif ($mx -eq $gf) { $h = 60.0 * ((($bf - $rf) / $d) + 2.0) }
    else { $h = 60.0 * ((($rf - $gf) / $d) + 4.0) }
  }
  if ($h -lt 0) { $h += 360.0 }
  $s = if ($mx -le 0.0001) { 0.0 } else { $d / $mx }
  @($h, $s, $mx)
}
# Generate full 360-degree HSV RGB spectrum wheel cleanly via WPF WriteableBitmap
try {
  $sz = 156; $rad = $sz / 2.0
  $wb = New-Object System.Windows.Media.Imaging.WriteableBitmap($sz, $sz, 96, 96, [System.Windows.Media.PixelFormats]::Bgra32, $null)
  $px = New-Object byte[] ($sz * $sz * 4)
  for ($y = 0; $y -lt $sz; $y++) {
    $dy = $y - $rad + 0.5
    for ($x = 0; $x -lt $sz; $x++) {
      $dx = $x - $rad + 0.5
      $dist = [Math]::Sqrt($dx * $dx + $dy * $dy) / $rad
      $off = ($y * $sz + $x) * 4
      if ($dist -le 1.02) {
        $sat = [Math]::Min(1.0, $dist)
        $ang = ([Math]::Atan2($dy, $dx) * 180.0 / [Math]::PI + 360.0) % 360.0
        $c = $sat; $xx = $c * (1.0 - [Math]::Abs((($ang / 60.0) % 2.0) - 1.0)); $mm = 1.0 - $c
        $rr = 0.0; $gg = 0.0; $bb = 0.0
        if ($ang -lt 60) { $rr = $c; $gg = $xx } elseif ($ang -lt 120) { $rr = $xx; $gg = $c } elseif ($ang -lt 180) { $gg = $c; $bb = $xx }
        elseif ($ang -lt 240) { $gg = $xx; $bb = $c } elseif ($ang -lt 300) { $rr = $xx; $bb = $c } else { $rr = $c; $bb = $xx }
        $px[$off]     = [byte][Math]::Min(255, [int](($bb + $mm) * 255))
        $px[$off + 1] = [byte][Math]::Min(255, [int](($gg + $mm) * 255))
        $px[$off + 2] = [byte][Math]::Min(255, [int](($rr + $mm) * 255))
        $px[$off + 3] = 255
      }
    }
  }
  $wb.WritePixels([System.Windows.Int32Rect]::new(0, 0, $sz, $sz), $px, $sz * 4, 0)
  $wb.Freeze()
  if ($u.CtrlWheel) { $u.CtrlWheel.Fill = New-Object System.Windows.Media.ImageBrush $wb }
} catch { }

function Ensure-PswControllerRunning {
  try {
    $sid = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    $running = @(Get-Process -Name 'PSWController' -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sid }).Count -gt 0
    if (-not $running) {
      $exe = @((Join-Path $PSScriptRoot 'PSWController.exe'), "$env:ProgramFiles\PSWloader\PSWController.exe", "$Data\tools\dashboard\PSWController.exe") |
        Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
      if ($exe) { Start-Process -FilePath $exe -WindowStyle Hidden -ErrorAction SilentlyContinue }
    }
  } catch { }
}
function Save-ControllerConfig {
  try {
    if (-not (Test-Path -LiteralPath $script:CtrlRegPath)) { New-Item -Path $script:CtrlRegPath -Force | Out-Null }
    Set-ItemProperty -Path $script:CtrlRegPath -Name 'LedMode'        -Value ([int]$script:CtrlMode) -Type DWord -Force
    Set-ItemProperty -Path $script:CtrlRegPath -Name 'StaticColor'    -Value ([int]$script:CtrlRgb) -Type DWord -Force
    Set-ItemProperty -Path $script:CtrlRegPath -Name 'Brightness'     -Value ([int]$script:CtrlBright) -Type DWord -Force
    Set-ItemProperty -Path $script:CtrlRegPath -Name 'FlowSpeed'      -Value ([int]$script:CtrlSpeed) -Type DWord -Force
    Set-ItemProperty -Path $script:CtrlRegPath -Name 'DesktopControl' -Value $(if ($script:CtrlDesktop) { 1 } else { 0 }) -Type DWord -Force
    Set-ItemProperty -Path $script:CtrlRegPath -Name 'CursorSpeed'    -Value ([int]$script:CtrlSens) -Type DWord -Force
  } catch { }
  Ensure-PswControllerRunning
}
function Update-ControllerKnob {
  if (-not $u.CtrlWheelKnob) { return }
  $r = ($script:CtrlRgb -shr 16) -band 0xFF; $g = ($script:CtrlRgb -shr 8) -band 0xFF; $b = $script:CtrlRgb -band 0xFF
  $hsv = Convert-RgbToHsv $r $g $b
  $rad = $hsv[1] * ($script:CtrlWheelR - 7.0)
  $th = $hsv[0] * [Math]::PI / 180.0
  $kx = $script:CtrlWheelR + $rad * [Math]::Cos($th) - 7.0
  $ky = $script:CtrlWheelR + $rad * [Math]::Sin($th) - 7.0
  [System.Windows.Controls.Canvas]::SetLeft($u.CtrlWheelKnob, $kx)
  [System.Windows.Controls.Canvas]::SetTop($u.CtrlWheelKnob, $ky)
  $hex = '#{0:X2}{1:X2}{2:X2}' -f $r, $g, $b
  $u.CtrlWheelKnob.Fill = Br $hex
  if ($script:CtrlMode -eq 1) {
    $u.CtrlPreviewDot.Background = Br $hex
    $u.CtrlHexText.Text = $hex
  }
}
function Update-ControllerUi {
  if (-not $u.CtrlModeDefault) { return }
  $u.CtrlModeDefault.Style = $root.Resources[$(if ($script:CtrlMode -eq 0) { 'Primary' } else { 'Btn' })]
  $u.CtrlModeStatic.Style  = $root.Resources[$(if ($script:CtrlMode -eq 1) { 'Primary' } else { 'Btn' })]
  $u.CtrlModeFlow.Style    = $root.Resources[$(if ($script:CtrlMode -eq 2) { 'Primary' } else { 'Btn' })]
  $u.CtrlModeHint.Text = switch ($script:CtrlMode) {
    0 { L 'Synced live with the PS5 Console Light (Ice blue default).' }
    1 { L 'Pick any colour from the full RGB spectrum with live preview on the DualSense.' }
    2 { L 'Dynamic full-spectrum RGB Flow across all colours. Adjust flow speed below.' }
  }
  $u.CtrlBrightPct.Text = '{0} %' -f [int]$script:CtrlBright
  $u.CtrlSpeedPct.Text  = '{0} %' -f [int]$script:CtrlSpeed
  $u.CtrlSensPct.Text   = '{0} %' -f [int]$script:CtrlSens
  $u.CtrlSpeedRow.Opacity = if ($script:CtrlMode -eq 2) { 1.0 } else { 0.45 }
  $u.CtrlSpeedHint.Opacity = if ($script:CtrlMode -eq 2) { 1.0 } else { 0.45 }
  $u.CtrlWheel.Opacity = if ($script:CtrlMode -eq 1) { 1.0 } else { 0.72 }
  Update-ControllerKnob
}
function Load-ControllerUi {
  $script:CtrlLoading = $true
  try {
    $p = Get-ItemProperty -LiteralPath $script:CtrlRegPath -ErrorAction SilentlyContinue
    if ($p) {
      if ($null -ne $p.LedMode)        { $script:CtrlMode    = [Math]::Max(0, [Math]::Min(2, [int]$p.LedMode)) }
      if ($null -ne $p.StaticColor)    { $script:CtrlRgb     = ([int]$p.StaticColor) -band 0xFFFFFF }
      if ($null -ne $p.Brightness)     { $script:CtrlBright  = [Math]::Max(0, [Math]::Min(100, [int]$p.Brightness)) }
      if ($null -ne $p.FlowSpeed)      { $script:CtrlSpeed   = [Math]::Max(1, [Math]::Min(100, [int]$p.FlowSpeed)) }
      if ($null -ne $p.DesktopControl) { $script:CtrlDesktop = ([int]$p.DesktopControl -ne 0) }
      if ($null -ne $p.CursorSpeed)    { $script:CtrlSens    = [Math]::Max(20, [Math]::Min(200, [int]$p.CursorSpeed)) }
    }
  } catch { }
  if ($u.CtrlBrightSlider) { $u.CtrlBrightSlider.Value = $script:CtrlBright }
  if ($u.CtrlSpeedSlider)  { $u.CtrlSpeedSlider.Value  = $script:CtrlSpeed }
  if ($u.CtrlSensSlider)   { $u.CtrlSensSlider.Value   = $script:CtrlSens }
  if ($u.CtrlDesktopToggle) { $u.CtrlDesktopToggle.IsChecked = $script:CtrlDesktop }
  $script:CtrlLoading = $false
  Update-ControllerUi
}
function Update-ControllerLive {
  if (-not $u.CtrlStatusText) { return }
  try {
    $st = Get-ItemProperty -LiteralPath $script:CtrlStatusPath -ErrorAction SilentlyContinue
    $yielded = if ($st -and $st.YieldedTo) { [string]$st.YieldedTo } else { '' }
    if ($yielded) {
      $u.CtrlStatusDot.Fill = Br '#3A86E0'
      $u.CtrlStatusText.Text = "{0} ({1})" -f (L 'Managed externally'), $yielded
      if ($u.CtrlFactDot) { $u.CtrlFactDot.Fill = Br '#3A86E0' }
      if ($u.CtrlFactState) { $u.CtrlFactState.Text = "{0} ({1})" -f (L 'Paused'), $yielded }
      if ($u.CtrlFactConn) { $u.CtrlFactConn.Text = $yielded }
      if ($u.CtrlFactBat) { $u.CtrlFactBat.Text = '-' }
      if ($u.CtrlFactBolt) { $u.CtrlFactBolt.Visibility = 'Collapsed' }
      if ($u.CtrlFactChg) { $u.CtrlFactChg.Visibility = 'Collapsed' }
      if ($u.CtrlBatBar) { $u.CtrlBatBar.Width = 0 }
      $u.CtrlDesktopState.Text = "{0} ({1})" -f (L 'Paused'), $yielded
      $u.CtrlDesktopState.Foreground = Br '#66B0FF'
      return
    }
    if ($st -and [int]$st.Connected -gt 0) {
      $tr = if ($st.Transport) { [string]$st.Transport } else { 'HID' }
      $bat = [Math]::Max(0, [Math]::Min(100, [int]$st.BatteryPct))
      $isChg = ([int]$st.Charging -ne 0)
      $cntTxt = if ([int]$st.Count -gt 1) { " ($([int]$st.Count))" } else { '' }
      $boltTxt = if ($isChg) { " $([char]0x26A1)" } else { '' }
      $u.CtrlStatusDot.Fill = Br '#4EC97A'
      $u.CtrlStatusText.Text = "{0}{1} $([char]0xB7) {2} $([char]0xB7) {3}%{4}" -f (L 'Connected'), $cntTxt, $tr, $bat, $boltTxt
      if ($u.CtrlFactDot) { $u.CtrlFactDot.Fill = Br '#4EC97A' }
      if ($u.CtrlFactState) { $u.CtrlFactState.Text = "{0}{1}" -f (L 'Connected'), $cntTxt }
      if ($u.CtrlFactConn) { $u.CtrlFactConn.Text = $tr }
      if ($u.CtrlFactBat) { $u.CtrlFactBat.Text = "{0} %" -f $bat }
      if ($u.CtrlFactBolt) { $u.CtrlFactBolt.Visibility = if ($isChg) { 'Visible' } else { 'Collapsed' } }
      if ($u.CtrlFactChg) { $u.CtrlFactChg.Visibility = if ($isChg) { 'Visible' } else { 'Collapsed' }; $u.CtrlFactChg.Text = L 'Charging' }
      if ($u.CtrlBatBar) {
        $u.CtrlBatBar.Width = [Math]::Max(4, [int](140.0 * $bat / 100.0))
        $u.CtrlBatBar.Background = Br $(if ($isChg) { '#E8A33D' } elseif ($bat -le 20) { '#E05A5A' } else { '#4EC97A' })
      }
      $curRgb = ([int]$st.CurrentRgb) -band 0xFFFFFF
      $hex = '#{0:X6}' -f $curRgb
      if ($script:CtrlMode -ne 1) {
        $u.CtrlPreviewDot.Background = Br $hex
        $u.CtrlHexText.Text = $hex
      }
      if ([int]$st.GameModeActive -ne 0) {
        $gm = if ($st.ActiveGameExe) { [string]$st.ActiveGameExe } else { 'Game' }
        $u.CtrlDesktopState.Text = "{0} ({1})" -f (L 'Game Mode'), $gm
        $u.CtrlDesktopState.Foreground = Br '#66B0FF'
      } elseif (-not $script:CtrlDesktop -or [int]$st.DesktopActive -eq 0) {
        $u.CtrlDesktopState.Text = L 'Off'
        $u.CtrlDesktopState.Foreground = Br '#8A8A85'
      } else {
        $u.CtrlDesktopState.Text = L 'Active'
        $u.CtrlDesktopState.Foreground = Br '#4EC97A'
      }
    } else {
      $u.CtrlStatusDot.Fill = Br '#7A7A75'
      $u.CtrlStatusText.Text = L 'Not connected'
      if ($u.CtrlFactDot) { $u.CtrlFactDot.Fill = Br '#7A7A75' }
      if ($u.CtrlFactState) { $u.CtrlFactState.Text = L 'Disconnected' }
      if ($u.CtrlFactConn) { $u.CtrlFactConn.Text = '-' }
      if ($u.CtrlFactBat) { $u.CtrlFactBat.Text = '-' }
      if ($u.CtrlFactBolt) { $u.CtrlFactBolt.Visibility = 'Collapsed' }
      if ($u.CtrlFactChg) { $u.CtrlFactChg.Visibility = 'Collapsed' }
      if ($u.CtrlBatBar) { $u.CtrlBatBar.Width = 0 }
      $u.CtrlDesktopState.Text = if ($script:CtrlDesktop) { L 'Ready' } else { L 'Off' }
      $u.CtrlDesktopState.Foreground = Br $(if ($script:CtrlDesktop) { '#8A8A85' } else { '#7A7A75' })
    }
  } catch { }
}
function Set-CtrlWheelFromScreen {
  try {
    $cp = [System.Windows.Forms.Cursor]::Position
    $pt = $u.CtrlWheel.PointFromScreen([System.Windows.Point]::new($cp.X, $cp.Y))
    $x = $pt.X - $script:CtrlWheelR; $y = $pt.Y - $script:CtrlWheelR
    $r = [Math]::Sqrt($x * $x + $y * $y); $max = $script:CtrlWheelR - 6.0
    if ($r -gt $max) { $x = $x * $max / $r; $y = $y * $max / $r; $r = $max }
    $sat = [Math]::Min(1.0, $r / $max)
    $ang = ([Math]::Atan2($y, $x) * 180.0 / [Math]::PI + 360.0) % 360.0
    $rgb = Convert-HsvToRgb $ang $sat 1.0
    $val = ($rgb[0] -shl 16) -bor ($rgb[1] -shl 8) -bor $rgb[2]
    $changed = ($val -ne $script:CtrlRgb -or $script:CtrlMode -ne 1)
    $script:CtrlRgb = $val; $script:CtrlMode = 1
    if ($changed) { Update-ControllerUi; Save-ControllerConfig }
  } catch { }
}
$script:CtrlWheelDrag = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Input)
$script:CtrlWheelDrag.Interval = [TimeSpan]::FromMilliseconds(24)
$script:CtrlWheelDrag.Add_Tick({
  if ([System.Windows.Forms.Control]::MouseButtons -band [System.Windows.Forms.MouseButtons]::Left) { Set-CtrlWheelFromScreen }
  else { $script:CtrlWheelDrag.Stop(); Save-ControllerConfig }
})
if ($u.CtrlWheel) {
  $u.CtrlWheel.Add_PreviewMouseLeftButtonDown({ $_.Handled = $true; Set-CtrlWheelFromScreen; $script:CtrlWheelDrag.Start() })
}
if ($u.CtrlModeDefault) { $u.CtrlModeDefault.Add_Click({ $script:CtrlMode = 0; Update-ControllerUi; Save-ControllerConfig }) }
if ($u.CtrlModeStatic)  { $u.CtrlModeStatic.Add_Click({  $script:CtrlMode = 1; Update-ControllerUi; Save-ControllerConfig }) }
if ($u.CtrlModeFlow)    { $u.CtrlModeFlow.Add_Click({    $script:CtrlMode = 2; Update-ControllerUi; Save-ControllerConfig }) }
foreach ($swName in 'CtrlSwIce','CtrlSwBlue','CtrlSwCyan','CtrlSwGreen','CtrlSwGold','CtrlSwRed','CtrlSwPurple','CtrlSwWhite') {
  if ($u[$swName]) {
    $u[$swName].Add_Click({
      param($s, $e)
      $hx = ([string]$s.Tag).TrimStart('#')
      $script:CtrlRgb = [Convert]::ToInt32($hx, 16)
      $script:CtrlMode = 1
      Update-ControllerUi; Save-ControllerConfig
    })
  }
}
if ($u.CtrlBrightSlider) {
  $u.CtrlBrightSlider.Add_ValueChanged({
    if ($script:CtrlLoading) { return }
    $script:CtrlBright = [int][Math]::Round($u.CtrlBrightSlider.Value)
    $u.CtrlBrightPct.Text = '{0} %' -f $script:CtrlBright
    Save-ControllerConfig
  })
}
if ($u.CtrlSpeedSlider) {
  $u.CtrlSpeedSlider.Add_ValueChanged({
    if ($script:CtrlLoading) { return }
    $script:CtrlSpeed = [int][Math]::Round($u.CtrlSpeedSlider.Value)
    $u.CtrlSpeedPct.Text = '{0} %' -f $script:CtrlSpeed
    if ($script:CtrlMode -ne 2) { $script:CtrlMode = 2; Update-ControllerUi }
    Save-ControllerConfig
  })
}
if ($u.CtrlSensSlider) {
  $u.CtrlSensSlider.Add_ValueChanged({
    if ($script:CtrlLoading) { return }
    $script:CtrlSens = [int][Math]::Round($u.CtrlSensSlider.Value)
    $u.CtrlSensPct.Text = '{0} %' -f $script:CtrlSens
    Save-ControllerConfig
  })
}
if ($u.CtrlDesktopToggle) {
  $u.CtrlDesktopToggle.Add_Click({
    if ($script:CtrlLoading) { return }
    $script:CtrlDesktop = [bool]$u.CtrlDesktopToggle.IsChecked
    Save-ControllerConfig
    Update-ControllerLive
  })
}
$script:CtrlLiveTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:CtrlLiveTimer.Interval = [TimeSpan]::FromMilliseconds(450)
$script:CtrlLiveTimer.Add_Tick({
  if ($u.PageController -and $u.PageController.Visibility -eq 'Visible') { Update-ControllerLive }
})
$script:CtrlLiveTimer.Start()
Load-ControllerUi
Ensure-PswControllerRunning
$u.StatusBanner.Add_PreviewMouseLeftButtonDown({ $_.Handled = $true })
$u.StatusBanner.Add_MouseLeftButtonUp({ Show-Page 'Health' })
if ($u.OverviewScanBtn) { $u.OverviewScanBtn.Add_Click({ Start-Check }) }
if ($u.OverviewScanProg) {
  $u.OverviewScanProg.Add_PreviewMouseLeftButtonDown({ $_.Handled = $true })
  $u.OverviewScanProg.Add_MouseLeftButtonUp({ Show-Page 'Health' })
}

# ---------------------------------------------------------------- graphics page (v1.3.4: global game settings, driver & stability, shader caches)
function Select-ComboTag($cb, [string]$tag) {
  foreach ($it in $cb.Items) { if ([string]$it.Tag -eq $tag) { $cb.SelectedItem = $it; return } }
  if ($tag) {
    $ni = New-Object System.Windows.Controls.ComboBoxItem; $ni.Content = $tag; $ni.Tag = $tag
    [void]$cb.Items.Add($ni); $cb.SelectedItem = $ni
  } elseif ($cb.Items.Count -gt 0) { $cb.SelectedIndex = 0 }
}
function Get-ComboTag($cb) { if ($cb.SelectedItem) { [string]$cb.SelectedItem.Tag } else { '' } }

function Get-ShaderCacheStats([string]$kind) {
  $localApp = [Environment]::GetFolderPath('LocalApplicationData')
  if (-not $localApp) { return @{ exists = $false; bytes = [int64]0; programs = 0; dir = '' } }
  $dir = switch ($kind) {
    'd3d12' { Join-Path $localApp 'amdgpu-wddm\vkd3d' }
    'd3d11' { Join-Path $localApp 'amdgpu-wddm\dxvk' }
    'mesa'  { Join-Path $localApp 'mesa_shader_cache' }
    default { '' }
  }
  if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return @{ exists = $false; bytes = [int64]0; programs = 0; dir = $dir } }
  $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue)
  [int64]$bytes = 0; foreach ($f in $files) { $bytes += $f.Length }
  $progs = 0
  if ($kind -eq 'd3d12') {
    $progs = @($files | Where-Object { $_.Name -like 'vkd3d-proton.*.cache' }).Count
  } elseif ($kind -eq 'd3d11') {
    $progs = @($files | Where-Object { $_.Name -match '^([0-9a-f]{16})-[0-9a-f]{16}\.dxvk\.(lut|bin)$' } | ForEach-Object { $Matches[1] } | Select-Object -Unique).Count
  }
  return @{ exists = $true; bytes = $bytes; programs = $progs; dir = $dir; count = $files.Count }
}
function Format-CacheRow([string]$kind) {
  $st = Get-ShaderCacheStats $kind
  if (-not $st.exists -or $st.count -eq 0) { return (L 'Empty (0 MB)') }
  $sz = Size $st.bytes
  if ($kind -eq 'mesa') { return $sz }
  return [string]::Format((L '{0} ({1} programs)'), $sz, $st.programs)
}
function Update-ShaderCacheUi {
  $u.GfxCacheD3d12Text.Text = Format-CacheRow 'd3d12'
  $u.GfxCacheD3d11Text.Text = Format-CacheRow 'd3d11'
  $u.GfxCacheMesaText.Text  = Format-CacheRow 'mesa'
}
function Clear-ShaderCache([string[]]$Kinds) {
  [int64]$freed = 0; [int]$skipped = 0
  foreach ($k in $Kinds) {
    $st = Get-ShaderCacheStats $k
    if (-not $st.dir -or -not (Test-Path -LiteralPath $st.dir)) { continue }
    foreach ($f in @(Get-ChildItem -LiteralPath $st.dir -Recurse -File -ErrorAction SilentlyContinue)) {
      $len = $f.Length
      try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $freed += $len } catch { $skipped++ }
    }
    foreach ($d in @(Get-ChildItem -LiteralPath $st.dir -Recurse -Directory -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)) {
      try { if (-not @(Get-ChildItem -LiteralPath $d.FullName -ErrorAction SilentlyContinue).Count) { Remove-Item -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue } } catch { }
    }
  }
  Update-ShaderCacheUi
  $u.GfxCacheStatus.Foreground = if ($skipped -gt 0) { Br '#E8A33D' } else { Br '#3EC96A' }
  $msg = [string]::Format((L 'Cleared {0}.'), (Size $freed))
  if ($skipped -gt 0) { $msg += ' ' + [string]::Format((L '({0} file(s) in use skipped)'), $skipped) }
  $u.GfxCacheStatus.Text = $msg
}

function Load-GraphicsUi {
  try {
    Update-ConsoleModeUi
    $kVer = if ($script:Info -and $script:Info.GpuDriver) { $script:Info.GpuDriver } else { '-' }
    $uVer = if ($script:Info -and $script:Info.UmdVersion) { $script:Info.UmdVersion } else { '-' }
    $vr   = if ($script:Info -and $script:Info.Vram) { Size $script:Info.Vram } else { '-' }
    $isPro = [bool]$script:IsPro
    if ($isPro) {
      $vi = if ($script:Info) { $script:Info.Viola } else { $null }
      $cuCount = if ($vi -and $vi.State -eq 1 -and $vi.WgpAfter -gt 0) { [int]($vi.WgpAfter * 2) } elseif ($vi -and $vi.State -eq 2) { 36 } else { 60 }
      $u.GfxGpuTitle.Text = [string]::Format((L 'AMD Viola (PS5 Pro) · {0} CU'), $cuCount)
      $u.GfxProBadge.Visibility = 'Visible'
      $u.GfxProSub.Visibility = 'Visible'
      if ($vi -and $vi.State -eq 1 -and $vi.WgpAfter -ge 30) {
        $u.GfxProBadge.Background = Br '#1F2E24'; $u.GfxProBadge.BorderBrush = Br '#2D5A3C'
        $u.GfxProDot.Fill = Br '#3EC96A'; $u.GfxProBadgeText.Foreground = Br '#3EC96A'; $u.GfxProBadgeText.Text = L 'Viola native · 60 CU'
        $u.GfxProSub.Text = L 'Native Viola firmware active (all 60 compute units)'
      } elseif ($vi -and $vi.State -eq 1) {
        $u.GfxProBadge.Background = Br '#2F271A'; $u.GfxProBadge.BorderBrush = Br '#6B5224'
        $u.GfxProDot.Fill = Br '#E8A33D'; $u.GfxProBadgeText.Foreground = Br '#E8A33D'; $u.GfxProBadgeText.Text = [string]::Format((L 'Viola · {0} / 60 CU'), $cuCount)
        $u.GfxProSub.Text = [string]::Format((L 'Native Viola firmware ({0} of 60 compute units active)'), $cuCount)
      } elseif ($vi -and $vi.State -eq 2) {
        $u.GfxProBadge.Background = Br '#331E1E'; $u.GfxProBadge.BorderBrush = Br '#6E2D2D'
        $u.GfxProDot.Fill = Br '#E55353'; $u.GfxProBadgeText.Foreground = Br '#E55353'; $u.GfxProBadgeText.Text = L 'Base FW fallback'
        $u.GfxProSub.Text = L 'Base PS5 fallback firmware active (Viola firmware missing on stick)'
      } else {
        $u.GfxProBadge.Background = Br '#1D2B3D'; $u.GfxProBadge.BorderBrush = Br '#3A86E0'
        $u.GfxProDot.Fill = Br '#3A86E0'; $u.GfxProBadgeText.Foreground = Br '#8FB8EA'; $u.GfxProBadgeText.Text = L 'PS5 Pro Viola'
        $u.GfxProSub.Text = L 'Native PS5 Pro GPU firmware status pending.'
      }
      if ($vi) {
        $u.GfxViolaDiag.Visibility = 'Visible'
        $u.GfxViolaDiag.Text = "Viola firmware=$($vi.Fw)  $([char]0xB7)  state=$($vi.State)  $([char]0xB7)  WGP=$($vi.WgpBef)->$($vi.WgpAfter) ($cuCount CU)  $([char]0xB7)  result=$($vi.Result)"
      } else { $u.GfxViolaDiag.Visibility = 'Collapsed' }
    } else {
      $cuCount = if ($script:Info -and $script:Info.CuModeApplied -eq 40) { 40 } else { 36 }
      $u.GfxGpuTitle.Text = [string]::Format((L 'AMD Oberon (PS5) · {0} CU'), $cuCount)
      $u.GfxProBadge.Visibility = 'Collapsed'
      $u.GfxProSub.Visibility = 'Collapsed'
      $u.GfxViolaDiag.Visibility = 'Collapsed'
    }
    if ($uVer -and $uVer -ne '-') {
      $u.GfxSumLine.Text = [string]::Format((L 'Driver {0} · UMD {1} · {2} VRAM'), $kVer, $uVer, $vr)
    } else {
      $u.GfxSumLine.Text = [string]::Format((L 'Driver {0} · {1} VRAM'), $kVer, $vr)
    }

    $kmdParam = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
    $hr = Get-ItemProperty "$kmdParam\HangRecovery" -ErrorAction SilentlyContinue
    if ($hr -and ($null -ne $hr.LastTime -or $null -ne $hr.LastVerdict -or $null -ne $hr.AdapterResets)) {
      $tStr = ''
      if ($null -ne $hr.LastTime -and [long]$hr.LastTime -gt 0) {
        try { $tStr = ' ' + [DateTime]::FromFileTimeUtc([long]$hr.LastTime).ToString('yyyy-MM-dd HH:mm UTC', [Globalization.CultureInfo]::InvariantCulture) } catch { }
      }
      $vTxt = if ($null -ne $hr.LastVerdict) { (L 'Verdict {0}') -f $hr.LastVerdict } else { L 'recorded' }
      $u.GfxHangLine.Text = (L 'Hang recovery:') + " $vTxt$tStr"
    } else {
      $u.GfxHangLine.Text = (L 'Hang recovery:') + ' ' + (L 'None recorded')
    }

    $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
    $act = [string](Get-ItemProperty $sv2 -Name Active -ErrorAction SilentlyContinue).Active
    $svData = if ($act -and (Test-Path "$sv2\Generations\$act\Data")) { "$sv2\Generations\$act\Data" } else { $null }
    $svFeat = if ($act -and (Test-Path "$sv2\Generations\$act\Volatile\Features")) { "$sv2\Generations\$act\Volatile\Features" } else { $null }
    $cqRun = if ($svFeat) { (Get-ItemProperty $svFeat -Name ComputeQueue -ErrorAction SilentlyContinue).ComputeQueue } else { $null }
    $gdRun = if ($svFeat) { (Get-ItemProperty $svFeat -Name GdiHwAccel -ErrorAction SilentlyContinue).GdiHwAccel } else { $null }
    $featParts = @()
    if ($null -ne $cqRun) { $featParts += ((L 'Compute queue') + ': ' + $(if ([int]$cqRun -eq 1) { L 'Active' } elseif ([int]$cqRun -eq 2) { L 'Off' } else { L 'Unavailable' })) }
    if ($null -ne $gdRun) { $featParts += ((L 'GDI accel') + ': ' + $(if ([int]$gdRun -eq 1) { L 'Active' } elseif ([int]$gdRun -eq 2) { L 'Off' } else { L 'Unavailable' })) }
    if ($featParts.Count) { $u.GfxFeatLine.Text = $featParts -join "  $([char]0xB7)  "; $u.GfxFeatLine.Visibility = 'Visible' }
    else { $u.GfxFeatLine.Visibility = 'Collapsed' }

    # Global game settings
    $gp = Get-ItemProperty 'HKLM:\SOFTWARE\amdgpu-wddm\Graphics' -ErrorAction SilentlyContinue
    $vp = Get-ItemProperty 'HKLM:\SOFTWARE\amdgpu-wddm\Vulkan' -ErrorAction SilentlyContinue
    Select-ComboTag $u.GfxFps     $(if ($gp -and $null -ne $gp.FrameRateLimit -and [int]$gp.FrameRateLimit -ne 0) { [string]$gp.FrameRateLimit } else { '' })
    Select-ComboTag $u.GfxVsync   $(if ($gp -and $null -ne $gp.VSync -and ([int]$gp.VSync -in 0, 1)) { [string]$gp.VSync } else { '' })
    Select-ComboTag $u.GfxAf      $(if ($gp -and $null -ne $gp.Anisotropy -and ([int]$gp.Anisotropy -in 1, 2, 4, 8, 16)) { [string]$gp.Anisotropy } else { '' })
    Select-ComboTag $u.GfxLatency $(if ($gp -and $null -ne $gp.MaxFrameLatency -and ([int]$gp.MaxFrameLatency -in 1, 2, 3)) { [string]$gp.MaxFrameLatency } else { '' })
    $vkRoute = if ($vp -and $vp.WsiRoute) { ([string]$vp.WsiRoute).Trim().ToLowerInvariant() } else { 'dxgi' }
    Select-ComboTag $u.GfxVkRoute $(if ($vkRoute -eq 'gdi') { 'gdi' } else { 'dxgi' })
    $ovOn = Get-PswOverlayEnabled
    $script:OverlayLoading = $true
    if ($u.PswOverlayToggle) { $u.PswOverlayToggle.IsChecked = $ovOn }
    if ($u.PswOverlayStatus) {
      $u.PswOverlayStatus.Text = if ($ovOn) { L 'Active in games' } else { L 'Off' }
      $u.PswOverlayStatus.Foreground = Br $(if ($ovOn) { '#3EC96A' } else { '#8A8A85' })
    }
    $script:OverlayLoading = $false
    $u.GfxFsr4.IsChecked    = (-not ($gp -and $null -ne $gp.FsrUpgrade -and [int]$gp.FsrUpgrade -eq 0))

    # Driver & Stability
    $gd = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -ErrorAction SilentlyContinue
    $tdr = if ($gd -and $null -ne $gd.TdrDelay) { [int]$gd.TdrDelay } else { 10 }
    Select-ComboTag $u.GfxTdr ([string]$tdr)
    $kp = Get-ItemProperty $kmdParam -ErrorAction SilentlyContinue
    $u.GfxHwPtr.IsChecked = (-not ($kp -and $null -ne $kp.EnableHardwarePointer -and ([int]$kp.EnableHardwarePointer -band 1) -eq 0))
    $dr = Get-ItemProperty 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' -ErrorAction SilentlyContinue
    $dwmOff = ($dr -and $null -ne $dr.DwmUseDxvk -and [int]$dr.DwmUseDxvk -eq 0) -or ($kp -and $null -ne $kp.DwmUseDxvk -and [int]$kp.DwmUseDxvk -eq 0)
    $u.GfxDwmDxvk.IsChecked = (-not $dwmOff)

    if ($null -ne $cqRun -and ([int]$cqRun -in 1, 2)) {
      $u.GfxComputeRow.Visibility = 'Visible'
      $cqVal = if ($svData) { (Get-ItemProperty $svData -Name EnableComputeQueue -ErrorAction SilentlyContinue).EnableComputeQueue } else { $null }
      $u.GfxCompute.IsChecked = ($null -eq $cqVal -or [int]$cqVal -ne 0)
    } else { $u.GfxComputeRow.Visibility = 'Collapsed' }

    if ($null -ne $gdRun -and ([int]$gdRun -in 1, 2)) {
      $u.GfxGdiRow.Visibility = 'Visible'
      $gdVal = if ($svData) { (Get-ItemProperty $svData -Name EnableGdiHwAccel -ErrorAction SilentlyContinue).EnableGdiHwAccel } else { $null }
      $u.GfxGdi.IsChecked = ($null -eq $gdVal -or [int]$gdVal -ne 0)
    } else { $u.GfxGdiRow.Visibility = 'Collapsed' }

    Update-ShaderCacheUi
  } catch { }
}

function Send-GfxRequest([hashtable]$Payload, $StatusEl, $Btn1, $Btn2 = $null, [bool]$IsDriver = $false) {
  $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"; $stFile = "$Data\dashboard\gfx-status.json"
  Remove-Item -LiteralPath $stFile -Force -ErrorAction SilentlyContinue
  $Btn1.IsEnabled = $false; if ($Btn2) { $Btn2.IsEnabled = $false }
  $StatusEl.Foreground = Br '#9A9A95'; $StatusEl.Text = (L 'Applying ...')
  try {
    if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force -Path $reqDir | Out-Null }
    Set-Content -LiteralPath $reqFile -Value ($Payload | ConvertTo-Json -Depth 5 -Compress) -Encoding UTF8
  } catch {
    $StatusEl.Foreground = Br '#E55353'; $StatusEl.Text = LF 'Error: {0}' @($_.Exception.Message)
    $Btn1.IsEnabled = $true; if ($Btn2) { $Btn2.IsEnabled = $true }; return
  }
  $okRun = Start-UserTask 'PSWloader Power'
  if (-not $okRun) {
    $helper = @("$PSScriptRoot\PSWPowerApply.ps1", "$env:ProgramFiles\PSWloader\PSWPowerApply.ps1") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($helper) {
      try { Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$helper`" -RequestFile `"$reqFile`"" } catch { }
    }
  }
  $deadline = (Get-Date).AddSeconds(8)
  while (-not (Test-Path -LiteralPath $stFile) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 150 }
  $res = if (Test-Path -LiteralPath $stFile) { try { Get-Content -LiteralPath $stFile -Raw | ConvertFrom-Json } catch { $null } } else { $null }
  $Btn1.IsEnabled = $true; if ($Btn2) { $Btn2.IsEnabled = $true }
  if ($res -and $res.ok) {
    $StatusEl.Foreground = Br '#3EC96A'
    if ($IsDriver) {
      $StatusEl.Text = (L 'Saved. Restart Windows to apply.')
      $u.GfxDrvRestart.Visibility = 'Visible'
    } else {
      $StatusEl.Text = (L 'Saved for newly launched games.')
    }
    Load-GraphicsUi
  } else {
    $why = if ($res -and $res.reason) { [string]$res.reason } else { L 'helper task timeout' }
    $StatusEl.Foreground = Br '#E55353'; $StatusEl.Text = LF 'Failed ({0})' @($why)
  }
}

$u.GfxAdvToggle.Add_Click({
  if ($u.GfxAdvBody.Visibility -eq 'Visible') {
    $u.GfxAdvBody.Visibility = 'Collapsed'; $u.GfxAdvArrow.Text = [string][char]0x25B8
  } else {
    $u.GfxAdvBody.Visibility = 'Visible'; $u.GfxAdvArrow.Text = [string][char]0x25BE
  }
})
$script:OverlayLoading = $false
function Get-PswOverlayEnabled {
  try {
    $v = (Get-ItemProperty -Path 'HKCU:\Software\PSWloader' -Name 'PerformanceOverlay' -ErrorAction Stop).PerformanceOverlay
    return ([int]$v -eq 1)
  } catch { return $false }
}
function Sync-PswOverlayState([bool]$Enabled, [bool]$Persist = $true) {
  if ($Preview -or $SelfTest) { return }
  if ($Persist) {
    try {
      $k = 'HKCU:\Software\PSWloader'
      if (-not (Test-Path -LiteralPath $k)) { New-Item -Path $k -Force | Out-Null }
      New-ItemProperty -Path $k -Name 'PerformanceOverlay' -PropertyType DWord -Value $(if ($Enabled) { 1 } else { 0 }) -Force | Out-Null
    } catch { }
  }
  $ovExe = @("$PSScriptRoot\PSWOverlay.exe", "$env:ProgramFiles\PSWloader\PSWOverlay.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($u.PswOverlayStatus) {
    $u.PswOverlayStatus.Text = if ($Enabled) { L 'Active in games' } else { L 'Off' }
    $u.PswOverlayStatus.Foreground = Br $(if ($Enabled) { '#3EC96A' } else { '#8A8A85' })
  }
  # Ensure collector SYSTEM task & legacy registry cleanup via PSWloader Power (non-blocking if timeout)
  try {
    $reqDir = "$Data\power-req"; $reqFile = "$reqDir\request.json"
    if (-not (Test-Path -LiteralPath $reqDir)) { New-Item -ItemType Directory -Force -Path $reqDir | Out-Null }
    Set-Content -LiteralPath $reqFile -Value (@{ gfxOnly = $true; overlayCollector = $Enabled } | ConvertTo-Json -Compress) -Encoding UTF8
    [void](Start-UserTask 'PSWloader Power')
  } catch { }
  if ($Enabled) {
    if ($ovExe) {
      $running = @(Get-Process -Name 'PSWOverlay' -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq [System.Diagnostics.Process]::GetCurrentProcess().SessionId })
      if (-not $running.Count) {
        try { Start-Process -FilePath $ovExe -WindowStyle Hidden } catch { }
      }
    }
  } else {
    if ($ovExe) { try { Start-Process -FilePath $ovExe -ArgumentList '--stop' -WindowStyle Hidden } catch { } }
    Start-Sleep -Milliseconds 150
    try {
      Get-Process -Name 'PSWOverlay' -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq [System.Diagnostics.Process]::GetCurrentProcess().SessionId } |
        Stop-Process -Force -ErrorAction SilentlyContinue
    } catch { }
  }
}
if ($u.PswOverlayToggle) {
  $u.PswOverlayToggle.Add_Click({
    if ($script:OverlayLoading) { return }
    Sync-PswOverlayState ([bool]$u.PswOverlayToggle.IsChecked) $true
  })
}
$u.GfxApply.Add_Click({
  $fps = Get-ComboTag $u.GfxFps; $vs = Get-ComboTag $u.GfxVsync; $af = Get-ComboTag $u.GfxAf; $lat = Get-ComboTag $u.GfxLatency
  $g = @{
    FrameRateLimit     = $(if ($fps) { [int]$fps } else { $null })
    VSync              = $(if ($vs -ne '') { [int]$vs } else { $null })
    Anisotropy         = $(if ($af) { [int]$af } else { $null })
    MaxFrameLatency    = $(if ($lat) { [int]$lat } else { $null })
    FsrUpgrade         = $(if ([bool]$u.GfxFsr4.IsChecked) { 1 } else { 0 })
  }
  Send-GfxRequest @{ gfxOnly = $true; gfxSettings = $g } $u.GfxGameStatus $u.GfxApply $u.GfxReset $false
})
$u.GfxReset.Add_Click({
  Send-GfxRequest @{ gfxOnly = $true; gfxSettings = @{ resetDefaults = $true } } $u.GfxGameStatus $u.GfxApply $u.GfxReset $false
})
$u.GfxDrvApply.Add_Click({
  $tdrStr = Get-ComboTag $u.GfxTdr
  $dt = @{
    TdrDelay              = $(if ($tdrStr) { [int]$tdrStr } else { 10 })
    EnableHardwarePointer = $(if ([bool]$u.GfxHwPtr.IsChecked) { 1 } else { 0 })
    DwmUseDxvk            = $(if ([bool]$u.GfxDwmDxvk.IsChecked) { 1 } else { 0 })
  }
  if ($u.GfxComputeRow.Visibility -eq 'Visible') { $dt.EnableComputeQueue = $(if ([bool]$u.GfxCompute.IsChecked) { 1 } else { 0 }) }
  if ($u.GfxGdiRow.Visibility -eq 'Visible') { $dt.EnableGdiHwAccel = $(if ([bool]$u.GfxGdi.IsChecked) { 1 } else { 0 }) }
  $vkOpt = @{ WsiRoute = $(Get-ComboTag $u.GfxVkRoute) }
  Send-GfxRequest @{ gfxOnly = $true; gfxSettings = $vkOpt; driverTuning = $dt } $u.GfxDrvStatus $u.GfxDrvApply $null $true
})
$u.GfxDrvRestart.Add_Click({ Start-Process shutdown.exe -ArgumentList '/r /t 0' -WindowStyle Hidden })
$u.GfxCacheD3d12Clear.Add_Click({ Clear-ShaderCache @('d3d12') })
$u.GfxCacheD3d11Clear.Add_Click({ Clear-ShaderCache @('d3d11') })
$u.GfxCacheMesaClear.Add_Click({ Clear-ShaderCache @('mesa') })
$u.GfxCacheRefresh.Add_Click({ Update-ShaderCacheUi; $u.GfxCacheStatus.Foreground = Br '#9A9A95'; $u.GfxCacheStatus.Text = (L 'Refreshed.') })
$u.GfxCacheClearAll.Add_Click({ Clear-ShaderCache @('d3d12', 'd3d11', 'mesa') })

function Show-Info {   # everything that depends on the data read from the PC
  if (-not $script:TData) { $script:TData = [int]((Get-Date) - $script:T0).TotalMilliseconds }
  $script:IsPro = [bool]$script:Info.IsPro
  Fill-Overview $script:Info; Fill-Health $script:Info; Update-ConsoleModeUi; Update-VramUi; Load-GraphicsUi
  if (-not $Preview -and -not $SelfTest -and (Get-PswOverlayEnabled)) { Sync-PswOverlayState $true $false }
  $u.UpdInstalled.Text = $script:Info.Version; $u.UpdFirmware.Text = $script:Info.Firmware
  Update-ElfWarn
  if (-not $Preview -and -not $SelfTest -and -not $script:HealthPending -and -not $script:AutoCheckStarted) {
    $needFull = (-not $script:Info.Checks)
    if (-not $needFull -and $script:Info.Checks.time) {
      try { $needFull = ([datetime]$script:Info.Checks.time -lt $script:BootTime) } catch { $needFull = $true }
    }
    if ($needFull) { $script:AutoCheckStarted = $true; Start-Check }
  }
  if ($script:UpdAutoFind) { $script:UpdAutoFind = $false; Find-Update }   # v1.9: opened on Updates (update check, PSWUpdater.exe)
}
$script:T0 = [Diagnostics.Process]::GetCurrentProcess().StartTime   # start times for -SelfTest
Fill-Tools; Show-Page $Page
$script:UpdAutoFind = $false
if ($Preview) {
  $u.LoadOverlay.Visibility = 'Collapsed'; $script:Info = Get-Info; $script:Info.Cores = [int]((Get-CimInstance Win32_Processor | Measure-Object NumberOfCores -Sum).Sum)
  if ($PreviewMultiDisk) {
    $script:Info.Disks = @(
      [pscustomobject]@{ Name = 'Samsung SSD 990 PRO 2TB'; Bus = 'NVMe'; Size = [uint64]2000398934016; Vols = @(
        [pscustomobject]@{ DriveLetter = 'C'; Size = [uint64]536870912000; SizeRemaining = [uint64]312458805248 },
        [pscustomobject]@{ DriveLetter = 'D'; Size = [uint64]1462400000000; SizeRemaining = [uint64]892458805248 }
      ) },
      [pscustomobject]@{ Name = 'SanDisk Extreme Pro USB'; Bus = 'USB'; Size = [uint64]128035676160; Vols = @(
        [pscustomobject]@{ DriveLetter = 'E'; Size = [uint64]128000000000; SizeRemaining = [uint64]96000000000 }
      ) }
    )
    $script:Info.Checks = [pscustomobject]@{
      time = (Get-Date).ToString('o')
      checks = @()
      drives = @(
        [pscustomobject]@{ drive = 'C:'; readMBs = 6840; writeMBs = 5920; verified = $true; result = 'ok' },
        [pscustomobject]@{ drive = 'D:'; readMBs = 6810; writeMBs = 5880; verified = $true; result = 'ok' },
        [pscustomobject]@{ drive = 'E:'; readMBs = 410; writeMBs = 340; verified = $true; result = 'ok' }
      )
    }
  }
  if ($PreviewCksPending) {
    $script:Info.SecSb = $false; $script:Info.SecTestSign = 'Test Mode ON'; $script:Info.SecCks = 'Compat mode (pre-CKS install)'
    $script:Info.SecCksDetail = 'Compatibility mode (Test Signing ON) - CustomKernelSignerLockedEnabled=0 (PSWloader USB -> Tools -> Activate Secure Boot + CKS enables CKS without losing files)'
    if ($script:Info.Checks -and $script:Info.Checks.checks) {
      $newChks = @()
      foreach ($c in @($script:Info.Checks.checks)) {
        if ($c.name -eq 'Secure Boot & CKS') {
          $c = [pscustomobject]@{ name = 'Secure Boot & CKS'; state = 1; detail = 'Compatibility mode (Test signing ON): Windows Pro 26200.10248 licenses CKS, but CustomKernelSignerLockedEnabled=0. Drivers run safely; for full Secure Boot + CKS without losing files, boot the PSWloader USB stick -> Tools -> Activate Secure Boot + CKS.' }
        } elseif ($c.name -eq 'CKS 2026 policy') {
          $c = [pscustomobject]@{ name = 'CKS 2026 policy'; state = 1; detail = 'Deferred (compatibility mode): CustomKernelSigners=1, CustomKernelSignerLockedEnabled=0. Boot the PSWloader USB stick -> Tools -> Activate Secure Boot + CKS (keeps all files and apps), or clean install with the latest PSWloader.' }
        } elseif ($c.name -eq 'Wi-Fi driver') {
          $c = [pscustomobject]@{ name = 'Wi-Fi driver'; state = 1; detail = 'MediaTek Wi-Fi is missing the PS5 MSI filter (ps5nvmsi / 1-MSI limit) - run Troubleshoot to restore.' }
        }
        $newChks += $c
      }
      $script:Info.Checks.checks = $newChks
    }
  }
  Show-Info
}

if ($Preview) {
  if ($ReportJson) { $script:FixPreview = $Preview; Show-FixReport (Get-Content -LiteralPath $ReportJson -Raw | ConvertFrom-Json); exit 0 }
  # preview picture only: a sample history so the graphs are visible (the real window reads live values)
  $rnd = New-Object Random 7
  $nSamp = [Math]::Max(20, $PreviewSamples)
  for ($k = 0; $k -lt $nSamp; $k++) {
    Push $script:Hist.cpu (18 + 14 * [Math]::Sin($k / 8) + $rnd.Next(0, 8)) $k
    Push $script:Hist.gpu ([Math]::Max(0, 32 + 22 * [Math]::Sin($k / 11) + $rnd.Next(0, 10))) $k
    Push $script:Hist.ram (41 + 3 * [Math]::Sin($k / 20) + $rnd.Next(0, 2)) $k
    Push $script:Hist.temp (62 + 4 * [Math]::Sin($k / 15) + $rnd.NextDouble()) $k
  }
  if ($PreviewSpanSec -gt 0) { Set-AllTileSpan $PreviewSpanSec }
  if ($PreviewTweaksOpen -and $u.ToolsTweaksBody) { $u.ToolsTweaksBody.Visibility = 'Visible'; $u.ToolsTweaksArrow.Text = [string][char]0x25BE }
  $root.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity)); $root.Arrange([System.Windows.Rect]::new($root.DesiredSize)); $root.UpdateLayout()
  Update-Live -Sample
  if ($PreviewScan) {
    $script:HealthPending = $true; $script:ProgressDone = @{}; $script:ProgressOrder.Clear()
    for ($si = 0; $si -lt 12; $si++) { $st = $(if ($si -eq 5) { 1 } else { 0 }); $script:ProgressDone["chk$si"] = $st; [void]$script:ProgressOrder.Add($st) }
    $u.StatusDot.Fill = (Br '#7A7A75'); $u.StatusHead.Text = (L 'Checking ...'); $u.StatusText.Text = ''; $u.StatusText.Visibility = 'Collapsed'
    Update-OverviewScanUI
  }
  $root.UpdateLayout()
  $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]($root.ActualWidth * 2), [int]($root.ActualHeight * 2), 192, 192, [System.Windows.Media.PixelFormats]::Pbgra32)
  $bmp.Render($root); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
  $fs = [IO.File]::Create($Preview); $enc.Save($fs); $fs.Close(); exit 0
}
# v1.6: one Dashboard per session - a second start brings the running window to the front and ends
$script:Mutex = New-Object Threading.Mutex($false, 'Local\PSWloaderDashboard')
$script:ShowEvt = New-Object Threading.EventWaitHandle($false, 'AutoReset', 'Local\PSWloaderDashboardShow')
$first = $false; try { $first = $script:Mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $first = $true }
if (-not $first -and -not $SelfTest) { if (-not $Autostart) { [void]$script:ShowEvt.Set() }; exit 0 }
# v1.9: the page request and the update state are read only by the instance that stays (a second start leaves both to it)
if (-not $Preview -and -not $SelfTest) {
  $op = Take-OpenPage; if ($op) { $Page = $op; Show-Page $op }
  $us = Restore-UpdState; if ($us -eq 'result') { Show-Page 'Updates' } elseif ($Page -eq 'Updates' -and -not $us) { $script:UpdAutoFind = $true }
}
$w = New-Object System.Windows.Window
$script:MainWin = $w
$w.Add_KeyDown({ if ($script:ModalFrame -and [System.Windows.Input.Keyboard]::IsKeyDown('Escape')) { $script:ModalFrame.Continue = $false; $_.Handled = $true } })
# v1.7.2 (crash in Power & Fan - WER: PSInvalidCast on the UI thread): an error in an
# event handler or timer no longer ends the Dashboard; it is written with the script stack to %LOCALAPPDATA%\PSWloader\dashboard-errors.log
$script:ErrLog = Join-Path $env:LOCALAPPDATA 'PSWloader\dashboard-errors.log'
$w.Dispatcher.add_UnhandledException({ param($s, $e)
  try {
    $ex = $e.Exception; $er = $null; $x = $ex
    while ($x -and -not $er) { if ($x.PSObject.Properties['ErrorRecord'] -and $x.ErrorRecord) { $er = $x.ErrorRecord }; $x = $x.InnerException }
    $txt = '{0:yyyy-MM-dd HH:mm:ss} page={1} {2}' -f (Get-Date), $(foreach ($pn in 'Overview', 'Power', 'Graphics', 'Health', 'Tools', 'Updates', 'Support') { if ($u["Page$pn"].Visibility -eq 'Visible') { $pn } }), $ex.ToString()
    if ($er) { $txt += "`r`n  at: " + $er.ScriptStackTrace + "`r`n  " + ($er.InvocationInfo.PositionMessage -replace "`n", "`n  ") }
    New-Item -ItemType Directory -Force (Split-Path $script:ErrLog) | Out-Null
    if ((Test-Path $script:ErrLog) -and (Get-Item $script:ErrLog).Length -gt 1MB) { Remove-Item $script:ErrLog -Force }
    Add-Content -LiteralPath $script:ErrLog -Value $txt -Encoding UTF8
  } catch { }
  $e.Handled = $true })
$w.Title = 'PSWloader Dashboard'; $w.Content = $root; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'CanMinimize'; $w.WindowStartupLocation = 'CenterScreen'
# on a small desktop (a TV at 720p, or 4K at 300 % scaling = 1280 x 720) the whole window is scaled down to fit above the taskbar
function Update-WindowScale {
  $wa = [System.Windows.SystemParameters]::WorkArea; $fit = [Math]::Min(1.0, [Math]::Min(($wa.Width - 16) / 1100, ($wa.Height - 16) / 720))
  $root.LayoutTransform = if ($fit -lt 1 -and $fit -gt 0.3) { New-Object System.Windows.Media.ScaleTransform($fit, $fit) } else { $null }
  if ($u.ModalHost) {
    $u.ModalHost.MaxHeight = [Math]::Min(680, [Math]::Max(360, $wa.Height - 40))
    $u.ModalHost.MaxWidth  = [Math]::Min(660, [Math]::Max(360, $wa.Width - 40))
  }
}
Update-WindowScale
$ico = "$Data\icons\psw-dashboard.ico"; if (Test-Path $ico) { try { $w.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$ico) } catch { } }
# v1.8.5 (a monitor that was off at the restart gets Full HD instead of its native resolution):
# the resolution is set when the console starts. ps5pwr 1.26 marks a display that was not there at the start
# (Parameters\HotplugLastEdidSame = 0, its EDID in HotplugLastEdid); when its native mode differs from the current one,
# the Dashboard offers a restart - once per display.
$script:DispAsked = ''; $script:DispSeen = ''; $script:DispSince = [datetime]::MinValue
function Get-DisplayHint {
  try {
    $p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction Stop
    if ($null -eq $p.HotplugLastEdidSame -or [int]$p.HotplugLastEdidSame -ne 0) { return $null }
    $e = [byte[]]$p.HotplugLastEdid; if (-not $e -or $e.Length -lt 128 -or ($e[54] -bor $e[55]) -eq 0) { return $null }
    $wN = [int]$e[56] -bor (([int]$e[58] -band 0xF0) -shl 4); $hN = [int]$e[59] -bor (([int]$e[61] -band 0xF0) -shl 4)
    $name = ''; foreach ($o in 72, 90, 108) { if ($e[$o] -eq 0 -and $e[$o + 1] -eq 0 -and $e[$o + 3] -eq 0xFC) { $name = (-join ($e[($o + 5)..($o + 17)] | ForEach-Object { [char]$_ })).Trim() } }
    $vc = Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { $_.CurrentHorizontalResolution } | Select-Object -First 1
    if (-not $vc -or ([int]$vc.CurrentHorizontalResolution -eq $wN -and [int]$vc.CurrentVerticalResolution -eq $hN)) { return $null }
    [pscustomobject]@{ Id = (($e[8..17] | ForEach-Object { $_.ToString('x2') }) -join ''); W = $wN; H = $hN; Name = $name
                       CurW = [int]$vc.CurrentHorizontalResolution; CurH = [int]$vc.CurrentVerticalResolution }
  } catch { $null } }
$script:DispTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:DispTimer.Interval = [TimeSpan]::FromSeconds(30)
$script:DispTimer.Add_Tick({
  if ($script:PswMoving) { return }
  $h = Get-DisplayHint
  if (-not $h) { $script:DispSeen = ''; return }
  # v1.8.6: GPU driver 0.7.216.1232 switches to the new display's mode by itself (no restart) - ask only when the
  # difference is still there after 60 s (the automatic switch failed or the mode is not supported)
  if ($script:DispSeen -ne $h.Id) { $script:DispSeen = $h.Id; $script:DispSince = Get-Date; return }
  if (((Get-Date) - $script:DispSince).TotalSeconds -lt 60 -or $script:DispAsked -eq $h.Id) { return }
  $script:DispAsked = $h.Id
  $mon = if ($h.Name) { $h.Name } else { L 'A display' }
  $text = (L '{0} was connected after the console started, so Windows is running at {1} x {2}. PSWloader sets the resolution when the console starts - restart now to use {3} x {4}?') -f $mon, $h.CurW, $h.CurH, $h.W, $h.H
  if (-not $w.IsVisible -or $w.WindowState -eq 'Minimized') { Show-Dash 'Overview' }
  if (Ask 'New display detected' $text 'Restart now') { Start-Process shutdown.exe -ArgumentList '/r /t 0' -WindowStyle Hidden } })
$script:DispTimer.Start()
function Test-DashActive { return ($w.IsVisible -and $w.WindowState -ne 'Minimized') }
function Set-DashPriority([bool]$Active) {
  try {
    $proc = [System.Diagnostics.Process]::GetCurrentProcess()
    $proc.PriorityClass = if ($Active) { [System.Diagnostics.ProcessPriorityClass]::Normal } else { [System.Diagnostics.ProcessPriorityClass]::BelowNormal }
    if (-not $Active) {
      # v1.9.8: release managed + WPF working set when hidden in tray or minimized so games & Shared VRAM get maximum RAM
      [System.GC]::Collect()
      [System.GC]::WaitForPendingFinalizers()
      [System.GC]::Collect()
      if (-not ('PswMemTrim.Native' -as [type])) {
        Add-Type -Namespace PswMemTrim -Name Native -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool SetProcessWorkingSetSize(System.IntPtr h, System.IntPtr min, System.IntPtr max);'
      }
      [void][PswMemTrim.Native]::SetProcessWorkingSetSize($proc.Handle, [IntPtr](-1), [IntPtr](-1))
    }
  } catch { }
}
$script:LiveTick = 0
$script:LiveTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:LiveTimer.Interval = [TimeSpan]::FromSeconds(1)
$script:LiveTimer.Add_Tick({
  if ($script:PswMoving) { return }   # v1.7.2: no redraw while dragging
  $script:LiveTick++
  if (Test-DashActive) {
    Update-Live
  } elseif (($script:LiveTick % 2) -eq 0) {
    # Background sampling every 2s while hidden in tray or minimized so graph history stays continuous without WPF redraw cost
    Update-Live -BackgroundOnly
  }
  if (($script:LiveTick % 60) -eq 0) { try { [System.GC]::Collect(1, [System.GCCollectionMode]::Optimized) } catch { } }
})
# v1.4: lightweight visual tip glide (5 FPS, ONLY when Overview is active & visible) - zero extra PerfCounter/WMI cost
$script:AnimTimer = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Background)
$script:AnimTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:AnimTimer.Add_Tick({
  if ($script:PswMoving -or -not (Test-DashActive) -or $u.PageOverview.Visibility -ne 'Visible' -or -not $script:Info) { return }
  try { if ('PswFg' -as [type] -and -not [PswFg]::IsSelfForeground()) { return } } catch { }
  $now = Get-Date
  foreach ($tk in 'cpu','ram','gpu','temp') {
    $ta = $script:TipAnim[$tk]
    if (-not $ta) { continue }
    if ([Math]::Abs($ta.Target - $ta.Prev) -lt 0.15) { continue }
    $el = ($now - $ta.At).TotalSeconds
    if ($el -le 0.01 -or $el -gt 1.25) { continue }
    $frac = [Math]::Min(1.0, $el)
    $ease = 1.0 - (1.0 - $frac) * (1.0 - $frac)
    $vTip = $ta.Prev + ($ta.Target - $ta.Prev) * $ease
    $tTip = $ta.TargetSec + $frac * 0.9
    Redraw-Tile $tk $vTip $tTip
  }
})
# the window comes first; three background runspaces read the data (info, performance counters, number of cores) and a
# timer puts each result on the pages when it is there
$u.HealthSub.Text = (L 'Reading ...'); $u.StatusHead.Text = (L 'Reading ...'); $u.SideState.Text = (L 'Reading ...')
$script:Bg = @{}; $script:LastChecksTicks = [int64]0; $script:DynPending = $false; $script:LastBgHealth = Get-Date
$script:DynRunspace = $null
function Get-DynRunspace {
  if ($null -eq $script:DynRunspace -or $script:DynRunspace.RunspaceStateInfo.State -ne 'Opened') {
    try { if ($script:DynRunspace) { $script:DynRunspace.Dispose() } } catch { }
    $script:DynRunspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $script:DynRunspace.Open()
  }
  $script:DynRunspace
}
function Dispose-Counters($pc) {
  if (-not $pc) { return }
  foreach ($k in @($pc.Keys)) {
    $v = $pc[$k]
    if ($v -is [System.IDisposable]) { try { $v.Dispose() } catch { } }
    elseif ($v -is [System.Collections.IEnumerable] -and -not ($v -is [string])) {
      foreach ($it in $v) { if ($it -is [System.IDisposable]) { try { $it.Dispose() } catch { } } }
    }
  }
}
function Start-Bg([string]$Name, [string]$Script, [object[]]$BgArgs = @()) {
  if ($script:Bg.ContainsKey($Name)) { return }
  $ps = [powershell]::Create()
  if ($Name -eq 'dyn') { try { $ps.Runspace = (Get-DynRunspace) } catch { } }
  [void]$ps.AddScript($Script); foreach ($a in $BgArgs) { [void]$ps.AddArgument($a) }
  $script:Bg[$Name] = @{ Ps = $ps; Handle = $ps.BeginInvoke() }
  if (-not $script:BgTimer.IsEnabled) { $script:BgTimer.Start() } }
function Start-DynRefresh([switch]$ForceLive) {
  if (-not $script:Info -or $script:Bg.ContainsKey('dyn')) { return }
  $script:DynCount++; $live = ($ForceLive -or (($script:DynCount % 2) -eq 1))   # v1.6: live checks every 2nd refresh (30 s), the first one at once
  Start-Bg 'dyn' $DynScript @($ChecksFile, $script:LastChecksTicks, $live) }
$script:DynCount = 0; $script:LiveChecks = @(); $script:LiveTime = $null
$script:DynTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:DynTimer.Interval = [TimeSpan]::FromSeconds(15)
$script:DynTimer.Add_Tick({
  if (-not $script:Info) { return }
  if (Test-DashActive) { Start-DynRefresh; return }
  # v1.9.6: hidden in tray or minimized -> skip WMI polling so games never stutter; keep a gentle 5 min health check for notifications
  if (((Get-Date) - $script:LastBgHealth).TotalSeconds -ge 300) {
    $script:LastBgHealth = Get-Date
    Start-DynRefresh -ForceLive
  }
})
$script:BgTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:BgTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$script:BgTimer.Add_Tick({
  if ($script:PswMoving) { return }   # v1.7.2: results are put on the pages after the drag
  foreach ($n in @($script:Bg.Keys)) {
    $b = $script:Bg[$n]; if (-not $b.Handle.IsCompleted) { continue }
    $res = $null; try { $res = @($b.Ps.EndInvoke($b.Handle))[0] } catch { }; $b.Ps.Dispose(); $script:Bg.Remove($n)
    if ($n -eq 'info') {
      $script:Info = if ($res) { $res } else { Get-Info }
      if ($script:Cores) { $script:Info.Cores = $script:Cores }
      $cf0 = Get-Item -LiteralPath $ChecksFile -ErrorAction SilentlyContinue
      if ($cf0) { $script:LastChecksTicks = $cf0.LastWriteTimeUtc.Ticks }
      Show-Info
      # a fresh check in the background when the last one is older than an hour
      if (-not $cf0 -or $cf0.LastWriteTime -lt (Get-Date).AddHours(-1)) { Start-Check }
      if (-not (Test-DashActive)) { Set-DashPriority $false }
    } elseif ($n -eq 'counters') {
      $oldPc = $script:Pc
      $script:Pc = if ($res) { $res } else { New-Counters }
      Dispose-Counters $oldPc
    }
    elseif ($n -eq 'cores') { $script:Cores = [int]$res; if ($script:Info -and $script:Cores) { $script:Info.Cores = $script:Cores; if ($script:CpuSpec) { $script:CpuSpec.Tag.Text = "$($script:Info.Cpu), $($script:Cores) $(L 'cores'), $($script:Info.Threads) $(L 'threads')" } } }
    elseif ($n -eq 'dyn' -and $res -and $script:Info) {
      # v1.4: apply live hardware updates (Display/Monitor, Network, GPU, Storage, Health) without rebuilding the whole page
      if ($res.Display) {
        $script:Info.Display = $res.Display; $script:Info.Monitor = $res.Monitor
        if ($script:DispSpec) { $script:DispSpec.Tag.Text = ((@($res.Display, $res.Monitor) | Where-Object { $_ }) -join ', ') }
      }
      if ($res.Gpu) { $script:Info.Gpu = $res.Gpu; if ($script:GpuSpec) { $script:GpuSpec.Tag.Text = $res.Gpu } }
      if ($res.Vram) { $script:Info.Vram = $res.Vram }
      if ($res.GpuDriver -or $res.Vram) {
        if ($res.GpuDriver) { $script:Info.GpuDriver = $res.GpuDriver }
        $gpuVerTxt = if ($script:Info.UmdVersion) { "$($script:Info.GpuDriver) $([char]0xB7) UMD $($script:Info.UmdVersion)" } else { "$($script:Info.GpuDriver)" }
        if ($script:GpuDrvSpec) { $script:GpuDrvSpec.Tag.Text = ((@($gpuVerTxt, $(if ($script:Info.Vram) { "$(Size $script:Info.Vram) VRAM" })) | Where-Object { $_ }) -join " $([char]0xB7) "); $script:GpuDrvSpec.Tag.ToolTip = $script:GpuDrvSpec.Tag.Text }
      }
      if ($res.Net) {
        $netChanged = ($res.Net -ne $script:Info.Net)
        $script:Info.Net = $res.Net
        if ($netChanged) { Start-Bg 'counters' $CounterScript }
      }
      $diskChanged = $false
      if ($res.Disks) { $script:Info.Disks = $res.Disks; $diskChanged = $true }
      if ($res.Checks) { $script:Info.Checks = $res.Checks; $script:LastChecksTicks = [int64]$res.ChecksTicks; $diskChanged = $true }
      if ($diskChanged) {
        $sig = Get-DiskSig $script:Info.Disks $script:Info.Checks
        if ($sig -ne $script:LastDiskSig) { Fill-Disks $script:Info.Disks }
      }
      if ($res.Live) { $tc = Get-LiveTempCheck; $script:LiveChecks = @(@($res.Live) + @($tc | Where-Object { $_ })); $script:LiveTime = Get-Date }
      if ($res.Checks -or $res.Live) { Fill-Health $script:Info }
    }
  }
  if ($script:Info -and -not $script:DynTimer.IsEnabled) { $script:DynTimer.Start() }
  if ($script:Info -and $script:Pc -and -not $script:LiveTimer.IsEnabled) { Update-Live; $script:LiveTimer.Start(); $script:AnimTimer.Start() }
  if (-not $script:Bg.Count) { $script:BgTimer.Stop() }
})
# Instant OS notifications for display/resolution changes and network connect/disconnect/IP changes
# v1.9 (random crashes): SystemEvents.DisplaySettingsChanged and NetworkChange fire on threads without a PowerShell runspace -
# a script block there ended the whole Dashboard (no try/catch helps, the block never starts), e.g. at a Wi-Fi change or a
# display that reconnects. A small C# class only counts the events; a timer on the window's thread does the work.
if (-not ('PswDashEvents.Watch' -as [type])) { try { Add-Type -TypeDefinition @'
using System; using System.Threading;
namespace PswDashEvents { public static class Watch {
  public static int Display, Network; static bool started;
  public static void Start() { if (started) return; started = true;
    Microsoft.Win32.SystemEvents.DisplaySettingsChanged += delegate { Interlocked.Increment(ref Display); };
    System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += delegate { Interlocked.Increment(ref Network); };
    System.Net.NetworkInformation.NetworkChange.NetworkAvailabilityChanged += delegate { Interlocked.Increment(ref Network); }; } } }
'@ } catch { } }
$script:EvtSeen = @(0, 0)
try { [PswDashEvents.Watch]::Start() } catch { }
$script:EvtTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:EvtTimer.Interval = [TimeSpan]::FromMilliseconds(700)
$script:EvtTimer.Add_Tick({
  try {
    $d = [PswDashEvents.Watch]::Display; $n = [PswDashEvents.Watch]::Network
    if ($d -ne $script:EvtSeen[0]) { $script:EvtSeen[0] = $d; Update-WindowScale; if (Test-DashActive) { Start-DynRefresh } else { $script:DynPending = $true } }
    elseif ($n -ne $script:EvtSeen[1]) { $script:EvtSeen[1] = $n; if (Test-DashActive) { Start-DynRefresh } else { $script:DynPending = $true } }
  } catch { } })
$script:EvtTimer.Start()
$w.Add_ContentRendered({ $script:TWin = [int]((Get-Date) - $script:T0).TotalMilliseconds })
# v1.7 (black window, "Reading ..." for ever): the data is read at once - before, it started on ContentRendered,
# which never comes for the window hidden at sign-in (minimised, shown, hidden), so a later open showed an unpainted window.
# Weights of the real steps: cores 10, counters 15, the 8 info steps 60, pages filled + first live values 15.
$script:LoadProg = [hashtable]::Synchronized(@{ Info = 0; Text = 'Starting' }); $script:LoadShown = 0.0; $script:LoadDone = $false
function Get-LoadTarget {
  $p = 0.0; if ($script:Cores) { $p += 10 }; if ($script:Pc) { $p += 15 }
  $p += 60 * [Math]::Min(8, [int]$script:LoadProg.Info) / 8
  if ($script:Info -and $script:LiveTimer.IsEnabled) { $p += 15 }
  [Math]::Min(100, $p) }
# Normal priority: at Background the timer starved behind the pulse animations (software rendering) and stopped at 98 %
$script:LoadTimer = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Normal); $script:LoadTimer.Interval = [TimeSpan]::FromMilliseconds(30)
$script:LoadLast = Get-Date
$script:LoadTimer.Add_Tick({
  $target = Get-LoadTarget; $now = Get-Date; $dt = [Math]::Min(0.5, ($now - $script:LoadLast).TotalSeconds); $script:LoadLast = $now
  if ($target -gt $script:LoadShown) {   # eases towards the real value by elapsed time (about 0.25 s), never ahead of it
    $script:LoadShown = [Math]::Min($target, $script:LoadShown + [Math]::Max(12 * $dt, ($target - $script:LoadShown) * [Math]::Min(1, $dt / 0.25))) }
  $u.LoadBar.Width = 420 * $script:LoadShown / 100; $u.LoadPct.Text = '{0:0} %' -f $script:LoadShown
  $u.LoadStep.Text = if ($target -ge 100) { L 'Ready' } elseif ([int]$script:LoadProg.Info -ge 8) { L 'Reading live values' } else { L ([string]$script:LoadProg.Text) }
  if ($script:LoadShown -ge 99.5 -and -not $script:LoadDone) {
    $script:LoadDone = $true; $script:LoadTimer.Stop()
    $fade = New-Object System.Windows.Media.Animation.DoubleAnimation(1, 0, [TimeSpan]::FromMilliseconds(280))
    $fade.Add_Completed({ $u.LoadOverlay.Visibility = 'Collapsed' })
    $u.LoadOverlay.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade) } })
Start-Bg 'info' $InfoScript @($Data, $ChecksFile, $script:LoadProg)
Start-Bg 'counters' $CounterScript
Start-Bg 'cores' '(Get-CimInstance Win32_Processor | Measure-Object NumberOfCores -Sum).Sum'
$script:BgTimer.Start(); $script:LoadTimer.Start()
# v1.6: closing the window keeps the Dashboard running in the notification area (live checks and
# notifications go on); Exit in the tray menu ends it
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
# v1.9: an error in a tray-menu handler (WinForms) is logged and the Dashboard goes on - before the WinForms error window or the end
try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException) } catch { }
try { [System.Windows.Forms.Application]::add_ThreadException({ param($s, $e)
  try { New-Item -ItemType Directory -Force (Split-Path $script:ErrLog) | Out-Null
        Add-Content -LiteralPath $script:ErrLog -Value ('{0:yyyy-MM-dd HH:mm:ss} tray {1}' -f (Get-Date), $e.Exception.ToString()) -Encoding UTF8 } catch { } }) } catch { }
$script:ReallyExit = $false
if (-not ('PswWin32' -as [type])) {
  try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PswWin32 {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
}
'@
  } catch { }
}
function Show-Dash([string]$PageName = '') {
  Set-DashPriority $true
  if (-not $script:Pc -and -not $script:Bg.ContainsKey('counters')) { Start-Bg 'counters' $CounterScript }
  $w.Show()
  $hwnd = [IntPtr]::Zero
  try { $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($w)).Handle } catch { }
  if ($w.WindowState -eq 'Minimized') {
    $w.WindowState = 'Normal'
    if ($hwnd -ne [IntPtr]::Zero) { try { [void][PswWin32]::ShowWindow($hwnd, 9) } catch { } }
  }
  if ($PageName) { Show-Page $PageName }
  if ($hwnd -ne [IntPtr]::Zero) {
    try { [void][PswWin32]::BringWindowToTop($hwnd); [void][PswWin32]::SetForegroundWindow($hwnd) } catch { }
  }
  [void]$w.Activate(); $w.Topmost = $true
  $w.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{ $w.Topmost = $false }) | Out-Null
  if ($script:Info) { try { Update-Live } catch { }; foreach ($tk in 'cpu','gpu','ram','temp') { Redraw-Tile $tk }; $script:DynPending = $false; Start-DynRefresh -ForceLive } }
$w.Add_StateChanged({
  $active = Test-DashActive
  Set-DashPriority $active
  if ($active -and $script:Info) { try { Update-Live } catch { }; foreach ($tk in 'cpu','gpu','ram','temp') { Redraw-Tile $tk }; if ($script:DynPending) { $script:DynPending = $false; Start-DynRefresh -ForceLive } }
})
function Exit-Dash { $script:ReallyExit = $true; $w.Close() }
if (-not $SelfTest) {
  # Windows only shows notifications of a registered app id: the Dashboard runs as 'PSWloader.Windows' (own taskbar entry),
  # so that id gets a name and an icon here (per user, no admin rights) - without it the notifications were dropped silently
  try { $ak = 'HKCU:\Software\Classes\AppUserModelId\PSWloader.Windows'; if (-not (Test-Path $ak)) { New-Item -Path $ak -Force | Out-Null }
        Set-ItemProperty -Path $ak -Name DisplayName -Value 'PSWloader' -Type String
        if (Test-Path "$Data\icons\psw-dashboard.ico") { Set-ItemProperty -Path $ak -Name IconUri -Value "$Data\icons\psw-dashboard.ico" -Type String } } catch { }
  $script:Tray = New-Object System.Windows.Forms.NotifyIcon
  $ti = "$Data\icons\psw-dashboard.ico"; $script:Tray.Icon = if (Test-Path $ti) { New-Object System.Drawing.Icon($ti) } else { [System.Drawing.SystemIcons]::Information }
  $script:Tray.Text = 'PSWloader Dashboard'
  $cm = New-Object System.Windows.Forms.ContextMenuStrip
  [void]$cm.Items.Add((L 'Open Dashboard'), $null, [EventHandler]{ Show-Dash })
  [void]$cm.Items.Add((L 'Health'), $null, [EventHandler]{ Show-Dash 'Health' })
  [void]$cm.Items.Add('-')
  [void]$cm.Items.Add((L 'Exit'), $null, [EventHandler]{ Exit-Dash })
  $script:Tray.ContextMenuStrip = $cm
  $script:Tray.Add_MouseClick([System.Windows.Forms.MouseEventHandler]{ param($s, $e) if ($e.Button -eq 'Left') { Show-Dash } })
  $script:Tray.Add_BalloonTipClicked([EventHandler]{ Show-Dash 'Health' })
  $script:Tray.Visible = $true
}
$script:ShowTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:ShowTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:ShowTimer.Add_Tick({ if ($script:ShowEvt.WaitOne(0)) {
    $op = Take-OpenPage; Show-Dash $op   # v1.9: a second start or another program may name a page
    if ($op -eq 'Updates') {
      $rs = Restore-UpdState
      if (-not $rs) { if ($script:Info) { Find-Update } else { $script:UpdAutoFind = $true } }
    } } }); $script:ShowTimer.Start()
$w.Add_Closing({ param($s, $e)
  if (-not $script:ReallyExit -and -not $SelfTest) {
    $e.Cancel = $true; $w.Hide(); Set-DashPriority $false
    $k = 'HKCU:\Software\PSWloader'
    if (-not (Get-ItemProperty -Path $k -Name DashboardTrayHint -ErrorAction SilentlyContinue)) {
      $script:Tray.ShowBalloonTip(6000, (L 'PSWloader keeps running'), (L 'The Dashboard checks PSWloader in the background and tells you about problems. Open or exit it here.'), 'Info')
      try { if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }; Set-ItemProperty -Path $k -Name DashboardTrayHint -Value 1 -Type DWord } catch { } } } })
$w.Add_Closed({
  $script:LiveTimer.Stop(); $script:AnimTimer.Stop(); $script:DynTimer.Stop(); $script:BgTimer.Stop(); $script:ShowTimer.Stop()
  if ($script:Tray) { $script:Tray.Visible = $false; $script:Tray.Dispose() }
  Dispose-Counters $script:Pc
  try { if ($script:DynRunspace) { $script:DynRunspace.Close(); $script:DynRunspace.Dispose(); $script:DynRunspace = $null } } catch { }
  $w.Dispatcher.InvokeShutdown()
  try { $script:EvtTimer.Stop(); $script:UpdTimer.Stop() } catch { } })
Set-PswDarkTitle $w
if ($SelfTest) {
  $script:TestTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:TestTimer.Interval = [TimeSpan]::FromSeconds(8)
  $script:TestTimer.Add_Tick({ $script:TestTimer.Stop(); $c = $w.Content
    $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]($c.ActualWidth * 2), [int]($c.ActualHeight * 2), 192, 192, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($c); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($SelfTest); $enc.Save($fs); $fs.Close()
    "window after $($script:TWin) ms, data after $($script:TData) ms, cores $($script:Info.Cores), counters $([bool]$script:Pc), disks $(@($script:Info.Disks).Count), net $($script:Info.Net)" | Set-Content "$SelfTest.txt"
    $w.Close() })
  $script:TestTimer.Start()
}
# v1.6: own message loop instead of ShowDialog so closing can hide the window into the tray without ending the process
$w.Show()
[System.Windows.Threading.Dispatcher]::Run()
