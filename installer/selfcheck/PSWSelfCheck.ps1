<#
PSWSelfCheck.ps1 v1.15.4 (v1.15.4: the registry keys of every USB 3 host controller (MSI limit, CPU affinity); v1.15.3: the graphics driver's start logs in full - every start record of the driver (dev\kmd-startrecord-*.txt, params-bc250kmd.txt cuts them to "...") and its log ring files Logs\ring-*.log (dev\kmd-ring), which hold the early lines such as why a PS5 Pro did not load the Viola firmware; v1.15.2: HDMI sound - a display without speakers is no finding any more, only real faults of the HDMI audio path are; v1.15.1: the drive read/write test gets its random seed again - the assignment sat inside a comment; v1.15: PS5 Pro GPU check - Viola firmware and 60 compute units; v1.14: dedicated HDMI audio check (controller, codec, graphics driver audio start, HDMI output, audio services); v1.13: Free space and Network carry fix keys for troubleshooting (freespace, network), no "Troubleshooting does ..." sentences in the findings; v1.12: -ChecksOnly reports each finished check to dashboard\check-progress.txt; v1.11: checks.json carries the drive read/write results for the Dashboard, Network check names Wi-Fi/Ethernet; v1.10: read/write check of every drive; v1.7: -ChecksOnly [-ResultFile] for the PSWloader Dashboard; v1.6: console identity, ps5pwr live log, driver parameters, start history, summary.json, anonymized zip; v1.5: -Gui - window in the PSWloader look with progress, then Open folder / Open an issue on GitHub; Start menu "PSWloader Support"; v1.4: NVMe of any vendor; v1.3: SetupComplete and specialize logs; v1.2: memory integrity / VBS state in the summary) - collects everything support needs into one zip.
Writes C:\PSWloader\selfcheck\results\PSW-selfcheck-<yyyy-MM-dd_HH-mm-ss>.zip and opens the folder.
Read-only on the system; the only change is a temporary drive letter for the EFI system partition (removed again).
Run as administrator (PSWSelfCheck.cmd does that).
#>
param([switch]$NoExplorer, [switch]$Gui, [string]$ProgressFile = '', [string]$Preview = '', [switch]$ChecksOnly, [string]$ResultFile = '', [switch]$SilentDiag, [string]$DiagTrigger = 'manual_selfcheck', [switch]$NoDiagUpload, [switch]$SkipDriveBench, [switch]$OneTimeDiag, [string]$DiagResultFile = '', [string]$PullId = '')
if ($OneTimeDiag) { $SilentDiag = $true; $NoExplorer = $true; $DiagTrigger = 'one_time' }
if ($SilentDiag) { $NoExplorer = $true }
$script:DiagCollectLock = ''
if ($SilentDiag -and -not $OneTimeDiag -and $DiagTrigger -in 'health_check', 'remote_pull') {
  try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
  $lockDir = "$env:ProgramData\PSWloader\logs"
  $lockName = if ($DiagTrigger -eq 'remote_pull') { 'diag-pull.lock' } else { 'diag-collect.lock' }
  $lockPath = Join-Path $lockDir $lockName
  try {
    New-Item -ItemType Directory -Force -Path $lockDir | Out-Null
    if (Test-Path -LiteralPath $lockPath) {
      $li = Get-Item -LiteralPath $lockPath -ErrorAction SilentlyContinue
      if ($li -and ((Get-Date) - $li.LastWriteTime).TotalMinutes -lt 15) {
        $lpid = 0; $rawPid = (Get-Content -LiteralPath $lockPath -Raw -ErrorAction SilentlyContinue)
        if ($rawPid -and [int]::TryParse($rawPid.Trim(), [ref]$lpid) -and $lpid -gt 0 -and $lpid -ne $PID) {
          if (Get-Process -Id $lpid -ErrorAction SilentlyContinue) { exit 0 }
        }
      }
    }
    Set-Content -LiteralPath $lockPath -Value "$PID" -Encoding ASCII -Force -ErrorAction SilentlyContinue
    $script:DiagCollectLock = $lockPath
  } catch { }
}
# v1.5: progress for the window - "<percent><TAB><text>" per line, "ZIP<TAB><path>" at the end
function Prog([int]$Pct, [string]$Text) { if ($ProgressFile) { try { Add-Content -LiteralPath $ProgressFile -Value "$Pct`t$Text" -Encoding UTF8 } catch { } } }
if ($ChecksOnly -and -not $ProgressFile) { $ProgressFile = "$env:ProgramData\PSWloader\dashboard\check-progress.txt" }   # v1.12: the Dashboard colours each check as soon as it is done
if ($ProgressFile -and -not $Gui) { try { [IO.File]::WriteAllText($ProgressFile, '') } catch { } }   # v1.8: every run starts its progress file empty (the Dashboard reads it)

if ($Gui -or $Preview) {
  # the window (same look as the PSWloader windows); the collection runs as a hidden child process of this script
  if (-not $Preview -and -not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try { Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Gui" } catch { }
    exit 0
  }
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
            $png = 'iVBORw0KGgoAAAANSUhEUgAAADAAAAAwCAYAAABXAvmHAAAMDklEQVR42t1af3BV5Zl+3vf7zr333B8JIRCw0NgEKoqLU5GlSMvGCkxr1e6Ukqwzu+7MTp11rJWxnaWuxhqoYmvtrFM73V233dmhnZ2xCWPX6Uor/QFUViIrLquCC0JQFDSQhCQ3995zz/m+790/zk1ASkJucDtbz8z95853znme93t/PO/7HUK1V0cHt165gbrayI7+tfyRtxeQ0CdF3LWA/JEIPkxwdQD8ypKSgE8T4S2AXiXi3UKy6/l75h4cfUZrp6iu/RsEGze6auBQNWtbO4VHgS976Ngc5am1gKwR55YoL5UGMcQZiDUQsYBI5U4CkQIpDWINiIONgiIxvwjQUzayW7rvbzw+RqSNHAB5/wh0CGMjOQBY8eAbTS6R+Arg/lIlc7ViQ7iwBCfWQSBEoPi5dM6zRQCICAQEYlLMCR+kErDl/BDAP+IwfOy5r3/k6LnvvCgCFYvYa/76Cc9vvvFrwrxeeelaGwzDiTUAEUH4dwFf6BIRkANEmJRWqRrYqDhEzj1a6nnm23v/6fZo9N1TJtDSsV3v3Pgps+wbRxapZOqHKpldaktDcGINAap60BORgWVSWvm1sOWRPbYc3Nb9wLxXRjFUTaClQ/TOjWSWbeppU57/z6x01gR5QyAFer+A/y4PgVidymlnzYiNSl/sbm/uHMUyaQKjNyzf1HOXSuUed1EAZyNLxAq/h0vEWVaeYi8FG+TXPd/e/L3xSNBE4HW67nETDFuII4AYv9dLHIhFp2qUKZ4elwSdL2Cv3XRkrU7VdtlywUIc/5+5zKTinJ1KZpQJhlp3t8/bcm5g85n6FOf4pZsOLWTP3+xM4ABHE4IXF/8mRlFZJ9UTICLAkTOBY8/fvHTToYVdbWQ7OoTPISB04MouuuaJFz1NyR+z8tLOhDK+2wggAvLSIC89muLPT5AUOJEFKW8SZM/Lgp0JhZWX1pT88TVPvOgduLKLAKExAq2d4K62Npvsq1/vZeoWmyBvxg9YAUiBvBTC3gMIew+AvBRA6r1WFgdKpCFRCaW39sAU+sCJ7JRIELEyQd54mbrFyb769V1tbba1M8ZO6BDGBsiKhw7PtTr1Ggg+nKHxczwBcDj1bAcKB38BAMgs+DQaPvMwBA5wsQogL43yiX04ufUemOET4GQO9dffi9yiL8AVBwDWVQcEWAsEJWWCK567f/7b2ADiFuxgEElE+h7t5zLijBsXvLPgZBb5V55Cft+TIC8J0knkX96CU9seAHv+GZIuQv/2byLqPwJOZODKIzi19V4UDv0SnJ4OOFP1PogzTvu5TET6HhBJC3YwAcDHNx2ZpVgfJlBGxGJCAunpOLX1bzH83z+B8msh1gCs4Yr9qF16G2as+jpcOAIXDOH4j9bChYVRVwZcBJDC7LU/gN+4FK40WOVOiBApCKRgnZn/Qvu8Xo4DQd+i/WlZJ9ZOKA8IgDPwGz8OsWEsABD/x+npGNrzQ5ze9Tg4kYPy65GYtTAGqTxALMAexEbo/be7UO49AE7VVLkTRE6s1f60LEPfciYLkWsVG8oFtQ0puPIIMld8FnWfuAuueBoYjXVnwX4dBp57DEMv/gvYr8WMlfcjcckiuGAotrRYkJeCC4bQ+9SXEA2+BUpkAWercyUbCsi1AoBa9vCx+QQ8CGc9QHgS9wMuQuajK+GCQQRv7o5BVLIL6SSKh38DnZuNzGWr4c9dgmLPTrhiP0inAGdAOglb7EPpzW5kF3wGnMzEOzGJekkAw1kSoGHuyq/+RDWu+vIanciusbbsaLLqUgCxZWTmr4IZehvl43vPkKg0L4XDv4ZX14R00wokL7kKxdd/CVceAakkIAbkpWGG30ZwYh+yl98Y1wlnJ0VC4JxOZDy40itqzvVfvVN5iaudDR1NVu8QVWqZReay1SifPIjw5H5QIlPxdQWIQ/Hwr5GcdSXSzSuQmLkAhYO/gNio0pUZkJdB1H8YYd8hZK+46Uzfc2ESjnWSbWT6VOOqu9uJ1Zw4mKrQPERxsSJG5qOrERzfi2igB+RlYnDsQUyA0pEdSM1djHTTn8CruxSFgz+PBRhzpdhlEPbuhxk6gezlN0KcqVT1iXMJsSI4E6m519/9IBGycA5VizYiwFmQTiIzfyWKR3fB5E+APD8moZNw5WGU3vgPpBqXIt20AjrbEJNgHUMRB0pkUT7+ElwwjMxlqyAmmtiWEuskcU6pD6+8+yEAusoG/70kbARO1SDd3ILi67+CKw6AdDLOOtqHHTmJ8vGXkG5uQbpxGTiVQ+Hgs/GaMdmRRemNXSCVRLrpkxBTGl+KjRpaRDMRUlMTWWddrCBhAbrmQ5i99gfQNR+C2LBSvAw4VYvyOy+jdPQ5iCmjdvGtqF95H8QEZ0CKBSdzGH65C7bYD7A38WBCHIiQep+bFImtOmHjFvv3mPUvYs4DACyC4KKbLWdBng9b6MM7XbchGjwGUok4rbKCC4aRnL0I6aYVIJ3C8Mud6Nu2Ma4Lo7tPCq6cR+6qtVDp+lh2TESHGCIIGMAgMeOMLphC56eTcFER7/70TkQDR8HJXCWdakhYhK6ZjYabHoWuuxT5Az9D37MPxMWr4so0qqWu/nNMu/YOuDAfy/MJOjViBoBBJsIxYg0QZCrgwRoigt6n16F8Yh84VVupqgpiyuBkFrM+912k5i5B4dA2nNr6tbhokRq73xYHkLn8s5jx6W9AomAy4zgh1iDCMXaCV4kVBFUSkLhhI5XAqWfWo9TzW7BfN6Y44QyIGA03/x3SzStQPLoLJ3/2lTjPV3QR2IMrnYbf9Ak03PQdiI3i/y8QCQIIsYITvMrMdnelk6JqghUQcCKLvm0dGHnt38Hp+orl4wIlNsLMG76JzIIbEBzfh96n18EF+YrfV8AHQ0hechVm/enjoErGmmQ8EkTAbHezE2+HCYsBk+Jq8HN6Ovp3fBvD//WvZzUosQ1cWMCM1R2o+difIeo7hN6n74LNvwtKpON1rCHlEXjTP4LZn/97cDIHMeVJT26YFJuwGDjxdnD3fY2HAdnLCV8EsJNxHfJ8DOx4FIPd/1hxGzuWGVxpCNNb/ga1f/xXKPcewLs/vRNh3xFQMlexsIZEJajMDMxe8w9QuVmQsHiB1Pse21lO+ALI3u77Gg/HlIW7SCXogrMPiVvKwv9sxcBvHwOnpp1Jg6zgSgOYtvwO1F17B1wwhL5fPYjg+EtQfu1YbIgtgz0fsz7/fSTq50PK+UmDH+vKVIIg3DXW0DiYJ01pcIRJqQlJCADWKB17AaQTID47DQ6gZvFfoL5lPVxYgC32I+w9AOXXxcFJqrJThIbPfRepOVfDjjY6VYBnUsqUBkcczJMAwC0d2/UL7fN6nXWblV9DF3QjcUjMvAwSFiHiAGKYkZPILrwZM1ZviHtgZ6D8OuiaS+CCIRBriA3hTAkNNz6C9Lzr4EqnK4KuqtRhlV9DzrrNL7TP623p2K55J65zECFPzCOmlC8Qax53FzhuKXOL1iD3sVsgURliy8gt+gJm3vCtWP+MuZSH+k/dC69+HlxUBCcyaLjhW8guvBmu2D+lsQqxZlPKFzwxj0CEduI6R2fPRJdvOnqfl63fFI70GRrXPJXBlvIQ9r4GAEjMuiJ2k7M7qspgy5WGEPa9Dl07F17tHLhyfkpzYhFnEtkZOhrpb3++venhUcyjb6PWzi7uOd3Myf6Z3SqZXmyCvJ1wOieIdT8AiUqVDErnrdSsU/EUY1ShTmHcrlM5ZcvFl8r1p5Y11/W4rrZWB9BoE0+ycH+r7L19SWSkfKuzUZF1gsafA8aDO4mKkKhYsTqdV3BBLFw4UglknpLYYp0gZ6OikfKte29fEi3c3yoAyQdrvA4AXW1kWzpE726ft8UGw+u0X6PA7HDRHc8UZS6z036NssHwut3t87a0dIg+99Dvg3fE9Id2yDduVO3cSKalY7vubm/utEFxuTPhHi9Tr4kVCcRM7chlImcXQ6zIy9RrZ8I9Niguj8FvHxc8AEzoEm/u3OxaO0Vt+9L0dxuaF2zWuUvLUOoanaxJi41IYnUmBKGLOOh2TEppfxqL2CFE5YeCnme++J/fWf1Oa6eorV9umvpB9wfiU4Oz1/7hfuzxnt34//W5zf8CYLHGjH9Kfw4AAAAASUVORK5CYII='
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
  $issues = 'https://github.com/mr-Native/PSWloader/issues/new'
  $root = [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#161A22" Width="780" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Grid.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Semibold, Microsoft YaHei UI"/><Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Height" Value="38"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="20,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="8" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#2B3140"/><Setter TargetName="B" Property="BorderBrush" Value="#454F63"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.82"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="PrimBtn" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" CornerRadius="8" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#4B8FF7"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="#2E6FD8"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Grid.Resources>
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Grid.Row="0" Margin="34,28,34,24">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,16"><Grid Width="28" Height="28"><Border CornerRadius="14" Background="#3B86E0"/><Path Data="M9.2,8.4 L14.5,14 L9.2,19.6 M15.0,8.4 L20.3,14 L15.0,19.6" Stroke="#1E1E1E" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Grid><TextBlock Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" FontSize="18"><Run Text="PSW" Foreground="#F3F3F3"/><Run Text="loader" Foreground="#3B86E0"/></TextBlock></StackPanel>
    <TextBlock x:Name="Head" Text="Checking PSWloader" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="22" Foreground="#F3F5F8" Margin="0,0,0,6"/>
    <TextBlock x:Name="Sub" Text="PSWloader checks the drivers and settings and collects the logs into a support zip. This takes one to two minutes." FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="14" Foreground="#949DAB" Margin="0,0,0,20" TextWrapping="Wrap"/>
    <Grid Margin="0,0,0,18">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="64"/></Grid.ColumnDefinitions>
      <Border Height="8" CornerRadius="4" Background="#252C3A" VerticalAlignment="Center"><Grid x:Name="Track" ClipToBounds="True"><Border x:Name="Bar" HorizontalAlignment="Left" Width="0" CornerRadius="4" Background="#3B82F6"/></Grid></Border>
      <TextBlock x:Name="Pct" Grid.Column="1" Text="0 %" FontFamily="Segoe UI Semibold, Microsoft YaHei UI" FontSize="15.5" Foreground="#F3F5F8" HorizontalAlignment="Right" VerticalAlignment="Center"/>
    </Grid>
    <Border x:Name="List" Background="#12151C" BorderBrush="#232936" BorderThickness="1" CornerRadius="10" Padding="16,12" Height="210">
      <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="Steps"/></ScrollViewer>
    </Border>
  </StackPanel>
  <Border Grid.Row="1" Background="#11141B" BorderBrush="#232936" BorderThickness="0,1,0,0" Padding="34,16,34,18">
    <StackPanel Orientation="Horizontal">
      <Button x:Name="Folder" Style="{StaticResource PrimBtn}" Content="Open folder" Background="#3B82F6" Foreground="#FFFFFF" BorderBrush="#4E92F9" BorderThickness="1" IsEnabled="False"/>
      <Button x:Name="Issue" Style="{StaticResource Btn}" Content="Open an issue on GitHub" Background="#222733" Foreground="#F3F5F8" BorderBrush="#333B4B" BorderThickness="1" Margin="10,0,0,0" IsEnabled="False"/>
      <Button x:Name="Close" Style="{StaticResource Btn}" Content="Close" Background="#222733" Foreground="#F3F5F8" BorderBrush="#333B4B" BorderThickness="1" Margin="10,0,0,0" IsCancel="True" MinWidth="108"/>
    </StackPanel>
  </Border>
</Grid>
"@)
  $f = @{}; foreach ($n in 'Head','Sub','Track','Bar','Pct','Scroll','Steps','Folder','Issue','Close','List') { $f[$n] = $root.FindName($n) }
  $script:zip = ''; $script:shown = 0; $script:pct = 0; $script:checks = @()
  function New-Line([string]$Text) {
    $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,3.5,0,3.5'
    $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = '28'; $g.ColumnDefinitions.Add($c); $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
    $i = New-Object System.Windows.Controls.TextBlock; $i.FontFamily = 'Segoe MDL2 Assets'; $i.FontSize = 13; $i.VerticalAlignment = 'Center'
    $t = New-Object System.Windows.Controls.TextBlock; $t.Text = $Text; $t.FontSize = 14; $t.VerticalAlignment = 'Center'; [System.Windows.Controls.Grid]::SetColumn($t, 1)
    [void]$g.Children.Add($i); [void]$g.Children.Add($t); $g
  }
  function Set-Line($g, [int]$State) {   # 0 running, 1 done
    $i = $g.Children[0]; $t = $g.Children[1]
    if ($State -eq 0) { $i.Text = [char]0xE91F; $i.Foreground = '#3B82F6'; $t.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $t.Foreground = '#F3F5F8' }
    else { $i.Text = [char]0xE73E; $i.Foreground = '#45B97C'; $t.FontFamily = 'Segoe UI, Microsoft YaHei UI'; $t.Foreground = '#949DAB' }
  }
  function Set-Pct([int]$p) { $script:pct = $p; $f.Pct.Text = "$p %"; $w = $f.Track.ActualWidth; if ($w -le 0) { $w = 648 }; $f.Bar.Width = [Math]::Max(0, $w * $p / 100) }
  function Add-Lines([string[]]$Lines) {
    foreach ($ln in $Lines) {
      $p = $ln -split "`t", 2; if ($p.Count -lt 2) { continue }
      if ($p[0] -eq 'ZIP') { $script:zip = $p[1]; continue }
      if ($p[0] -eq 'CHECK') { $q = $ln -split "`t", 4; if ($q.Count -ge 4) { $script:checks += ,@([int]$q[1], $q[2], $q[3]) }; continue }
      if ($f.Steps.Children.Count) { Set-Line $f.Steps.Children[$f.Steps.Children.Count - 1] 1 }
      $g = New-Line $p[1]; Set-Line $g $(if ([int]$p[0] -ge 100) { 1 } else { 0 }); [void]$f.Steps.Children.Add($g); Set-Pct ([int]$p[0])
    }
    $f.Scroll.ScrollToEnd()
  }
  function Show-Checks {   # the results replace the step list: icon per state, name, explanation
    $f.Steps.Children.Clear(); $f.List.Height = [double]::NaN; $f.List.MaxHeight = 440   # results: as tall as needed, up to 440
    foreach ($c in ($script:checks | Sort-Object { - $_[0] })) {
      $g = New-Object System.Windows.Controls.Grid; $g.Margin = '0,4,0,4'
      foreach ($w in '28', '190', '*') { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
      $i = New-Object System.Windows.Controls.TextBlock; $i.FontFamily = 'Segoe MDL2 Assets'; $i.FontSize = 13; $i.Margin = '0,3,0,0'
      $i.Text = @([char]0xE73E, [char]0xE7BA, [char]0xE711)[$c[0]]; $i.Foreground = @('#45B97C', '#E5A43B', '#E5534B')[$c[0]]
      $n = New-Object System.Windows.Controls.TextBlock; $n.Text = $c[1]; $n.FontFamily = 'Segoe UI Semibold, Microsoft YaHei UI'; $n.FontSize = 14; $n.Foreground = '#F3F5F8'; [System.Windows.Controls.Grid]::SetColumn($n, 1)
      $d = New-Object System.Windows.Controls.TextBlock; $d.Text = $c[2]; $d.FontSize = 13.5; $d.TextWrapping = 'Wrap'; $d.Foreground = $(if ($c[0]) { '#C8D0DC' } else { '#949DAB' }); [System.Windows.Controls.Grid]::SetColumn($d, 2)
      [void]$g.Children.Add($i); [void]$g.Children.Add($n); [void]$g.Children.Add($d); [void]$f.Steps.Children.Add($g)
    }
    $f.Scroll.ScrollToHome()
  }
  function Set-Done {
    if ($script:zip -and (Test-Path -LiteralPath $script:zip)) {
      $mb = [math]::Round((Get-Item -LiteralPath $script:zip).Length / 1MB, 1)
      $np = @($script:checks | Where-Object { $_[0] -eq 2 }).Count; $nn = @($script:checks | Where-Object { $_[0] -eq 1 }).Count
      $f.Head.Text = if ($np) { "PSWloader check: $np problem$(if ($np -gt 1) { 's' }) found" } elseif ($nn) { "PSWloader check: $nn note$(if ($nn -gt 1) { 's' })" } else { 'PSWloader check: no problems found' }
      $diagIdUi = [string](Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name 'DiagnosticsId' -ErrorAction SilentlyContinue).DiagnosticsId
      $idNote = if ($diagIdUi) { "`nDiagnostics ID: $diagIdUi" } else { '' }
      $f.Sub.Text = "Support zip for an issue on GitHub:`n$($script:zip) ($mb MB)$idNote`nPersonal details (user and computer names, Wi-Fi names, MAC addresses, serial numbers) were removed from the files."
      if ($script:checks.Count) { Show-Checks }
      $f.Folder.IsEnabled = $true; $f.Issue.IsEnabled = $true; Set-Pct 100
    } else {
      $f.Head.Text = 'The support zip could not be created'
      $f.Sub.Text = 'Run C:\PSWloader\selfcheck\PSWSelfCheck.cmd as administrator to see the details.'
    }
  }
  if ($Preview) {
    Add-Lines @("5`tCollecting system information", "12`tCollecting PSWloader files and logs", "20`tReading devices and drivers", "30`tReading registry settings",
                "38`tReading boot configuration, disks and network", "46`tReading firmware logs", "55`tCollecting event logs", "68`tCollecting setup logs and crash dumps",
                "76`tReading scheduled tasks and processes", "82`tCreating the graphics report", "94`tCreating the zip file", "100`tDone")
    $script:checks = @(@(0, 'PSWloader', 'Version v1.4.3 is installed.'), @(0, 'Firmware', 'PSWloader v1.4.3 (r6.2.70)'), @(0, 'Driver signing', 'Secure Boot + Custom Kernel Signers (PS5-CKS-2026).'),
      @(0, 'Graphics driver', 'Running, version 40.7.216.1323.'), @(2, 'Wi-Fi driver', 'The device reports a problem (code 10). Restart Windows; if it stays, attach the zip to an issue.'),
      @(0, 'Bluetooth driver', 'Running, version 0.10.15.0.'), @(1, 'Crashes', 'Windows stopped with an error once in the last 7 days (log: C:\Windows\Minidump\122526-12515-01.dmp; support zip: windows\minidump\ & events\critical-drivers-and-crashes.txt).'), @(0, 'Free space', '182.4 GB free on C:.'))
    $f.Head.Text = 'PSWloader check: 1 problem found'; $f.Sub.Text = "Support zip for an issue on GitHub:`nC:\PSWloader\selfcheck\results\PSW-selfcheck-2026-11-26_15-00-00.zip (12.4 MB)`nPersonal details (user and computer names, Wi-Fi names, MAC addresses, serial numbers) were removed from the files."
    Show-Checks; $f.Folder.IsEnabled = $true; $f.Issue.IsEnabled = $true
    $root.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity)); $root.Arrange([System.Windows.Rect]::new($root.DesiredSize)); $root.UpdateLayout(); Set-Pct 100; $root.UpdateLayout()
    $bmp = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]($root.ActualWidth * 2), [int]($root.ActualHeight * 2), 192, 192, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($root); $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($Preview); $enc.Save($fs); $fs.Close(); exit 0
  }
  $pf = Join-Path $env:TEMP "psw-selfcheck-progress-$PID.txt"; Set-Content -LiteralPath $pf -Value '' -NoNewline
  $child = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -NoExplorer -ProgressFile `"$pf`""
  $w = New-Object System.Windows.Window
  $w.Title = 'PSWloader Support'; $w.Content = $root; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'CanMinimize'; $w.WindowStartupLocation = 'CenterScreen'
  $f.Folder.Add_Click({ Start-Process explorer.exe "/select,`"$($script:zip)`"" })
  $f.Issue.Add_Click({ Start-Process $issues })
  $f.Close.Add_Click({ $w.Close() })
  $timer = New-Object System.Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(300)
  $timer.Add_Tick({
    try { $fs = [IO.File]::Open($pf, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
          $all = @(($sr.ReadToEnd() -split "`r?`n") | Where-Object { $_ -ne '' }); $sr.Close()
          if ($all.Count -gt $script:shown) { Add-Lines $all[$script:shown..($all.Count - 1)]; $script:shown = $all.Count } } catch { }
    if ($child.HasExited) { $timer.Stop(); Set-Done; Remove-Item -LiteralPath $pf -Force -ErrorAction SilentlyContinue }
  })
  $w.Add_ContentRendered({ Set-Pct 0; $timer.Start() })
  Set-PswDarkTitle $w; [void]$w.ShowDialog()
  exit 0
}
$ErrorActionPreference = 'Continue'
# Capture original Windows UI locale, then force invariant English for all collected logs & reports
$script:OrigUiCulture = try { (Get-UICulture).Name } catch { '' }
$script:OrigCulture = try { (Get-Culture).Name } catch { '' }
try {
  $enUs = [Globalization.CultureInfo]::GetCultureInfo('en-US')
  [Threading.Thread]::CurrentThread.CurrentCulture = $enUs
  [Threading.Thread]::CurrentThread.CurrentUICulture = $enUs
} catch { }
$Ver = '1.4'
$Stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$Base = 'C:\PSWloader\selfcheck\results'
$Work = Join-Path $Base "PSW-selfcheck-$Stamp"
if ($ChecksOnly) { $Work = Join-Path $env:TEMP "psw-checks-$PID" }   # v1.7: checks only (Dashboard) - temp work folder
elseif ($SilentDiag) { $Work = Join-Path $env:TEMP "psw-diag-$Stamp-$PID" }
$Zip = "$Work.zip"
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$Log = Join-Path $Work 'selfcheck.log'
function L([string]$m) { $l = '{0:HH:mm:ss} {1}' -f (Get-Date), $m; Add-Content -Path $Log -Value $l; Write-Host $l }
function Out-Txt([string]$Name, $Data) { $Data | Out-String -Width 400 | Set-Content -Path (Join-Path $Work $Name) -Encoding UTF8 }
function Step([string]$Name, [scriptblock]$Do) {
  try { & $Do; L "ok    $Name" } catch { L "error $Name : $($_.Exception.Message)" }
}
function Copy-IfThere([string]$Src, [string]$DstDir) {
  if (Test-Path -LiteralPath $Src) {
    New-Item -ItemType Directory -Force -Path $DstDir | Out-Null
    Copy-Item -LiteralPath $Src -Destination $DstDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
L "PSWSelfCheck $Ver  admin=$admin  output=$Zip"

Prog 3 'Checking PSWloader'
# 0. v1.5: PSWloader check - state 0 ok, 1 note, 2 problem; checks.txt in the zip, CHECK lines for the window
$Checks = New-Object System.Collections.Generic.List[object]
$script:DriveCheck = @()   # v1.11: drive read/write results for checks.json (Dashboard Storage)
function Chk([int]$State, [string]$Name, [string]$Detail, [string]$Fix = '') {   # v1.7: $Fix = what Dashboard troubleshooting can do
  $Checks.Add([pscustomobject]@{ State = $State; Name = $Name; Detail = $Detail; Fix = $Fix })
  if ($ProgressFile) { try { Add-Content -LiteralPath $ProgressFile -Value "CHECK`t$State`t$Name`t$Detail" -Encoding UTF8 } catch { } }
}
# v1.10: read/write check of every drive. Writes a random pattern in 16 MiB blocks unbuffered into a hidden file,
# flushes it to the drive (timed with the writes), reads it back unbuffered and compares every byte; only the I/O calls are timed.
# The file is opened DELETE_ON_CLOSE, so Windows removes it even if the check is killed. (Write-through gives the same
# numbers; 16 MiB blocks read faster than 4 MiB blocks on NVMe.)
$PswDriveTestCs = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class PswDriveTest {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteFile(IntPtr h, IntPtr b, uint n, out uint done, IntPtr o);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(IntPtr h, IntPtr b, uint n, out uint done, IntPtr o);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetFilePointerEx(IntPtr h, long d, out long np, uint m);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetEndOfFile(IntPtr h);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool FlushFileBuffers(IntPtr h);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr VirtualAlloc(IntPtr a, UIntPtr s, uint t, uint p);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool VirtualFree(IntPtr a, UIntPtr s, uint t);
  public class Result { public int Error; public string Stage = ""; public long Written; public long ReadBack; public double WriteSec; public double ReadSec; public double WritePeakMedMBs; public double ReadPeakMedMBs; public long BadOffset = -1; }
  static void Fill(long[] w, long block, long seed) {
    ulong x = ((ulong)seed ^ ((ulong)(block + 1) * 0x9E3779B97F4A7C15UL)) | 1UL;
    for (int i = 0; i < w.Length; i++) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; w[i] = (long)x; }
  }
  static double TrimmedRate(List<double> rates, double fallbackMBs) {
    if (rates == null || rates.Count < 4) return fallbackMBs;
    List<double> warm = new List<double>(rates.Count - 1);
    for (int i = 1; i < rates.Count; i++) warm.Add(rates[i]);
    warm.Sort();
    int lo = warm.Count / 3;
    int hi = warm.Count - 1;
    if (hi < lo) hi = lo;
    return warm[(lo + hi) / 2];
  }
  public static Result Run(string path, long maxBytes, int maxWriteMs, long seed) {
    return Run(path, maxBytes, maxWriteMs, seed, 16);
  }
  public static Result Run(string path, long maxBytes, int maxWriteMs, long seed, int blockMB) {
    Result r = new Result();
    int blkMB = blockMB < 4 ? 4 : (blockMB > 64 ? 64 : blockMB);
    int Block = blkMB << 20;
    // GENERIC_READ|GENERIC_WRITE, CREATE_NEW, NO_BUFFERING|DELETE_ON_CLOSE|HIDDEN
    IntPtr h = CreateFileW(path, 0xC0000000, 0, IntPtr.Zero, 1, 0x20000000 | 0x04000000 | 0x2, IntPtr.Zero);
    if (h == new IntPtr(-1)) { r.Error = Marshal.GetLastWin32Error(); r.Stage = "open"; return r; }
    IntPtr buf = VirtualAlloc(IntPtr.Zero, (UIntPtr)(uint)Block, 0x3000, 4);
    long[] w = new long[Block / 8], c = new long[Block / 8];
    List<double> wRates = new List<double>(), rRates = new List<double>();
    Stopwatch sw = new Stopwatch();
    Stopwatch blkSw = new Stopwatch();
    try {
      long np;
      long preallocBytes = maxBytes <= (256L << 20) ? maxBytes : Math.Min(maxBytes, (long)Block * 8L);
      preallocBytes = (preallocBytes / Block) * Block;
      if (preallocBytes >= Block) {
        if (SetFilePointerEx(h, preallocBytes, out np, 0)) SetEndOfFile(h);
        SetFilePointerEx(h, 0, out np, 0);
      }
      for (long b = 0; (b + 1) * Block <= maxBytes && sw.ElapsedMilliseconds < maxWriteMs; b++) {
        Fill(w, b, seed); Marshal.Copy(w, 0, buf, w.Length);
        uint done; blkSw.Restart(); sw.Start(); bool ok = WriteFile(h, buf, (uint)Block, out done, IntPtr.Zero); sw.Stop(); blkSw.Stop();
        if (!ok || done != Block) { r.Error = ok ? 112 : Marshal.GetLastWin32Error(); r.Stage = "write"; break; }
        r.Written += Block;
        double bs = blkSw.Elapsed.TotalSeconds;
        if (bs > 0.0001) wRates.Add((Block / 1e6) / bs);
      }
      if (r.Error == 0 && r.Written > 0 && preallocBytes > r.Written) {
        if (SetFilePointerEx(h, r.Written, out np, 0)) SetEndOfFile(h);
      }
      double writeIoSec = sw.Elapsed.TotalSeconds;
      if (r.Error == 0 && r.Written > 0) { sw.Start(); bool fl = FlushFileBuffers(h); sw.Stop(); if (!fl) { r.Error = Marshal.GetLastWin32Error(); r.Stage = "write"; } }
      r.WriteSec = sw.Elapsed.TotalSeconds;
      double flushSec = r.WriteSec - writeIoSec;
      if (r.WriteSec > 0 && r.Written > 0) {
        double wTotal = (r.Written / 1e6) / r.WriteSec;
        r.WritePeakMedMBs = (flushSec > 0.15 && flushSec > writeIoSec * 0.25) ? wTotal : TrimmedRate(wRates, wTotal);
      }
      if (r.Error != 0 || r.Written == 0) return r;
      SetFilePointerEx(h, 0, out np, 0); sw.Reset();
      for (long b = 0; b * Block < r.Written; b++) {
        uint done; blkSw.Restart(); sw.Start(); bool ok = ReadFile(h, buf, (uint)Block, out done, IntPtr.Zero); sw.Stop(); blkSw.Stop();
        if (!ok || done != Block) { r.Error = ok ? 38 : Marshal.GetLastWin32Error(); r.Stage = "read"; break; }
        double bs = blkSw.Elapsed.TotalSeconds;
        if (bs > 0.0001) rRates.Add((Block / 1e6) / bs);
        Marshal.Copy(buf, c, 0, c.Length); Fill(w, b, seed);
        for (int i = 0; i < w.Length; i++) if (c[i] != w[i]) { r.BadOffset = b * Block + i * 8L; break; }
        r.ReadBack += Block;
        if (r.BadOffset >= 0) break;
      }
      r.ReadSec = sw.Elapsed.TotalSeconds;
      if (r.ReadSec > 0 && r.ReadBack > 0) {
        r.ReadPeakMedMBs = TrimmedRate(rRates, (r.ReadBack / 1e6) / r.ReadSec);
      }
    } finally { VirtualFree(buf, UIntPtr.Zero, 0x8000); CloseHandle(h); }
    return r;
  }
}
'@
Step 'pswloader check' {
  $vj = $null; if (Test-Path 'C:\ProgramData\PSWloader\version.json') { try { $vj = Get-Content 'C:\ProgramData\PSWloader\version.json' -Raw | ConvertFrom-Json } catch { } }
  $pfRoot = "$env:ProgramFiles\PSWloader"
  $missingMeta = New-Object System.Collections.Generic.List[string]
  foreach ($reqTool in @('PSWDashboard.ps1', 'PSWFix.ps1', 'PSWPowerApply.ps1', 'PSWUpdateRun.ps1', 'PSWSelfCheck.ps1', 'PSWDiagUpload.ps1', 'PSWOverlay.exe', 'PSWController.exe')) {
    if (-not (Test-Path -LiteralPath (Join-Path $pfRoot $reqTool))) { $missingMeta.Add($reqTool) }
  }
  $dashRunVal = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'PSWloader Dashboard' -ErrorAction SilentlyContinue).'PSWloader Dashboard'
  if (-not $dashRunVal) { $missingMeta.Add('Dashboard autostart entry') }
  if (-not $vj) {
    Chk 1 'PSWloader' 'No version information found (C:\ProgramData\PSWloader\version.json). Run Troubleshoot to restore.' 'pswmeta'
  } elseif ($missingMeta.Count -gt 0) {
    Chk 1 'PSWloader' "Version $($vj.version) is installed, but core files are missing ($($missingMeta -join ', ')). Run Troubleshoot to restore." 'pswmeta'
  } else {
    Chk 0 'PSWloader' "Version $($vj.version) is installed."
  }
  # console identity (PS5 Linux board names, from the board id ps5pwr reads from the EMC); a PS5 Pro has the Viola GPU 13DA
  $pp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
  $script:Console = [ordered]@{ model = 'PlayStation 5'; chassis = ''; board = 'unknown'; boardId = ''; gddr6 = ''; gpu = '' }
  # v1.14.1: only the GPU IDs (the HDMI audio function 13EA matched 13xx too and turned a Pro into Fat/Slim)
  $gp = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_1002&DEV_13(FC|DB|DC|DA|F9|FA|FB|FE)' } | Select-Object -First 1
  if ($gp -and $gp.InstanceId -match 'DEV_(13[0-9A-F]{2})') { $script:Console.gpu = $Matches[1]; if ($Matches[1] -in @('13DA','13DC')) { $script:Console.model = 'PlayStation 5 (Pro)' } }
  if ($pp -and $pp.FanBoardId) {
    $raw = [uint64]$pp.FanBoardId; $be = [uint64]0; for ($i = 0; $i -lt 8; $i++) { $be = ($be -shl 8) -bor (($raw -shr (8 * $i)) -band 0xFF) }
    $a = $be -band [uint64]'0xFFFFFFFFFFFFFF00'; $b = $be -band [uint64]'0xFFFFFFFFFF00FF00'; $v = [int]$pp.FanGddr6Id -band 0xF
    $script:Console.boardId = '{0:x16}' -f $raw; $script:Console.gddr6 = '{0:x4}' -f [int]$pp.FanGddr6Id
    # v1.8 ("PlayStation 5 (Slim / Fat / Pro)"): the third byte of a retail board id (30 02 xx ...) is the chassis
    # generation - 1 = A, 2 = B, 3 = C (the three original "Fat" generations), 4 = D and later = Slim (PS5 Linux names its
    # tables A-/B-/D-Eiger/Denali the same way); the Pro is known by its GPU (Viola, 13DA)
    $prefix = [int](($be -shr 48) -band 0xFFFF)
    $gen = [int](($be -shr 40) -band 0xFF)
    if ($prefix -in @(0x3002, 0x6002) -and $gen -ge 1 -and $gen -le 9) {
      $script:Console.chassis = [string][char](64 + $gen)
      if ($prefix -eq 0x6002 -or $script:Console.gpu -in @('13DA','13DC')) { $script:Console.model = 'PlayStation 5 (Pro)' }
      else { $script:Console.model = if ($gen -le 3) { 'PlayStation 5 (Fat)' } else { 'PlayStation 5 (Slim)' } } }
    $mem = @{ 1 = 'Samsung'; 6 = 'Hynix'; 15 = 'Micron' }[$v]
    $script:Console.board = switch ($true) {
      ($prefix -eq 0x6002 -or $script:Console.gpu -in @('13DA','13DC')) { if ($mem) { "Trinity (PS5 Pro) $mem" } else { 'Trinity (PS5 Pro)' }; break }
      ($a -in [uint64]'0x2001010104010400', [uint64]'0x2001010104010500') { 'Sancarlo'; break }
      ($a -in [uint64]'0x3002010104010400', [uint64]'0x3002010104010500') { "A-Eiger $mem"; break }
      ($a -in [uint64]'0x3002010104030400', [uint64]'0x3002010104030500') { "A-Denali $mem"; break }
      ($b -in [uint64]'0x3002020101000400', [uint64]'0x3002020101000500') { "B-Eiger/Denali $mem"; break }
      ($b -in [uint64]'0x3002030101000400', [uint64]'0x3002030101000500') { "C-Eiger/Denali $mem"; break }
      ($b -in [uint64]'0x3002040101000400', [uint64]'0x3002040101000500') { "D-Eiger/Denali $mem"; break }
      ($b -in [uint64]'0x3002050101000400', [uint64]'0x3002050101000500') { "E-Eiger/Denali $mem"; break }
      default { 'unknown board' } }
  }
  $bn = if ($script:Console.board -eq 'unknown board') { "board not in the PS5 Linux list$(if ($script:Console.boardId) { " (id $($script:Console.boardId), GDDR6 $($script:Console.gddr6))" })" } else { "board $($script:Console.board)" }
  Chk 0 'Console' "$($script:Console.model)$(if ($script:Console.chassis) { ", chassis $($script:Console.chassis)" }), $bn$(if ($script:Console.gpu) { ", GPU $($script:Console.gpu)" })."
  if ([Environment]::ProcessorCount -lt 8) {
    Chk 2 'CPU cores' "Only $([Environment]::ProcessorCount) of 16 CPU cores active (stale Stage-2 flag on EFI partition - run Troubleshoot and restart)." 'cpuclamp'
  } elseif ([Environment]::ProcessorCount -lt 16) {
    Chk 1 'CPU cores' "$([Environment]::ProcessorCount) of 16 CPU threads active (check BCD numproc or Stage-2 EFI flags - run Troubleshoot)." 'cpuclamp'
  } else {
    Chk 0 'CPU cores' 'All 16 CPU threads (8 cores) are active.'
  }
  # v1.17.0 (PSWloader v1.3.3): PSWloader-only restart pending check (never triggered by Windows Updates or PendingFileRenameOperations,
  # and immune to RTC/NTP clock jumps across reboots). Checks ONLY:
  #   (1) volatile registry key HKLM:\SOFTWARE\PSWloader\PendingRestart (auto-cleared by the Windows kernel on every reboot), or
  #   (2) a PSWloader driver (bc250kmd/ps5pwr/ps5gbe/ps5wifi/mtkwlex/mtkwecx/ps5btx) actually reporting CM_PROB_NEED_RESTART (14) or CONFIGFLAG_REINSTALL (0x20).
  $pswRestartReasons = New-Object System.Collections.Generic.List[string]
  try {
    $prk = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\PendingRestart' -ErrorAction SilentlyContinue
    if ($prk) {
      $rTag = if ($prk.Reason) { [string]$prk.Reason } else { 'update' }
      $rVer = if ($prk.Version) { " ($($prk.Version))" } else { '' }
      $pswRestartReasons.Add("PSWloader $rTag$rVer")
    }
  } catch { }
  try {
    foreach ($svc in 'bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx') {
      foreach ($dv in @(Get-CimInstance Win32_PnPEntity -Filter "Service='$svc'" -ErrorAction SilentlyContinue)) {
        if ([int]$dv.ConfigManagerErrorCode -eq 14) { $pswRestartReasons.Add("$svc driver") }
        else {
          $cf = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($dv.PNPDeviceID)" -Name ConfigFlags -ErrorAction SilentlyContinue).ConfigFlags
          if ($null -ne $cf -and (([int]$cf) -band 0x20) -ne 0) { $pswRestartReasons.Add("$svc reinstall") }
        }
      }
    }
  } catch { }
  $script:RestartPending = ($pswRestartReasons.Count -gt 0)
  if ($script:RestartPending) { Chk 1 'Restart' ("PSWloader needs a restart to finish applying changes (" + ($pswRestartReasons -join ', ') + ').') 'restart' }
  else { Chk 0 'Restart' 'Nothing waits for a restart.' }
  # v1.7: hardware fingerprint - this Windows on another console (board, GPU) or with another internal SSD; the first check
  # with rights to write keeps the fingerprint, troubleshooting sets the console-specific parts up again and takes the new one
  $nvm = (Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -eq 'NVMe' } | Select-Object -First 1).FriendlyName
  $fp = [ordered]@{ board = $script:Console.boardId; gddr6 = $script:Console.gddr6; gpu = $script:Console.gpu; nvme = [string]$nvm }
  $hwf = "$env:ProgramData\PSWloader\dashboard\hardware.json"; $old = $null; New-Item -ItemType Directory -Force (Split-Path $hwf) -ErrorAction SilentlyContinue | Out-Null; try { $old = Get-Content $hwf -Raw | ConvertFrom-Json } catch { }
  if (-not $old) { try { $fp | ConvertTo-Json | Set-Content -LiteralPath $hwf -Encoding UTF8 -ErrorAction Stop } catch { } }
  else {
    $diff = @(foreach ($k in 'board', 'gpu', 'nvme') { if ([string]$old.$k -and [string]$fp[$k] -and [string]$old.$k -ne [string]$fp[$k]) { "$k $($old.$k) -> $($fp[$k])" } })
    if ($diff.Count) { Chk 2 'Hardware' ("This Windows was set up on other hardware (" + ($diff -join ', ') + ').') 'hardware' }
    else { Chk 0 'Hardware' 'Same console and SSD as at the installation.' }
  }
  # firmware / PSWloader.elf: BIOS version "PSWloader v1.2 (r5.28.14)"
  $bios = [string](Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion
  $rev = { param($t) if ($t -match 'r(\d+)\.(\d+)\.(\d+)') { [int]$Matches[1] * 1000000 + [int]$Matches[2] * 1000 + [int]$Matches[3] } }
  $need = if ($vj -and $vj.minFirmware) { & $rev ([string]$vj.minFirmware) } else { $null }; $have = & $rev $bios
  if ($bios -notlike 'PSWloader*') { Chk 2 'Firmware' "Windows was not started by PSWloader (BIOS: $bios)." }
  elseif ($need -and (-not $have -or $have -lt $need)) { Chk 2 'Firmware' "PSWloader.elf is outdated ($bios). Replace it in the Payload Manager with the one from the $($vj.version) release." }
  elseif ($have -and $have -lt (& $rev 'r6.2.80')) {
    if ($script:RestartPending) { Chk 1 'Firmware' "$bios still runs - the update put r6.2.80 on the EFI partition, it starts after the restart." }
    else { Chk 1 'Firmware' "$bios - older than in PSWloader v1.4.4 (r6.2.80). Run Troubleshoot to stage the firmware onto the EFI partition, or replace PSWloader.elf if it stays old after a restart." 'espboot' } }
  elseif ($have -and $have -gt (& $rev 'r6.2.80')) {
    Chk 0 'Firmware' "$bios (testing - newer than v1.4.4 r6.2.80)" }
  else { Chk 0 'Firmware' "$bios" }
  try {
    $cPart = Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue
    if ($cPart) {
      $cParts = @(Get-Partition -DiskNumber $cPart.DiskNumber -ErrorAction SilentlyContinue)
      $cEsp = @($cParts | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' })
      $hasOwnBoot = $false
      foreach ($p in @($cEsp + @($cParts | Where-Object { $_.GptType -ne '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -and $_.Size -ge 100MB -and $_.Size -le 2GB }))) {
        $v = ($p.AccessPaths | Where-Object { $_ -like '\\?\Volume*' } | Select-Object -First 1)
        if ($v -and (Test-Path -LiteralPath (Join-Path $v 'EFI\Microsoft\Boot\BCD'))) { $hasOwnBoot = $true; break }
      }
      $exposedEsp = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -and $_.DriveLetter } | ForEach-Object { "$($_.DriveLetter):" } | Sort-Object -Unique)
      if (-not $cEsp.Count -and -not $hasOwnBoot) {
        Chk 2 'Boot partition' "Windows disk $($cPart.DiskNumber) has no EFI System Partition (boot files may sit on another stick). Run Troubleshoot to create it." 'bootpart'
      } elseif (-not $hasOwnBoot) {
        Chk 2 'Boot partition' "The EFI partition on Windows disk $($cPart.DiskNumber) has no Windows Boot Manager (EFI\Microsoft\Boot\BCD). Run Troubleshoot to repair it." 'bootpart'
      } elseif ($exposedEsp.Count -gt 0) {
        Chk 1 'Boot partition' "EFI System Partition is exposed in Explorer as drive $($exposedEsp -join ', ') - run Troubleshoot to hide it safely." 'bootpart'
      } else {
        Chk 0 'Boot partition' "EFI System Partition and Windows Boot Manager verified on disk $($cPart.DiskNumber)."
      }
    }
  } catch { }
  # v1.19 (PSWloader v1.4): Boot & power stability (Fast Startup/Hibernation off, BCD disabledynamictick & IgnoreAllFailures, no stale Stage-2 ESP flags, WU driver protection)
  try {
    $bootIssues = New-Object System.Collections.Generic.List[string]
    $bootSev = 0
    $hbOn = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled -eq 1)
    $heOn = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue).HibernateEnabled -eq 1)
    if ($hbOn -or $heOn -or [IO.File]::Exists("$env:SystemDrive\hiberfil.sys")) {
      $bootIssues.Add('Fast Startup / Hibernation is active (can cause black-screen shutdowns on PS5)')
      $bootSev = 2
    }
    $bcdEnum = ((& bcdedit.exe /enum '{current}' 2>$null) -join "`n")
    if ($bcdEnum) {
      if ($bcdEnum -notmatch '(?im)^\s*disabledynamictick\s+(Yes|Ja|S\xED|Si|Oui|1)\b') {
        $bootIssues.Add('BCD disabledynamictick is off')
        if ($bootSev -lt 1) { $bootSev = 1 }
      }
      if ($bcdEnum -notmatch '(?im)^\s*bootstatuspolicy\s+IgnoreAllFailures\b') {
        $bootIssues.Add('BCD bootstatuspolicy is not IgnoreAllFailures')
        if ($bootSev -lt 1) { $bootSev = 1 }
      }
    }
    $stpDone = ((Get-ItemProperty 'HKLM:\SYSTEM\Setup' -Name SystemSetupInProgress -ErrorAction SilentlyContinue).SystemSetupInProgress -eq 0)
    if ($stpDone) {
      $staleFlags = New-Object System.Collections.Generic.List[string]
      foreach ($ep in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })) {
        $vg = ($ep.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
        if (-not $vg) { continue }
        $vr = $vg.TrimEnd('\')
        foreach ($sf in @('installing.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
          if (Test-Path -LiteralPath "$vr\PSWloader\$sf") {
            if (-not ($staleFlags -contains $sf)) { $staleFlags.Add($sf) }
          }
        }
      }
      if ($staleFlags.Count -gt 0) {
        $bootIssues.Add("stale Stage-2 flag(s) on EFI partition ($($staleFlags -join ', '))")
        if ($bootSev -lt 1) { $bootSev = 1 }
      }
    }
    $wuBlock = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -Name ExcludeWUDriversInQualityUpdate -ErrorAction SilentlyContinue).ExcludeWUDriversInQualityUpdate
    if ($wuBlock -ne 1) {
      $bootIssues.Add('Windows Update driver overwrite protection is off')
      if ($bootSev -lt 1) { $bootSev = 1 }
    }
    if ($bootSev -gt 0) {
      Chk $bootSev 'Boot & power stability' (($bootIssues -join '; ') + '. Run Troubleshoot to fix.') 'bootcfg'
    } else {
      Chk 0 'Boot & power stability' 'Fast Startup off, BCD tick/recovery policies set, Windows Update driver lock active.'
    }
  } catch { }
  # v1.19: System clock & PS5 RTC (ps5cmos + W32Time + UTC validity)
  try {
    $rtcUtc = (Get-Date).ToUniversalTime()
    $cmosDrv = Get-CimInstance Win32_SystemDriver -Filter "Name='ps5cmos'" -ErrorAction SilentlyContinue
    $w32Svc = Get-Service -Name 'W32Time' -ErrorAction SilentlyContinue
    $clkIssues = New-Object System.Collections.Generic.List[string]
    $clkSev = 0
    if ($rtcUtc -lt [datetime]'2026-11-28T00:00:00Z' -or $rtcUtc.Year -gt 2036) {
      $clkIssues.Add("UTC clock is out of range ($($rtcUtc.ToString('yyyy-MM-dd HH:mm')) UTC)")
      $clkSev = 2
    }
    if (-not $cmosDrv -or $cmosDrv.State -ne 'Running') {
      $clkIssues.Add('PS5 RTC driver (ps5cmos) is not running')
      if ($clkSev -lt 1) { $clkSev = 1 }
    }
    if ($w32Svc -and $w32Svc.StartType -eq 'Disabled') {
      $clkIssues.Add('Windows Time service (W32Time) is disabled')
      if ($clkSev -lt 1) { $clkSev = 1 }
    }
    if ($clkSev -gt 0) {
      Chk $clkSev 'System clock & RTC' (($clkIssues -join '; ') + '. Run Troubleshoot to repair.') 'clock'
    } else {
      Chk 0 'System clock & RTC' "PS5 RTC driver active, UTC clock valid ($($rtcUtc.ToString('yyyy-MM-dd HH:mm')) UTC)."
    }
  } catch { }
  # v1.19: Memory Integrity (HVCI) check - HVCI blocks custom PS5 kernel drivers
  try {
    $hvciReg = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -Name Enabled -ErrorAction SilentlyContinue).Enabled
    $hvciRun = $false
    try {
      $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop
      if (@($dg.SecurityServicesRunning) -contains 2) { $hvciRun = $true }
    } catch { }
    if ($hvciReg -eq 1 -or $hvciRun) {
      Chk 2 'Memory integrity' 'Windows Memory Integrity (HVCI) is enabled and can block PS5 kernel drivers. Run Troubleshoot and restart.' 'hvci'
    } else {
      Chk 0 'Memory integrity' 'Off (compatible with PS5 kernel drivers).'
    }
  } catch { }
  $ts = ((bcdedit /enum '{current}' 2>$null | Select-String -Pattern 'testsigning') -join ' ')
  $sbOn = $false; try { $sbOn = [bool](Confirm-SecureBootUEFI) } catch { }
  $cvChk = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
  $edId = if ($cvChk) { [string]$cvChk.EditionID } else { '' }
  $isLtsc = ($edId -match '^(IoT)?EnterpriseS') -or ($cvChk -and ([string]$cvChk.ProductName -match '\bLTS[CB]\b'))
  $osBldStr = if ($cvChk) { "$($cvChk.CurrentBuild).$($cvChk.UBR)" } else { 'unknown' }
  $cksLicVal = -1; $cksLicHr = -1
  try {
    if (-not ('PswSelfCheckNative.Slc' -as [type])) {
      Add-Type -Namespace PswSelfCheckNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
    }
    [uint32]$cksOutVal = 0
    $cksLicHr = [PswSelfCheckNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$cksOutVal)
    $cksLicVal = if ($cksLicHr -eq 0) { [int]$cksOutVal } else { 0 }
  } catch { }
  $cksLockVal = -1
  try {
    $lv = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction Stop).CustomKernelSignerLockedEnabled
    if ($null -ne $lv) { $cksLockVal = [int]$lv }
  } catch { }
  $cp = $null; $epPol = $null; $epBlocked = $false; $epDrvBlocked = @(); $vdb = $null; $cksOk = $false
  try {
    $ciRaw = CiTool.exe --list-policies -json 2>$null
    if ($ciRaw) {
      $ciPols = @((($ciRaw | ConvertFrom-Json).Policies))
      $cp = $ciPols | Where-Object { $_.FriendlyName -like '*PS5-CKS*' } | Select-Object -First 1
      $epPol = $ciPols | Where-Object { $_.PolicyID -eq '60fd87f8-4593-44a0-91b0-2e0da022f248' -and $_.IsEnforced } | Select-Object -First 1
    }
    $vdb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config' -Name VulnerableDriverBlocklistEnable -ErrorAction SilentlyContinue).VulnerableDriverBlocklistEnable
    $cksOk = [bool]($cp -and $cp.IsSignedPolicy -and $cp.IsEnforced -and $cp.IsAuthorized -and ($cksLockVal -eq 1))
    if ($epPol -and $sbOn -and $ts -notmatch 'Yes') {
      $epDrvBlocked = @(@('ps5m2flt', 'ps5nvmsi', 'ps5cmos', 'ps5tpm', 'bc250kmd', 'ps5pwr') | Where-Object {
        $sd = Get-CimInstance Win32_SystemDriver -Filter "Name='$_'" -ErrorAction SilentlyContinue
        $sd -and $sd.State -ne 'Running' -and [int]$sd.ExitCode -eq 577
      })
      $epBlocked = ($epDrvBlocked.Count -gt 0) -or (($cksLockVal -eq 1) -and (-not $cksOk))
    }
  } catch { }
  $utcNow = (Get-Date).ToUniversalTime()
  $clockBad = ($utcNow -lt [datetime]'2026-11-28T00:00:00Z')
  if ($epBlocked) { Chk 2 'Secure Boot & CKS' "Microsoft Endpoint Security Policy ({60fd87f8}) is enforced on $edId $osBldStr and blocks non-WHQL/un-locked CKS drivers$(if ($epDrvBlocked.Count) { " (577 on $($epDrvBlocked -join ', '))" }). Run Troubleshoot for safe compatibility mode (Test signing) or boot PSWloader USB -> Tools -> Activate Secure Boot + CKS." 'cks' }
  elseif ($sbOn -and $ts -notmatch 'Yes' -and $cksOk) { Chk 0 'Secure Boot & CKS' 'Secure Boot ON, Test signing OFF (CKS 2026 active).' }
  elseif ($sbOn -and $ts -notmatch 'Yes' -and $cksLicVal -eq 1 -and $cksLockVal -ne 1) { Chk 2 'Secure Boot & CKS' "Secure Boot ON, Test signing OFF, but CustomKernelSignerLockedEnabled=$cksLockVal (upgraded/deferred pre-CKS install). Run Troubleshoot to switch to safe compatibility mode and prevent 0x7B/577." 'cks' }
  elseif ($sbOn -and $ts -notmatch 'Yes') { Chk 2 'Secure Boot & CKS' "Secure Boot ON, Test signing OFF, but PS5-CKS-2026 is not authorized (CustomKernelSigners=$cksLicVal, LockedEnabled=$cksLockVal on $edId $osBldStr)." 'cks' }
  elseif ($isLtsc -and $ts -match 'Yes') { Chk 0 'Secure Boot & CKS' "Windows LTSC ($edId $osBldStr) runs in Test Mode without CKS by design — all PS5 drivers active." }
  elseif ($ts -match 'Yes' -and ($cksLicVal -eq 0 -or ($edId -match '^Core'))) { Chk 1 'Secure Boot & CKS' "Compatibility mode (Test signing ON) because Windows $edId $osBldStr reports CustomKernelSigners=0. Update Windows to April 2026+ (26100.8328+) on Pro/Enterprise/Education for Secure Boot + CKS." }
  elseif ($ts -match 'Yes' -and $cksLicVal -eq 1 -and $cksLockVal -ne 1) { Chk 1 'Secure Boot & CKS' "Compatibility mode (Test signing ON): Windows $edId $osBldStr licenses CKS, but CustomKernelSignerLockedEnabled=$cksLockVal. Drivers run safely; for full Secure Boot + CKS without losing files, boot the PSWloader USB stick -> Tools -> Activate Secure Boot + CKS." }
  elseif ($ts -match 'Yes') { Chk 1 'Secure Boot & CKS' 'Test signing is ON (v1.3 expects Secure Boot ON + Test signing OFF).' 'cks' }
  else { Chk 2 'Secure Boot & CKS' 'Secure Boot is OFF - boot PSWloader v1.3 UEFI firmware.' }
  if ($edId -and ($edId -match '^Core')) { Chk 2 'Windows Edition' "Windows 11 Home ($edId) detected - PSWloader v1.3 CKS requires Windows 11 Pro / Enterprise / Education." 'cks' }
  # v1.3: TPM 2.0, CKS 2026 policy, and signed driver health checks
  try {
    $tpmObj = $null; try { $tpmObj = Get-Tpm -ErrorAction SilentlyContinue } catch { }
    $tpmDev = Get-CimInstance Win32_PnPEntity -Filter "Name LIKE '%Trusted Platform Module%'" -ErrorAction SilentlyContinue | Select-Object -First 1
    $tpmSvc = Get-Service -Name 'Ps5TpmService' -ErrorAction SilentlyContinue
    if ($tpmObj -and $tpmObj.TpmReady) { Chk 0 'TPM 2.0' 'TPM 2.0 present and ready.' }
    elseif ($tpmDev -and $tpmDev.ConfigManagerErrorCode -eq 0 -and $tpmSvc -and $tpmSvc.Status -eq 'Running') { Chk 0 'TPM 2.0' 'PS5 Software TPM 2.0 device and service running.' }
    elseif ($tpmObj -and $tpmObj.TpmPresent) { Chk 1 'TPM 2.0' 'TPM 2.0 present (not ready). Run Troubleshoot to restart the PS5 TPM service.' 'tpm' }
    else { Chk 1 'TPM 2.0' 'TPM 2.0 not detected or Ps5TpmService stopped. Run Troubleshoot to restore.' 'tpm' }
  } catch { }
  if ($epBlocked) { Chk 2 'CKS 2026 policy' "Blocked by enforced Microsoft Windows Endpoint Security Policy ({60fd87f8}, ver $($epPol.VersionString)) on $edId $osBldStr (PS5-CKS-2026 cannot override this system policy; click Troubleshoot for safe compatibility mode)." 'cks' }
  elseif ($cksOk) { Chk 0 'CKS 2026 policy' "$($cp.FriendlyName) signed, authorized & enforced (CustomKernelSigners=1, LockedEnabled=1, VulnBlocklist=$vdb)." }
  elseif ($edId -and ($edId -match '^Core')) { Chk 2 'CKS 2026 policy' "PS5-CKS-2026 cannot be authorized on Windows 11 Home ($edId) - CustomKernelSigners=0. Use Pro/Enterprise/Education (April 2026+) or click Troubleshoot for safe boot mode." 'cks' }
  elseif ($isLtsc -and $ts -match 'Yes') { Chk 0 'CKS 2026 policy' "Not required on Windows LTSC ($edId $osBldStr — running in Test Mode without CKS by design)." }
  elseif ($cksLicVal -eq 0 -and $ts -match 'Yes') { Chk 1 'CKS 2026 policy' "Deferred (compatibility mode): Windows $edId $osBldStr reports CustomKernelSigners=0 (needs April 2026 update KB5083631 / 26100.8328+ or 26H2 26300+)." }
  elseif ($cksLicVal -eq 1 -and $cksLockVal -ne 1 -and $ts -match 'Yes') { Chk 1 'CKS 2026 policy' "Deferred (compatibility mode): CustomKernelSigners=1, CustomKernelSignerLockedEnabled=$cksLockVal. Boot the PSWloader USB stick -> Tools -> Activate Secure Boot + CKS (keeps all files and apps), or clean install with the latest PSWloader." }
  elseif ($cksLicVal -eq 1 -and $cksLockVal -ne 1) { Chk 2 'CKS 2026 policy' "PS5-CKS-2026 cannot enforce because CustomKernelSignerLockedEnabled=$cksLockVal on this upgraded installation. Click Troubleshoot to switch to safe compatibility mode (prevents 0x7B/577)." 'cks' }
  elseif ($cksLicVal -eq 0) { Chk 2 'CKS 2026 policy' "PS5-CKS-2026 not authorized because Windows $edId $osBldStr reports CustomKernelSigners=0 (predates April 2026 update KB5083631 / 26100.8328+). Run Windows Update or click Troubleshoot to prevent 0xc0000428." 'cks' }
  elseif ($clockBad) { Chk 2 'CKS 2026 policy' "PS5-CKS-2026 not enforced - system UTC clock $($utcNow.ToString('u')) is before certificate NotBefore (2026-11-27). Update PSWloader.elf to r8+ or sync Windows time." 'cks' }
  elseif (-not $sbOn -and $ts -match 'Yes') { Chk 1 'CKS 2026 policy' "PS5-CKS-2026 policy is inactive because Secure Boot is OFF and test signing is ON (CustomKernelSigners=$cksLicVal, LockedEnabled=$cksLockVal). Run Troubleshoot to re-enable Secure Boot + CKS." 'cks' }
  else { Chk 2 'CKS 2026 policy' "PS5-CKS-2026 policy not enforced (IsSigned=$($cp.IsSignedPolicy), IsAuthorized=$($cp.IsAuthorized), IsEnforced=$($cp.IsEnforced), CustomKernelSigners=$cksLicVal, LockedEnabled=$cksLockVal)." 'cks' }
  try {
    $catRoot = Join-Path $env:SystemRoot 'System32\catroot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}'
    $ps5Sigs = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue | Where-Object { $_.InfName -like 'oem*.inf' -and ($_.DeviceName -match 'PS5|Oberon|Salina|MediaTek|AMD') })
    $localCat = @(); $unsigned = @()
    foreach ($drv in $ps5Sigs) {
      $catFile = Join-Path $catRoot ([IO.Path]::ChangeExtension($drv.InfName, '.cat'))
      $sig = if (Test-Path -LiteralPath $catFile) { Get-AuthenticodeSignature -FilePath $catFile -ErrorAction SilentlyContinue } else { $null }
      if ($sig -and $sig.SignerCertificate -and ($sig.SignerCertificate.Subject -match 'local driver signing')) {
        # v1.4.1: Salina drivers (ps5pwr/ps5btx/ps5gbe) upgrade safely via Services\<svc>\ImagePath to a CKS-signed
        # DriverStore .sys without rebinding the PnP oem*.inf. Verify the actually loaded ImagePath .sys/.cat before
        # flagging an orphaned PnP oem*.inf catalog as a local-signed fallback driver.
        $liveCksOk = $false
        try {
          $liveSvc = ''
          if ($drv.DeviceID) {
            $liveSvc = [string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Enum\$($drv.DeviceID)" -Name Service -ErrorAction SilentlyContinue).Service
          }
          if (-not $liveSvc) {
            if ($drv.DeviceName -match 'Power|Fan') { $liveSvc = 'ps5pwr' }
            elseif ($drv.DeviceName -match 'Bluetooth') { $liveSvc = 'ps5btx' }
            elseif ($drv.DeviceName -match 'Ethernet|GbE') { $liveSvc = 'ps5gbe' }
            elseif ($drv.DeviceName -match 'GPU|Oberon|Viola') { $liveSvc = 'bc250kmd' }
          }
          if ($liveSvc) {
            $imgRaw = [string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$liveSvc" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
            if ($imgRaw) {
              $liveSys = $imgRaw -replace '^\\\?\?\\', '' -replace '^\\SystemRoot', $env:SystemRoot
              if ($liveSys -match '^System32\\') { $liveSys = Join-Path $env:SystemRoot $liveSys }
              if (Test-Path -LiteralPath $liveSys) {
                $sysSig = Get-AuthenticodeSignature -FilePath $liveSys -ErrorAction SilentlyContinue
                $sysOk = ($sysSig -and $sysSig.Status -eq 'Valid' -and $sysSig.SignerCertificate -and ($sysSig.SignerCertificate.Subject -notmatch 'local driver signing'))
                $catOk = $true
                $dsCat = Get-ChildItem -LiteralPath (Split-Path -Parent $liveSys) -Filter '*.cat' -File -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($dsCat) {
                  $dsSig = Get-AuthenticodeSignature -FilePath $dsCat.FullName -ErrorAction SilentlyContinue
                  $catOk = ($dsSig -and $dsSig.Status -eq 'Valid' -and $dsSig.SignerCertificate -and ($dsSig.SignerCertificate.Subject -notmatch 'local driver signing'))
                }
                if ($sysOk -and $catOk) { $liveCksOk = $true }
              }
            }
          }
        } catch { }
        if ($liveCksOk) { continue }
        $localCat += $drv; continue
      }
      if ($drv.IsSigned) { continue }
      if (($cksOk -or ($ts -match 'Yes')) -and $sig -and $sig.Status -eq 'Valid') { continue }
      $unsigned += $drv
    }
    if ($localCat.Count -gt 0) { Chk 2 'Signed drivers' "$($localCat.Count) PS5/platform driver(s) use a device-local fallback catalog (not CKS-signed). Run Troubleshoot or the PSWloader Updater to replace with CKS-signed packages." 'signeddrivers' }
    elseif ($unsigned.Count -gt 0) { Chk 2 'Signed drivers' "$($unsigned.Count) PS5/platform driver(s) not trusted by Kernel Code Integrity (CKS active=$cksOk)." 'cks' }
    elseif ($ps5Sigs.Count -gt 0 -and $isLtsc -and -not $cksOk -and ($ts -match 'Yes')) { Chk 0 'Signed drivers' "All $($ps5Sigs.Count) PS5/platform drivers carry valid PSWloader signatures (Windows LTSC Test Mode)." }
    elseif ($ps5Sigs.Count -gt 0 -and -not $cksOk -and ($ts -match 'Yes')) { Chk 1 'Signed drivers' "All $($ps5Sigs.Count) PS5/platform drivers carry valid PSWloader signatures (running in compatibility test-signing mode until Windows supports CKS)." }
    elseif ($ps5Sigs.Count -gt 0) { Chk 0 'Signed drivers' "All $($ps5Sigs.Count) PS5/platform drivers are validly signed (CKS/WHQL)." }
  } catch { }
  try {
    $wp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5wifi\Parameters' -ErrorAction SilentlyContinue
    if ($wp -and $wp.Stage -eq 5 -and $wp.LastErr -eq 8195 -and $wp.HwSpecRecovery -eq 0) {
      Chk 2 'Wi-Fi (IW620)' 'Wi-Fi firmware wedged after warm reboot (0x2003, no SSIDs). Shut down the PS5 completely and cold-boot via GameOS to reset the Wi-Fi chip.'
    }
  } catch { }
  # PS5 drivers by service; expected versions for PSWloader v1.4.3 (older = note, newer = recognized as testing)
  $relVer = 'v1.4.3'
  $expect = @{ bc250kmd = '40.7.216.1354'; ps5pwr = '1.36.44.0'; ps5gbe = '1.0.16.0'; ps5wifi = '1.0.38.0'; mtkwlex = '3.6.0.1435'; mtkwecx = '26.40.3.70'; ps5btx = '0.10.16.0' }
  foreach ($d in @(@('bc250kmd', 'Graphics driver'), @('ps5pwr', 'Power and fan driver'), @('ps5gbe', 'Ethernet driver'), @('ps5wifi', 'Wi-Fi driver'), @('ps5btx', 'Bluetooth driver'))) {
    $svc = $d[0]
    $e = @(Get-CimInstance Win32_PnPEntity -Filter "Service='$svc'" -ErrorAction SilentlyContinue)
    if (-not $e.Count -and $svc -eq 'ps5wifi') {
      foreach ($alt in 'mtkwlex', 'mtkwecx') {
        $ae = @(Get-CimInstance Win32_PnPEntity -Filter "Service='$alt'" -ErrorAction SilentlyContinue)
        if ($ae.Count) { $svc = $alt; $e = $ae; break }
      }
      if (-not $e.Count) {
        $mtkHw = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^PCI\\VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)' })
        if ($mtkHw.Count) {
          $wantMtk = if ($mtkHw[0].InstanceId -match 'DEV_7925') { 'mtkwecx' } else { 'mtkwlex' }
          Chk 2 $d[1] 'MediaTek Wi-Fi hardware found without a working driver. Run Troubleshoot to install.' "driver:$wantMtk"; continue
        }
      }
    }
    if (-not $e.Count) { Chk 2 $d[1] 'Not installed or the device is not found.' "driver:$($d[0])"; continue }
    $err = @($e | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
    $ver = (Get-PnpDeviceProperty -InstanceId $e[0].PNPDeviceID -KeyName DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data
    if ($svc -in 'mtkwlex', 'mtkwecx') {
      $mtkBadFilter = $false
      foreach ($me in $e) {
        $ek = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($me.PNPDeviceID)"
        $lf = @(@((Get-ItemProperty $ek -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters) | ForEach-Object { $_ })
        $ms = (Get-ItemProperty "$ek\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" -Name MSISupported -ErrorAction SilentlyContinue).MSISupported
        $ml = (Get-ItemProperty "$ek\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit
        if (@($lf | Where-Object { $_ -ieq 'ps5nvmsi' }).Count -ne 1 -or @($lf | Where-Object { $_ -match '\s' }).Count -or $ms -ne 1 -or $ml -ne 1) {
          $mtkBadFilter = $true
        }
      }
      if ($mtkBadFilter) {
        if ($err.Count) { Chk 2 $d[1] "MediaTek Wi-Fi reports a problem (code $($err[0].ConfigManagerErrorCode)) and is missing the PS5 MSI filter (ps5nvmsi). Run Troubleshoot to repair." 'netmsi'; continue }
        Chk 1 $d[1] 'MediaTek Wi-Fi is missing the PS5 MSI filter (ps5nvmsi / 1-MSI limit) - run Troubleshoot to restore.' 'netmsi'; continue
      }
    }
    if ($svc -in 'ps5pwr', 'ps5btx', 'ps5gbe') {   # v1.9/v1.4.1: an update points the service at the new package (no device reinstall) - its INF tells the version
      $ip = [string](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$svc" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
      $pinf = Join-Path (Split-Path -Parent ($ip -replace '^\\SystemRoot', $env:SystemRoot)) "$svc.inf"
      $m = if (Test-Path -LiteralPath $pinf) { Select-String -LiteralPath $pinf -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1 } else { $null }
      if ($m) { $ver = $m.Matches[0].Groups[1].Value } }
    if ($err.Count) {
      $errNum = 0; $errStr = if ([int]::TryParse("$($err[0].ConfigManagerErrorCode)", [ref]$errNum)) { "$errNum" } else {
        $pc0 = (Get-PnpDeviceProperty -InstanceId $err[0].PNPDeviceID -KeyName DEVPKEY_Device_ProblemCode -ErrorAction SilentlyContinue).Data
        if ($null -ne $pc0 -and [int]::TryParse("$pc0", [ref]$errNum)) { "$errNum" } else { "$($err[0].ConfigManagerErrorCode)" }
      }
      if (($svc -in 'mtkwlex', 'mtkwecx') -and ($errNum -in 10, 22) -and ([Environment]::TickCount64 -lt 45000) -and (Get-Service -Name 'PSW-WifiGuard' -ErrorAction SilentlyContinue)) {
        Chk 0 $d[1] 'Starting (post-boot warm-reboot guard settle)...'
      } else {
        Chk 2 $d[1] "The device reports a problem (code $errStr)." "device:$svc"
      }
    }
    elseif ($ver -and $expect[$svc] -and ([version]$ver -lt [version]$expect[$svc])) {
      if ($script:RestartPending) { Chk 1 $d[1] "Version $ver still loaded - $($expect[$svc]) is installed and loads after the restart." }
      else { Chk 1 $d[1] "Running, version $ver - older than expected for PSWloader $relVer ($($expect[$svc])). Run the updater." } }
    elseif ($ver -and $expect[$svc] -and ([version]$ver -gt [version]$expect[$svc])) {
      Chk 0 $d[1] "Running, version $ver (testing - newer than $relVer expected $($expect[$svc]))." }
    else { Chk 0 $d[1] "Running$(if ($ver) { ", version $ver" })." }
  }
  # v1.4.21: Verify ps5pwr active fan curve state so a failed fan curve (FanCurveState=2) can never silently pass as GREEN!
  try {
    $fpk = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
    if ($fpk) {
      $fcEn = if ($null -ne $fpk.FanCurve) { [int]$fpk.FanCurve } else { 1 }
      $fcSt = if ($null -ne $fpk.FanCurveState) { [int]$fpk.FanCurveState } else { -1 }
      $fcPr = if ($null -ne $fpk.FanPreset) { [int]$fpk.FanPreset } else { 0 }
      if ($fcEn -eq 0) {
        Chk 0 'Fan control' 'Firmware auto fan mode (FanCurve=0).'
      } elseif ($fcSt -eq 2) {
        Chk 2 'Fan control' 'PS5 fan curve failed to start (FanCurveState=2) — console is running on fallback firmware auto fan. Update PSWloader or restart.' 'device:ps5pwr'
      } elseif ($fcSt -eq 1) {
        $prName = if ($fcPr -eq 3) { 'Custom' } else { 'Default' }
        Chk 0 'Fan control' "PSWloader fan curve active ($prName)."
      }
    }
  } catch { }
  # v1.8 (problems inside a driver that looks installed): a GPU driver that is installed but not used,
  # a GPU driver without its state, Wi-Fi that runs but finds no networks
  $vc = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'VEN_1002&DEV_13' })
  if ($vc.Count -and $vc[0].Name -match 'Basic') { Chk 2 'Graphics' 'Windows uses its basic display driver instead of the PS5 graphics driver.' 'driver:bc250kmd' }
  $gp = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd'
  if ((Test-Path "$gp\Parameters") -and -not (Test-Path "$gp\SharedState\StateV2") -and @(Get-CimInstance Win32_PnPEntity -Filter "Service='bc250kmd'" -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -ne 0 }).Count) {
    Chk 2 'Graphics settings' 'The graphics driver could not create its settings at its first start.' 'device:bc250kmd' }
  # v1.19: Deep Graphics runtime check (VBIOS ROM, StateV2 BootLoopGuard, D3D11/D3D12/Vulkan UMD DLLs, TDR timeouts, AMD Adrenalin identity)
  try {
    $gfxIssues = New-Object System.Collections.Generic.List[string]
    $gfxSev = 0
    $vbPath = "$env:SystemRoot\System32\drivers\ps5-vbios.bin"
    if (-not (Test-Path -LiteralPath $vbPath) -or (Get-Item -LiteralPath $vbPath).Length -lt 32768) {
      $gfxIssues.Add('GPU VBIOS (ps5-vbios.bin) is missing or incomplete')
      $gfxSev = 2
    }
    $sv2Key = "$gp\SharedState\StateV2"
    $kmdAllowedSc = @(
      'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
      'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
      'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
      'EnableDpAudio', 'EnableDpAudioForceStream'
    )
    $badKmdParams = @()
    if (Test-Path -LiteralPath "$gp\Parameters") {
      $kpSc = Get-Item -LiteralPath "$gp\Parameters" -ErrorAction SilentlyContinue
      if ($kpSc) {
        foreach ($vn in @($kpSc.GetValueNames())) {
          if ($vn -and ($kmdAllowedSc -notcontains $vn)) { $badKmdParams += $vn }
        }
      }
    }
    $sv2ActiveOk = $false
    if (Test-Path $sv2Key) {
      $actGen = [string](Get-ItemProperty $sv2Key -Name Active -ErrorAction SilentlyContinue).Active
      if ($actGen -and (Test-Path "$sv2Key\Generations\$actGen\Data")) {
        $sv2ActiveOk = $true
        $uncSt = [int](Get-ItemProperty "$sv2Key\Generations\$actGen\Data" -Name UnconfirmedStarts -ErrorAction SilentlyContinue).UnconfirmedStarts
        $stStep = [string](Get-ItemProperty "$sv2Key\Generations\$actGen\Data\StartRecord" -Name Step -ErrorAction SilentlyContinue).Step
        if ($uncSt -ge 2 -or $stStep -eq 'BootLoopGuard') {
          $gfxIssues.Add("GPU boot-loop guard active (UnconfirmedStarts=$uncSt)")
          $gfxSev = 2
        }
      } else {
        $gfxIssues.Add('bc250kmd StateV2 Active generation is missing')
        $gfxSev = 2
      }
    }
    if ($badKmdParams.Count -gt 0) {
      $gfxIssues.Add("forbidden value(s) in bc250kmd\Parameters ($($badKmdParams -join ', '))")
      $gpuBadNow = (@(Get-CimInstance Win32_PnPEntity -Filter "Service='bc250kmd'" -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -ne 0 }).Count -gt 0)
      if ($gpuBadNow -or -not $sv2ActiveOk) { $gfxSev = 2 } elseif ($gfxSev -lt 1) { $gfxSev = 1 }
    }
    $clsRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    $ps5Cls = @(Get-ChildItem $clsRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } |
      ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
      Where-Object { $_ -and ([string]$_.MatchingDeviceId -match 'VEN_1002' -or [string]$_.DriverDesc -match 'Oberon|Viola|BC-250|amdgpu-wddm') }) | Select-Object -First 1
    if ($ps5Cls) {
      $umdPaths = @(@($ps5Cls.UserModeDriverName) + @($ps5Cls.VulkanDriverName) | Where-Object { $_ -and "$_" -like '*:\*' })
      $missingUmds = @($umdPaths | Where-Object { -not (Test-Path -LiteralPath "$_") })
      if ($missingUmds.Count -gt 0) {
        $gfxIssues.Add("$($missingUmds.Count) D3D/Vulkan UMD file(s) missing in DriverStore")
        $gfxSev = 2
      } elseif ($umdPaths.Count -gt 0) {
        $dsBase = Split-Path (Split-Path $umdPaths[0] -Parent) -Parent
        foreach ($relUmd in @('d3d11\amdgpu_wddm_dxvk.dll', 'd3d12\amdgpu_wddm_d3d12.dll', 'vulkan\vulkan_radeon.dll')) {
          if (-not (Test-Path -LiteralPath (Join-Path $dsBase $relUmd))) {
            $gfxIssues.Add("missing $relUmd in active GPU package")
            $gfxSev = 2
          }
        }
      }
    }
    $tdrKey = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -ErrorAction SilentlyContinue
    if (-not $tdrKey -or [int]$tdrKey.TdrDelay -lt 8) {
      $gfxIssues.Add('GPU TdrDelay timeout is below PS5 shader-compile minimum (10 s)')
      if ($gfxSev -lt 1) { $gfxSev = 1 }
    }
    $amdCnVer = [string](Get-ItemProperty 'HKLM:\SOFTWARE\AMD\CN' -Name RadeonSoftwareVersion -ErrorAction SilentlyContinue).RadeonSoftwareVersion
    if (-not $amdCnVer) {
      $gfxIssues.Add('AMD Adrenalin version registry entry missing (needed by 3DMark / launchers)')
      if ($gfxSev -lt 1) { $gfxSev = 1 }
    }
    # v1.4.12: detect bc250kmd InteropClosedReason=4 (GPU desktop/present interop turned off after unclean boot -> CPU fallback / ~1% GPU)
    try {
      $sv2G = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
      $actG = [string](Get-ItemProperty -Path $sv2G -Name Active -ErrorAction SilentlyContinue).Active
      if ($actG -and (Test-Path -LiteralPath "$sv2G\Generations\$actG\Data")) {
        $gdG = Get-ItemProperty -Path "$sv2G\Generations\$actG\Data" -ErrorAction SilentlyContinue
        $iClosedG = ($gdG -and $null -ne $gdG.InteropClosedReason)
        $iOffG = ($gdG -and ($gdG.EnableGpuPresentBlit -eq 0 -or $gdG.EnableCddDwmInterop -eq 0))
        $iLastOffG = ($gdG -and $null -ne $gdG.InteropLastState -and (([int]$gdG.InteropLastState -band 3) -ne 3))
        if ($iClosedG -or $iOffG -or $iLastOffG) {
          $iParts = @()
          if ($iClosedG) { $iParts += "InteropClosedReason=$($gdG.InteropClosedReason)" }
          if ($iOffG) {
            if ($gdG.EnableGpuPresentBlit -eq 0) { $iParts += 'EnableGpuPresentBlit=0' }
            if ($gdG.EnableCddDwmInterop -eq 0) { $iParts += 'EnableCddDwmInterop=0' }
          }
          if ($iLastOffG) { $iParts += "InteropLastState=$($gdG.InteropLastState)" }
          $whyI = $iParts -join ', '
          if (-not $iClosedG -and -not $iOffG -and $iLastOffG -and $gdG.EnableGpuPresentBlit -eq 1 -and $gdG.EnableCddDwmInterop -eq 1) {
            $gfxIssues.Add("GPU desktop/present interop was disabled on this boot ($whyI) and is already re-enabled for the next start - restart Windows to restore full GPU acceleration")
          } else {
            $gfxIssues.Add("GPU desktop/present interop is disabled ($whyI) - games may fall back to CPU rendering (low FPS / ~1% GPU)")
          }
          if ($gfxSev -lt 1) { $gfxSev = 1 }
        }
      }
    } catch { }
    $vk64Ver = $null; $vk32Ver = $null
    try {
      $vk64P = "$env:SystemRoot\System32\vulkan-1.dll"
      if (Test-Path -LiteralPath $vk64P) { $vi64 = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($vk64P); $vk64Ver = [version]("{0}.{1}.{2}.{3}" -f $vi64.FileMajorPart, $vi64.FileMinorPart, $vi64.FileBuildPart, $vi64.FilePrivatePart) }
      $vk32P = "$env:SystemRoot\SysWOW64\vulkan-1.dll"
      if (Test-Path -LiteralPath $vk32P) { $vi32 = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($vk32P); $vk32Ver = [version]("{0}.{1}.{2}.{3}" -f $vi32.FileMajorPart, $vi32.FileMinorPart, $vi32.FileBuildPart, $vi32.FilePrivatePart) }
    } catch { }
    if (-not $vk64Ver) {
      $gfxIssues.Add('Vulkan Runtime loader (System32\vulkan-1.dll) is missing - native Vulkan 1.3/1.4 and OpenGL apps need VulkanRT 1.4')
      if ($gfxSev -lt 1) { $gfxSev = 1 }
    } elseif ($vk64Ver -lt [version]'1.3.0.0') {
      $gfxIssues.Add("Vulkan Runtime loader (System32\vulkan-1.dll $vk64Ver) is older than Vulkan 1.3")
      if ($gfxSev -lt 1) { $gfxSev = 1 }
    } elseif (-not $vk32Ver -or $vk32Ver -lt [version]'1.3.0.0') {
      $gfxIssues.Add("32-bit Vulkan Runtime loader (SysWOW64\vulkan-1.dll) is missing or older than Vulkan 1.3")
      if ($gfxSev -lt 1) { $gfxSev = 1 }
    }
    $vkProbeInfo = ''; $vkProbeDevs = -1
    if ($vk64Ver -and $vk64Ver -ge [version]'1.3.0.0') {
      try {
        if (-not ('PswVkProbe' -as [type])) {
          Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class PswVkProbe {
  [StructLayout(LayoutKind.Sequential)]
  private struct VkApplicationInfo {
    public uint sType;
    public IntPtr pNext;
    public IntPtr pApplicationName;
    public uint applicationVersion;
    public IntPtr pEngineName;
    public uint engineVersion;
    public uint apiVersion;
  }
  [StructLayout(LayoutKind.Sequential)]
  private struct VkInstanceCreateInfo {
    public uint sType;
    public IntPtr pNext;
    public uint flags;
    public IntPtr pApplicationInfo;
    public uint enabledLayerCount;
    public IntPtr ppEnabledLayerNames;
    public uint enabledExtensionCount;
    public IntPtr ppEnabledExtensionNames;
  }
  [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.StdCall)]
  private static extern int vkEnumerateInstanceVersion(out uint pApiVersion);
  [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.StdCall)]
  private static extern int vkCreateInstance(ref VkInstanceCreateInfo pCreateInfo, IntPtr pAllocator, out IntPtr pInstance);
  [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.StdCall)]
  private static extern int vkEnumeratePhysicalDevices(IntPtr instance, ref uint pCount, IntPtr[] pDevices);
  [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.StdCall)]
  private static extern void vkGetPhysicalDeviceProperties(IntPtr physicalDevice, IntPtr pProperties);
  [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.StdCall)]
  private static extern void vkDestroyInstance(IntPtr instance, IntPtr pAllocator);
  public static int Probe(out string summary) {
    summary = "";
    uint loaderVer = 0;
    try { vkEnumerateInstanceVersion(out loaderVer); } catch { }
    IntPtr pApp = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(VkApplicationInfo)));
    IntPtr pProps = Marshal.AllocHGlobal(1024);
    IntPtr inst = IntPtr.Zero;
    try {
      VkApplicationInfo app = new VkApplicationInfo { sType = 0, apiVersion = (1u << 22) | (1u << 12) };
      Marshal.StructureToPtr(app, pApp, false);
      VkInstanceCreateInfo ci = new VkInstanceCreateInfo { sType = 1, pApplicationInfo = pApp };
      int r = vkCreateInstance(ref ci, IntPtr.Zero, out inst);
      if (r != 0 || inst == IntPtr.Zero) { summary = "vkCreateInstance rc=" + r; return -1; }
      uint count = 0;
      r = vkEnumeratePhysicalDevices(inst, ref count, null);
      if (r != 0 || count == 0) { summary = "0 physical devices (rc=" + r + ")"; return 0; }
      if (count > 8) count = 8;
      IntPtr[] devs = new IntPtr[count];
      r = vkEnumeratePhysicalDevices(inst, ref count, devs);
      if ((r != 0 && r != 5) || count == 0) { summary = "0 physical devices (rc=" + r + ")"; return 0; }
      vkGetPhysicalDeviceProperties(devs[0], pProps);
      uint api = unchecked((uint)Marshal.ReadInt32(pProps, 0));
      byte[] nameBytes = new byte[256];
      Marshal.Copy(IntPtr.Add(pProps, 20), nameBytes, 0, 256);
      int nul = Array.IndexOf<byte>(nameBytes, 0);
      string name = Encoding.UTF8.GetString(nameBytes, 0, nul >= 0 ? nul : 256).Trim();
      summary = string.Format("Vulkan API {0}.{1}.{2} ({3})", (api >> 22) & 0x7fu, (api >> 12) & 0x3ffu, api & 0xfffu, name);
      return (int)count;
    } catch (Exception ex) {
      summary = "probe error: " + ex.Message;
      return -1;
    } finally {
      if (inst != IntPtr.Zero) { try { vkDestroyInstance(inst, IntPtr.Zero); } catch { } }
      Marshal.FreeHGlobal(pProps);
      Marshal.FreeHGlobal(pApp);
    }
  }
}
'@ -ErrorAction Stop
        }
        $vkProbeDevs = [PswVkProbe]::Probe([ref]$vkProbeInfo)
      } catch { $vkProbeInfo = "probe unavailable: $($_.Exception.Message)" }
      $inUserSession = ([System.Diagnostics.Process]::GetCurrentProcess().SessionId -gt 0)
      if ($inUserSession -and $vkProbeDevs -eq 0 -and -not $script:RestartPending -and @(Get-CimInstance Win32_PnPEntity -Filter "Service='bc250kmd'" -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -eq 0 }).Count -gt 0) {
        $gfxIssues.Add("Vulkan live probe found 0 physical devices ($vkProbeInfo)")
        if ($gfxSev -lt 1) { $gfxSev = 1 }
      }
    }
    $vkProbeSuffix = if ($vkProbeDevs -gt 0 -and $vkProbeInfo) { ", $vkProbeInfo" } else { '' }
    if ($gfxSev -gt 0) {
      Chk $gfxSev 'Graphics runtime' (($gfxIssues -join '; ') + '. Run Troubleshoot to repair.') 'gpustack'
    } else {
      Chk 0 'Graphics runtime' "VBIOS, D3D11/D3D12/Vulkan UMDs, VulkanRT $vk64Ver$vkProbeSuffix, TDR ($([int]$tdrKey.TdrDelay) s) and Adrenalin $amdCnVer verified."
    }
  } catch { }
  # #109: detect Display Rescue / Safe Display mode (EnableHotplugModeSet=0 or ps5pwr HotplugMode=0) locking Windows to 1080p60
  try {
    $kmdP = Get-ItemProperty "$gp\Parameters" -ErrorAction SilentlyContinue
    $pwrP = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
    $hmsVal = if ($kmdP) { $kmdP.EnableHotplugModeSet } else { $null }
    $edidVal = if ($kmdP) { $kmdP.Ps5EdidDescriptor } else { $null }
    $hmVal = if ($pwrP) { $pwrP.HotplugMode } else { $null }
    $dispSt = [string](Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\Display' -Name State -ErrorAction SilentlyContinue).State
    $resTxt = if ($vc.Count -and $vc[0].CurrentHorizontalResolution -and $vc[0].CurrentVerticalResolution) {
      $hzTxt = if ($vc[0].CurrentRefreshRate) { "@$($vc[0].CurrentRefreshRate)" } else { '' }
      " ($($vc[0].CurrentHorizontalResolution)x$($vc[0].CurrentVerticalResolution)$hzTxt)"
    } else { '' }
    if ($hmsVal -eq 0 -or $hmVal -eq 0) {
      $srcTxt = if ($dispSt) { " (state=$dispSt)" } else { '' }
      $usbcPausedTxt = if ($kmdP -and $null -ne $kmdP.Ps5UsbcDpEnable -and [int]$kmdP.Ps5UsbcDpEnable -eq 0) { ' and USB-C dual-screen output is paused' } else { '' }
      Chk 1 'Display mode' "Safe display mode (display rescue$srcTxt) is active - Windows is locked to the boot resolution$resTxt and monitor resolutions are hidden$usbcPausedTxt. Run Troubleshoot to restore normal display mode." 'displaymode'
    } elseif ($kmdP -and $null -ne $kmdP.Ps5UsbcDpEnable -and [int]$kmdP.Ps5UsbcDpEnable -eq 0) {
      $usbcRescue = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\Display' -Name UsbcDpPausedByRescue -ErrorAction SilentlyContinue).UsbcDpPausedByRescue
      if ($null -ne $usbcRescue -and [int]$usbcRescue -ne 0) {
        Chk 1 'Display mode' 'USB-C dual-screen output is paused after display rescue (Ps5UsbcDpEnable=0). Run Troubleshoot to restore normal display mode.' 'displaymode'
      } else {
        Chk 0 'Display mode' 'Normal display mode (HDMI active; USB-C dual-screen disabled by user setting).'
      }
    } elseif ((Test-Path "$gp\SharedState\StateV2") -and $null -eq $edidVal) {
      Chk 1 'Display mode' 'Monitor EDID mode setting (Ps5EdidDescriptor) is missing - run Troubleshoot to restore native monitor resolutions.' 'displaymode'
    } elseif ($pwrP -and [int]$pwrP.HdmiConverter -eq 3 -and [int]$pwrP.HotplugKept -eq 1) {
      Chk 0 'Display mode' "Safe boot resolution kept on PS5 Slim VERDE HDMI chip$resTxt - Windows resolution switching is off by default. Enable PS5 Slim display modes (VERDE) in Dashboard > Tools to unlock up to 4K@60Hz TMDS (15 s auto-fallback and 3x power button rescue)."
    } elseif ($pwrP -and [int]$pwrP.HdmiConverter -eq 3 -and $null -ne $pwrP.HotplugKept -and [int]$pwrP.HotplugKept -eq 0) {
      Chk 0 'Display mode' "PS5 Slim VERDE display mode active$resTxt (monitor resolutions enabled, up to 4K@60Hz TMDS)."
    } else {
      Chk 0 'Display mode' 'Normal display mode (monitor resolutions enabled).'
    }
  } catch { }
  $wp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5wifi\Parameters' -ErrorAction SilentlyContinue
  # the driver records how far the chip start got (Stage 10 = ready); Stage 5 = the chip did not answer after the
  # firmware download, Windows still lists the adapter as OK and finds no networks
  if ($wp -and $null -ne $wp.Stage -and [int]$wp.Stage -ne 10) {
    Chk 2 'Wi-Fi' ("The Wi-Fi chip did not start (step $($wp.Stage), code 0x{0:X}). Switch the console off completely and start PSWloader again from GameOS." -f [int]$wp.LastErr) 'device:ps5wifi' }
  elseif ($wp -and [int]$wp.ScanCount -ge 10 -and [int]$wp.BssCount -eq 0) { Chk 1 'Wi-Fi' "The Wi-Fi driver runs but has found no networks in $($wp.ScanCount) scans." 'device:ps5wifi' }
  # v1.14: HDMI sound - the GPU's HD audio controller (AMD 1002,
  # class 0403), the HDMI codec (HDAUDIO 1002:AA01), whether the GPU driver started its audio part (its start log in the
  # active StateV2 generation: "dpaudio: start refused: <reason>" or "AUDIO_ENABLED set"), an HDMI output device and the
  # Windows audio services. A driver without HDMI audio (v1.2.1 / first v1.3 build) leaves Windows without any HDMI device.
  try {
    $gpuDev = @(Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\VEN_1002*' }) | Select-Object -First 1
    $hctl = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\VEN_1002*' -and @($_.CompatibleID) -match 'CC_0403' }) | Select-Object -First 1
    $hcod = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HDAUDIO\FUNC_01&VEN_1002&DEV_AA01*' }) | Select-Object -First 1
    $heps = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' })
    $hok = @($heps | Where-Object { $_.Status -eq 'OK' })
    $kmdAudio = ''
    try { $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'; $ga = (Get-ItemProperty $sv2 -ErrorAction Stop).Active
          $glog = [string](Get-ItemProperty "$sv2\Generations\$ga\Data\StartRecord" -ErrorAction Stop).Log
          if ($glog -match 'dpaudio: start refused: ([^;|]+)') { $kmdAudio = "refused: $($Matches[1].Trim())" } elseif ($glog -match 'AUDIO_ENABLED set') { $kmdAudio = 'on' } } catch { }
    $asrv = @(Get-Service Audiosrv, AudioEndpointBuilder -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'Running' })
    $hver = if ($hcod) { (Get-PnpDeviceProperty -InstanceId $hcod.InstanceId -KeyName DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data } else { '' }
    $edidAudio = $false
    if (-not $hok.Count -and $kmdAudio -eq 'on') {
      try {
        foreach ($mon in @(Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' })) {
          $eb = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Enum\$($mon.InstanceId)\Device Parameters" -Name EDID -ErrorAction SilentlyContinue).EDID
          if ($eb -and $eb.Length -ge 132 -and $eb[128] -eq 0x02) {
            if (($eb[131] -band 0x40) -ne 0) { $edidAudio = $true; break }
            $dtdOff = [int]$eb[130]
            $p = 132
            while ($p -lt (128 + $dtdOff) -and $p -lt $eb.Length) {
              $tag = ($eb[$p] -shr 5) -band 0x07
              $len = $eb[$p] -band 0x1F
              if ($tag -eq 1 -and $len -gt 0) { $edidAudio = $true; break }
              $p += 1 + $len
            }
            if ($edidAudio) { break }
          }
        }
      } catch { }
    }
    if ($script:RestartPending -and ($gpuDev -and ($gpuDev.Status -ne 'OK' -or -not $hctl -or $hctl.Status -ne 'OK' -or -not $hcod -or $hcod.Status -ne 'OK' -or $kmdAudio -like 'refused*'))) { Chk 1 'HDMI audio' 'HDMI audio activates after the restart.' }
    elseif (-not $gpuDev) { Chk 2 'HDMI audio' 'No HDMI sound - graphics adapter not detected.' 'hdmiaudio' }
    elseif ($gpuDev.Status -ne 'OK') { Chk 2 'HDMI audio' "No HDMI sound - the graphics driver is not running ($($gpuDev.Problem)), so HDMI audio cannot initialize." 'hdmiaudio' }
    elseif (-not $hctl) { Chk 2 'HDMI audio' 'The HDMI audio controller of the GPU is not there - the graphics driver may not run.' 'hdmiaudio' }
    elseif ($hctl.Status -ne 'OK') { Chk 2 'HDMI audio' "The HDMI audio controller reports a problem ($($hctl.Status))." 'hdmiaudio' }
    elseif (-not $hcod) { Chk 2 'HDMI audio' 'The HDMI audio codec was not found on the GPU audio controller.' 'hdmiaudio' }
    elseif ($hcod.Status -ne 'OK') { Chk 2 'HDMI audio' "The HDMI audio codec reports a problem ($($hcod.Status))." 'hdmiaudio' }
    elseif ($kmdAudio -like 'refused*') { Chk 2 'HDMI audio' "No HDMI sound - the graphics driver did not start its audio part ($($kmdAudio -replace '^refused: ', '')). Run the PSWloader updater to get the graphics driver with HDMI sound." 'hdmiaudio' }
    elseif ($asrv.Count) { Chk 2 'HDMI audio' "The Windows audio service is not running ($(($asrv | ForEach-Object { $_.Name }) -join ', '))." 'hdmiaudio' }
    elseif (-not $hok.Count -and $kmdAudio -eq 'on' -and $edidAudio) { Chk 1 'HDMI audio' "The HDMI audio codec is running, but Windows has no active HDMI output for this audio-capable display$(if ($hver) { " (HDMI codec driver $hver)" }). Run Troubleshoot to re-enumerate HDMI audio." 'hdmiaudio' }
    elseif (-not $hok.Count) { Chk 0 'HDMI audio' "Ready - the connected display has no speakers or takes no audio over HDMI$(if ($hver) { " (HDMI codec driver $hver)" })." }
    else { Chk 0 'HDMI audio' "$($hok[0].FriendlyName) is active$(if ($hver) { ", HDMI codec driver $hver" })." }
  } catch { Chk 1 'HDMI audio' "The HDMI sound check could not run: $($_.Exception.Message)" }
  # v1.15 (PS5 Pro): a Pro gets its 60 compute units and the GPU clock control only with
  # the native Viola GPU firmware (as PS5 Linux). ps5pwr 1.27+ hears it from the graphics driver (0.7.216.1233+):
  # ViolaState 1 = Viola firmware, WGPs enabled (ViolaWgpAfter of 30); 2 = base firmware, SMU blocked. Only on a Pro.
  if ($script:Console.gpu -in @('13DA', '13DC')) {
    $vp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
    $vAllPresent = (@('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin') | Where-Object {
      $p = "$env:SystemRoot\System32\drivers\$_"; (Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 0
    }).Count -eq 8
    if ($null -eq $vp -or $null -eq $vp.ViolaState) { Chk 1 'PS5 Pro GPU' 'No report from the graphics driver about the PS5 Pro GPU firmware yet (graphics driver 0.7.216.1233 and ps5pwr 1.27 report it).' 'progpu' }
    elseif ([int]$vp.ViolaState -eq 1 -and [int]$vp.ViolaWgpAfter -ge 30) { Chk 0 'PS5 Pro GPU' 'Native PS5 Pro GPU firmware - all 60 compute units are active.' }
    elseif ([int]$vp.ViolaState -eq 1) { $vRes = if ($null -ne $vp.ViolaWgpResult) { $v64 = [int64]$vp.ViolaWgpResult; if ($v64 -gt 2147483647) { [int]($v64 - 4294967296) } else { [int]$v64 } } else { -1 }; Chk 1 'PS5 Pro GPU' "Native PS5 Pro GPU firmware, but only $([int]$vp.ViolaWgpAfter * 2) compute units are active (60 requested, result $vRes)." 'progpu' }
    elseif ($vAllPresent) { Chk 1 'PS5 Pro GPU' 'PS5 Pro GPU firmware files are staged - restart Windows once to activate all 60 compute units.' 'restart' }
    else { Chk 2 'PS5 Pro GPU' 'The PS5 Pro GPU runs with the base PS5 firmware - fewer compute units and no GPU clock control. Run Troubleshoot to sync Viola firmware from the EFI partition, or cold-boot once from GameOS with the latest PSWloader.elf.' 'progpu' }
  }
  # internal M.2: the PS5 NVMe filter on every NVMe in the slot
  $nv = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and @($_.CompatibleID) -contains 'PCI\CC_010802' })
  foreach ($n in $nv) {
    $lf = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($n.InstanceId)" -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters
    if ($n.Status -ne 'OK') { Chk 2 'Internal M.2 SSD' "The SSD reports a problem ($($n.Status))." }
    elseif (@($lf) -notcontains 'ps5nvmsi') { Chk 1 'Internal M.2 SSD' 'The PS5 NVMe filter is missing; PSWloader Watch adds it at the next start.' 'm2filter' }
    else { $dk = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -eq 'NVMe' } | Select-Object -First 1
           Chk 0 'Internal M.2 SSD' "$(if ($dk) { "$($dk.FriendlyName), $([math]::Round($dk.Size / 1GB)) GB" } else { $n.FriendlyName }) - ready." }
  }
  # v1.18 (PSWloader v1.4-PRE1.2): Native UASP when all multi-MSI xHCI controllers are pinned to 1 MSI on CPU 0, else BOT (pswbot.sys).
  $uip = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
  $uaspDrv = Get-CimInstance Win32_SystemDriver -Filter "Name='UASPStor'" -ErrorAction SilentlyContinue
  $uld = [string]$uaspDrv.PathName
  $xhci1MsiOk = $true
  try {
    foreach ($xd in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and @($_.CompatibleID) -contains 'PCI\CC_0C0330' })) {
      $xk = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($xd.InstanceId)"
      if ((Get-ItemProperty $xk -Name Service -ErrorAction SilentlyContinue).Service -ne 'USBXHCI') { continue }
      $xmax = 0; try { $xmax = [int](Get-PnpDeviceProperty -InstanceId $xd.InstanceId -KeyName 'DEVPKEY_PciDevice_InterruptMessageMaximum' -ErrorAction Stop).Data } catch { }
      if ($xmax -le 1) { continue }
      if ((Get-ItemProperty "$xk\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit -ne 1) { $xhci1MsiOk = $false; break }
    }
  } catch { $xhci1MsiOk = $false }
  $uipIsBot = $uip -match '(?i)\\pswbot\.sys$'; $uipIsUasp = $uip -match '(?i)\\uaspstor\.sys$'
  $uldIsBot = $uld -match '(?i)\\pswbot\.sys$'; $uldIsUasp = $uld -match '(?i)\\uaspstor\.sys$'
  $pswUsb = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -ErrorAction SilentlyContinue
  $nuOk = ($pswUsb -and $pswUsb.UsbNativeUasp -eq 1 -and $pswUsb.UsbForceBot -ne 1 -and $pswUsb.UsbUaspFallback -ne 1)
  if ($uipIsUasp -and (-not $nuOk -or -not $xhci1MsiOk)) { Chk 1 'USB disk mode' 'USB disks use Native UASP without explicit opt-in or 1-MSI xHCI pinning, which can crash or corrupt data.' 'usbbot' }
  elseif ($uaspDrv.State -eq 'Running' -and (($uipIsBot -and -not $uldIsBot) -or ($uipIsUasp -and -not $uldIsUasp))) { Chk 1 'USB disk mode' 'USB disk mode change takes effect after the next restart.' }
  elseif ($uipIsUasp -and $nuOk -and $xhci1MsiOk) { Chk 0 'USB disk mode' 'USB disks run Native UASP (experimental opt-in, 1-MSI verified).' }
  elseif ($uip) {
    if ($pswUsb -and $pswUsb.UsbUaspFallback -eq 1) { Chk 0 'USB disk mode' 'USB disks run Bulk-Only (automatic fallback after a UASP error).' }
    else { Chk 0 'USB disk mode' 'USB disks run Bulk-Only (safe default mode).' }
  }
  # v1.16.0 / v1.18.0 (PSWloader v1.3.4-r9): generic PCVR / VR readiness check (Vulkan ICD x64/WoW64, ADL, COM+MF H.264 MFT, USB suspend off, OpenXR runtime, clean DWM MPO)
  try {
    $vk64Ok = @((Get-ItemProperty 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers' -ErrorAction SilentlyContinue).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' -and (Test-Path $_.Name) }).Count -gt 0
    $vk32Ok = @((Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers' -ErrorAction SilentlyContinue).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' -and (Test-Path $_.Name) }).Count -gt 0
    $mpoBroken = ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name OverlayTestMode -ErrorAction SilentlyContinue).OverlayTestMode -eq 5)
    $usbNoSusp = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' -Name DisableSelectiveSuspend -ErrorAction SilentlyContinue).DisableSelectiveSuspend -eq 1)
    $gpuClsBase = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    $gProps = @(Get-ChildItem $gpuClsBase -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } |
      ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
      Where-Object { $_.VulkanDriverName -and (@($_.VulkanDriverName)[0] -match '(?i)(ps5gpu|bc250kmd)\.inf') }) | Select-Object -First 1
    if (-not $gProps) { $gProps = Get-ItemProperty "$gpuClsBase\0000" -ErrorAction SilentlyContinue }
    $vk64Path = if ($gProps -and $gProps.VulkanDriverName) { [string]@($gProps.VulkanDriverName)[0] } else { '' }
    $dsRoot = if ($vk64Path) { Split-Path (Split-Path $vk64Path -Parent) -Parent } else { '' }
    $adlOk = [bool]($dsRoot -and (Test-Path (Join-Path $dsRoot 'adl\atiadlxx.dll')))
    $mftDll = if ($dsRoot) { Join-Path $dsRoot 'mft\amdgpu_wddm_mft_h264.dll' } else { '' }
    if (-not ($mftDll -and (Test-Path $mftDll))) {
      $mftCand = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_*\mft\amdgpu_wddm_mft_h264.dll" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
      if ($mftCand) { $mftDll = $mftCand.FullName }
    }
    $mftStaged = [bool]($mftDll -and (Test-Path $mftDll))
    $mftOk = $false
    if ($mftStaged) {
      $hklm64 = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
      try {
        $kInproc = $hklm64.OpenSubKey('SOFTWARE\Classes\CLSID\{A32438F0-0D79-4CA9-A5BF-9F3C80837253}\InprocServer32')
        $kTf = $hklm64.OpenSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\A32438F0-0D79-4CA9-A5BF-9F3C80837253')
        $kCat = $hklm64.OpenSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\Categories\F79EAC7D-E545-4387-BDEE-D647D7BDE42A\A32438F0-0D79-4CA9-A5BF-9F3C80837253')
        $curDll = if ($kInproc) { [string]$kInproc.GetValue('') } else { '' }
        $curTm = if ($kInproc) { [string]$kInproc.GetValue('ThreadingModel') } else { '' }
        $curFl = if ($kTf) { $kTf.GetValue('MFTFlags') } else { $null }
        $curAttr = if ($kTf) { @($kTf.GetValue('Attributes')) } else { @() }
        $curIn = if ($kTf) { @($kTf.GetValue('InputTypes')) } else { @() }
        $curOut = if ($kTf) { @($kTf.GetValue('OutputTypes')) } else { @() }
        $hasCat = ($null -ne $kCat)
        if ($kInproc) { $kInproc.Close() }; if ($kTf) { $kTf.Close() }; if ($kCat) { $kCat.Close() }
        $mftOk = [bool]($curDll -and (Test-Path $curDll) -and ($curTm -ieq 'Both') -and ([int]$curFl -gt 0) -and ($curAttr.Count -gt 0) -and ($curIn.Count -ge 32) -and ($curOut.Count -ge 32) -and $hasCat)
      } finally { $hklm64.Close() }
    }
    $oxr = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Khronos\OpenXR\1' -Name ActiveRuntime -ErrorAction SilentlyContinue).ActiveRuntime
    $vrParts = @()
    if ($vk64Ok -and $vk32Ok) { $vrParts += 'Vulkan ICD x64+x86' } elseif ($vk64Ok) { $vrParts += 'Vulkan ICD x64' } else { $vrParts += 'Vulkan ICD missing' }
    if ($adlOk) { $vrParts += 'ADL' }
    if ($mftStaged) { if ($mftOk) { $vrParts += 'H.264 MFT' } else { $vrParts += 'H.264 MFT not registered' } }
    if ($mpoBroken) { $vrParts += 'stale OverlayTestMode=5 (causes DWM DX12 crashes)' }
    if ($usbNoSusp) { $vrParts += 'USB suspend off' }
    if ($oxr) { $vrParts += ('OpenXR: ' + (Split-Path $oxr -Leaf)) }
    if ($vk64Ok -and $usbNoSusp -and -not $mpoBroken -and (-not $mftStaged -or $mftOk)) { Chk 0 'PCVR / VR readiness' (($vrParts -join ', ') + '.') }
    else { Chk 1 'PCVR / VR readiness' (($vrParts -join ', ') + ' (use Troubleshoot to repair).') 'pcvr' }
  } catch { }
  # code 28 = no driver: about 20 Sony PCI functions of the console have no Windows driver - expected, not counted
  # v1.4.1: if the user intentionally disabled PS5BT\BTHX\* (code 22) because another USB/PCI Bluetooth radio is active, do not flag it
  $allPnpEnt = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)
  $hasOtherActiveBt = (@($allPnpEnt | Where-Object { $_.PNPClass -eq 'Bluetooth' -and $_.ConfigManagerErrorCode -eq 0 -and $_.PNPDeviceID -notlike 'PS5BT\BTHX*' -and ($_.PNPDeviceID -like 'USB\*' -or $_.PNPDeviceID -like 'PCI\*') }).Count -gt 0)
  $virtDispRx = '(?i)Virtual Desktop Monitor|Parsec Virtual Display|IddSampleDriver|Indirect Display|Meta Virtual Monitor|Oculus Virtual|Steam Streaming|Virtual Display Driver|Apollo|Sunshine Virtual|Spacedesk|Amyuni|LuminonCore'
  $bad = @($allPnpEnt | Where-Object {
    $_.PNPDeviceID -match '(?i)^(PCI\\VEN_(104D|1002|1022|14C3|1B4B)&|PS5BT\\|ACPI\\MSFT0101|HDAUDIO\\FUNC_01&VEN_1002)' -and
    $_.ConfigManagerErrorCode -notin 0, 28 -and
    $_.Service -notin @('bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx') -and
    -not ($hasOtherActiveBt -and $_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -like 'PS5BT\BTHX*') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.Name -match $virtDispRx) -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and -not $_.Service -and $_.PNPDeviceID -match '^PCI\\VEN_(104D|1022)&') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -match '^ROOT\\(KDNIC|COMPOSITEBUS)\\') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -like 'SWD\MMDEVAPI\*') -and
    -not ($_.PNPDeviceID -match '^PCI\\VEN_1022&DEV_13E[CF]' -and $_.ConfigManagerErrorCode -eq 12) -and
    -not ($script:RestartPending -and $_.PNPDeviceID -like 'PCI\VEN_1002&DEV_13EA*') -and
    -not ($_.PNPDeviceID -like 'SWD\SYNTHETICGAMEPADENUM\*')
  })
  if ($bad.Count) { Chk 1 'Other devices' ("$($bad.Count) device(s) with a problem: " + (($bad | Select-Object -First 3 | ForEach-Object { "$($_.Name) (code $($_.ConfigManagerErrorCode))" }) -join ', ') + '. Run Troubleshoot to re-enable or restart.') 'otherdevs' } else { Chk 0 'Other devices' 'No device reports a problem.' }
  # v1.19: Bluetooth & DualSense controller integration check (bthserv, BT RAM firmware, GameOS pairing sync, PSWController daemon)
  try {
    $btIssues = New-Object System.Collections.Generic.List[string]
    $btSev = 0
    $bthSvc = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
    if (-not $bthSvc -or $bthSvc.StartType -eq 'Disabled') {
      $btIssues.Add('Windows Bluetooth Support Service (bthserv) is disabled')
      $btSev = 2
    } elseif ($bthSvc.Status -ne 'Running') {
      $btIssues.Add('Windows Bluetooth Support Service (bthserv) is stopped')
      if ($btSev -lt 1) { $btSev = 1 }
    }
    if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5btx') {
      $btFwFiles = @(Get-ChildItem "$env:SystemRoot\System32\drivers\BT_RAM_CODE_*.bin" -ErrorAction SilentlyContinue)
      if ($btFwFiles.Count -eq 0) {
        $btIssues.Add('Bluetooth controller firmware (BT_RAM_CODE_*.bin) is missing in System32\drivers')
        $btSev = 2
      }
    }
    $ctrlExe = "$env:ProgramFiles\PSWloader\PSWController.exe"
    $ctrlTask = Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue
    $ctrlRun = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'PSWloader Controller' -ErrorAction SilentlyContinue).'PSWloader Controller'
    if (-not (Test-Path -LiteralPath $ctrlExe)) {
      $btIssues.Add('PSWController.exe is missing')
      if ($btSev -lt 1) { $btSev = 1 }
    } elseif (-not $ctrlTask -and -not $ctrlRun) {
      $btIssues.Add('PSWController autostart entry is missing')
      if ($btSev -lt 1) { $btSev = 1 }
    } else {
      $exCheck = @(Get-Process explorer -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -First 1)
      $exMin = if ($exCheck.Count) { ((Get-Date) - $exCheck[0].StartTime).TotalMinutes } else { 0 }
      $extMapper = @(Get-Process DS4Windows, DualSenseX, DSX, reWASD -ErrorAction SilentlyContinue).Count -gt 0
      $ctrlStartupDisabled = [bool]($ctrlTask -and $ctrlTask.State -eq 'Disabled')
      foreach ($saKey in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run')) {
        try {
          $saBytes = (Get-ItemProperty -LiteralPath $saKey -Name 'PSWloader Controller' -ErrorAction SilentlyContinue).'PSWloader Controller'
          if ($saBytes -is [byte[]] -and $saBytes.Length -gt 0 -and (($saBytes[0] -band 1) -eq 1)) { $ctrlStartupDisabled = $true }
        } catch { }
      }
      if (-not $script:RestartPending -and $exCheck.Count -gt 0 -and $exMin -ge 3.0 -and -not $extMapper -and -not $ctrlStartupDisabled -and -not (Get-Process PSWController -ErrorAction SilentlyContinue)) {
        $btIssues.Add('DualSense desktop/RGB service (PSWController) is not running')
        if ($btSev -lt 1) { $btSev = 1 }
      }
    }
    $btSyncProp = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\BluetoothSync' -ErrorAction SilentlyContinue
    if ($btSyncProp -and [string]$btSyncProp.Status -eq 'error') {
      $btIssues.Add('GameOS Bluetooth pairing sync reported an error')
      if ($btSev -lt 1) { $btSev = 1 }
    } elseif ((Test-Path -LiteralPath 'C:\PSWloader\ps5-bt-sync.json') -and (-not $btSyncProp -or [string]$btSyncProp.Status -ne 'ok')) {
      $btIssues.Add('pending GameOS Bluetooth pairings waiting for sync')
      if ($btSev -lt 1) { $btSev = 1 }
    }
    if ($btSev -gt 0) {
      Chk $btSev 'Bluetooth & controller' (($btIssues -join '; ') + '. Run Troubleshoot to repair.') 'bluetooth'
    } else {
      $syncNote = if ($btSyncProp -and [int]$btSyncProp.FoundCount -gt 0) { ", $([int]$btSyncProp.FoundCount) GameOS pairing(s) synced" } else { '' }
      Chk 0 'Bluetooth & controller' "Bluetooth service, DualSense controller daemon and pairing sync ready$syncNote."
    }
  } catch { }
  $t = Get-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction SilentlyContinue
  if ($t -and $t.State -ne 'Disabled' -and (Test-Path -LiteralPath 'C:\PSWloader\selfcheck\PSWWatch.ps1')) { Chk 0 'PSWloader Watch' 'The background check is active.' } else { Chk 1 'PSWloader Watch' 'The background check is not active or its script is missing.' 'watchtask' }
  # v1.19: Core PSWloader Scheduled Tasks & script integrity (Dashboard SYSTEM helpers, PostBoot, BluetoothSync, Diagnostics)
  try {
    $coreTaskSpecs = @(
      @('PSW-BootConfirm',             'C:\ps5-work\ps5-postboot.ps1'),
      @('PSW-BluetoothSync',           'C:\ps5-work\PSWBluetoothSync.ps1'),
      @('PSWloader Check',             "$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1"),
      @('PSWloader Support Zip',       "$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1"),
      @('PSWloader Boot Manager',      ''),
      @('PSWloader Fix',               "$env:ProgramFiles\PSWloader\PSWFix.ps1"),
      @('PSWloader Power',             "$env:ProgramFiles\PSWloader\PSWPowerApply.ps1"),
      @('PSWloader Update',            "$env:ProgramFiles\PSWloader\PSWUpdateRun.ps1"),
      @('PSWloader Overlay Collector', "$env:ProgramFiles\PSWloader\PSWOverlay.exe"),
      @('PSWloader Diagnostics',       "$env:ProgramFiles\PSWloader\PSWDiagUpload.ps1"),
      @('PSWloader Heartbeat',         "$env:ProgramFiles\PSWloader\PSWDiagUpload.ps1")
    )
    $badCoreTasks = New-Object System.Collections.Generic.List[string]
    foreach ($tspec in $coreTaskSpecs) {
      $ctObj = Get-ScheduledTask -TaskName $tspec[0] -ErrorAction SilentlyContinue
      if (-not $ctObj) { $badCoreTasks.Add("$($tspec[0]) (missing)") }
      elseif ($ctObj.State -eq 'Disabled') { $badCoreTasks.Add("$($tspec[0]) (disabled)") }
      elseif ($tspec[1] -and -not (Test-Path -LiteralPath $tspec[1])) { $badCoreTasks.Add("$($tspec[0]) (script missing)") }
    }
    if ($badCoreTasks.Count -gt 0) {
      $ctSev = if ($badCoreTasks | Where-Object { $_ -match 'PSW-BootConfirm|PSWloader Power|PSWloader Check|PSWloader Fix' }) { 2 } else { 1 }
      Chk $ctSev 'Core tasks' "$($badCoreTasks.Count) PSWloader task(s) need repair: $($badCoreTasks -join ', '). Run Troubleshoot to restore." 'coretasks'
    } else {
      Chk 0 'Core tasks' "All $($coreTaskSpecs.Count) PSWloader system tasks are registered and active."
    }
  } catch { }
  # v1.8 (crashed tasks and services belong into Health and troubleshooting; a task that ended with an error was
  # not shown anywhere before): PSWloader's background tasks. The ThermalManager starts two minutes after the
  # sign-in; a task that ended without an error (result 0) had nothing to do.
  $ex = @(Get-Process explorer -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -First 1)
  $signedInMin = if ($ex.Count) { ((Get-Date) - $ex[0].StartTime).TotalMinutes } else { 0 }
  foreach ($bt in @(@('PSW-ThermalManager', 'Thermal control', $true), @('PSW-ThermalGuard', 'Thermal guard', $false), @('PSW-PowerButton', 'Power button', $false))) {
    $tk = Get-ScheduledTask -TaskName $bt[0] -ErrorAction SilentlyContinue
    if (-not $tk) { Chk 2 $bt[1] "The task $($bt[0]) is missing - run Troubleshoot to restore it." "task:$($bt[0])"; continue }
    $ti = $tk | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue; $res = [int64]$ti.LastTaskResult
    if ($tk.State -eq 'Running') { Chk 0 $bt[1] 'Running.' }
    elseif ($bt[0] -eq 'PSW-PowerButton' -and (Get-Process -Name 'PSWPowerButton' -ErrorAction SilentlyContinue)) { Chk 0 $bt[1] 'Running.' }
    elseif ($tk.State -eq 'Disabled') { Chk 2 $bt[1] "The task $($bt[0]) is turned off." "task:$($bt[0])" }
    elseif ($res -eq 0x41301) {
      Start-Sleep -Seconds 2
      $tk = Get-ScheduledTask -TaskName $bt[0] -ErrorAction SilentlyContinue
      $ti = $tk | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue; $res = [int64]$ti.LastTaskResult
      if (($tk -and $tk.State -eq 'Running') -or $res -eq 0x41301) { Chk 0 $bt[1] 'Running.' }
      else { Chk 2 $bt[1] ("Not running - the task $($bt[0]) stopped with error 0x{0:X}" -f $res + $(if ($ti.LastRunTime) { " (started $($ti.LastRunTime.ToString('yyyy-MM-dd HH:mm')))" }) + '.') "task:$($bt[0])" }
    }
    elseif ($bt[2] -and $signedInMin -lt 5) { Chk 0 $bt[1] 'Starts two minutes after the sign-in.' }
    elseif ($res -eq 0) { Chk 0 $bt[1] 'Not running - it ended without an error.' }
    elseif (($res -eq 0x41303 -or ($ti.LastRunTime -and $ti.LastRunTime.Year -le 2000)) -and $script:RestartPending) { Chk 0 $bt[1] 'Starts after the next restart.' }
    else { Chk 2 $bt[1] ("Not running - the task $($bt[0]) stopped with error 0x{0:X}" -f $res + $(if ($ti.LastRunTime) { " (started $($ti.LastRunTime.ToString('yyyy-MM-dd HH:mm')))" }) + '.') "task:$($bt[0])" }
  }
  # services of PSWloader that should run, and services Windows saw stopping unexpectedly in the last 24 hours
  foreach ($sv in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(psw|ps5|bc250)' -and $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' })) {
    if ($script:RestartPending -and $sv.Name -in @('ps5cmos', 'ps5pwr')) {
      Chk 1 "Service $($sv.Name)" "Starts after the restart (state $($sv.State))."
    } else {
      Chk 2 "Service $($sv.Name)" "The service is not running (state $($sv.State), exit code $($sv.ExitCode))." "service:$($sv.Name)"
    }
  }
  $svcSince = (Get-Date).AddDays(-1)
  try {
    $svcClrFile = "$env:ProgramData\PSWloader\services-cleared-at.txt"
    if (Test-Path -LiteralPath $svcClrFile) {
      $svcClr = [datetime]::Parse((Get-Content -LiteralPath $svcClrFile -Raw).Trim(), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
      if ($svcClr -gt $svcSince) { $svcSince = $svcClr }
    }
  } catch { }
  $benignSvcRx = '(?i)^(Steam Client Service|Microsoft Office Click-to-Run|ClickToRunSvc|vgc|Vanguard|Print Spooler|Spooler|GamingServices|GamingServicesNet|Xbox|EpicOnlineServices|BattlEye|EasyAntiCheat|EA Background Service|EABackgroundService|Ubisoft|Razer|Corsair|iCUE|LGHUB|Logi|Armoury|Asus|MSI|NZXT|GoogleUpdater|gupdate|MicrosoftEdge|OneDrive|Adobe|Bonjour|Tailscale|ZeroTier|NordVPN|Mullvad|ProtonVPN|Cloudflare|Web Threat Defense|webthreatdef|Web\s*威胁防御|MoJie|Energy Server Service queencreek|Intel.*|Nahimic|WavesSysSvc|Realtek|DisplayLink)'
  $crashedAll = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Service Control Manager'; Id = 7031, 7034; StartTime = $svcSince } -ErrorAction SilentlyContinue)
  $crashed = @($crashedAll | Where-Object {
    $sn = [string]$_.Properties[0].Value
    $sn -match '(?i)^(psw|ps5|bc250)' -and $sn -notmatch $benignSvcRx
  })
  if ($crashed.Count) {
    $names = @($crashed | ForEach-Object { [string]$_.Properties[0].Value } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Count)x)" })
    Chk 1 'Services' "PSWloader services stopped unexpectedly in the last 24 hours: $($names -join ', ') (Event Log: System ID 7031/7034; support zip: events\System-errors.txt & games\game-anticheat-logs.txt)." 'servicecrashes' }
  else { Chk 0 'Services' 'No PSWloader service stopped unexpectedly in the last 24 hours.' }
  $c = Get-PSDrive C -ErrorAction SilentlyContinue; $gb = if ($c) { [math]::Round($c.Free / 1GB, 1) } else { 0 }
  Chk 0 'Free space' "$gb GB free on C:."
  # v1.19: Virtual memory (pagefile) check - PS5 shares 16 GB GDDR6 between VRAM and Windows RAM, so disabling pagefile causes DX12 game crashes
  try {
    $pfUsages = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
    $pfTotalMb = [int](($pfUsages | Measure-Object -Property AllocatedBaseSize -Sum).Sum)
    $mmProp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -ErrorAction SilentlyContinue
    $pfCfg = @($mmProp.PagingFiles | Where-Object { $_ -and "$_".Trim() -ne '' })
    $isWtg = $false
    try { if ([int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'PortableOperatingSystem' -ErrorAction SilentlyContinue).PortableOperatingSystem -eq 1) { $isWtg = $true } } catch { }
    $bootBus = ''
    try { $bootBus = [string](Get-Disk -ErrorAction SilentlyContinue | Where-Object { $_.IsBoot } | Select-Object -First 1 -ExpandProperty BusType) } catch { }
    if ($pfTotalMb -ge 4096) {
      Chk 0 'Virtual memory' "Pagefile active ($([math]::Round($pfTotalMb / 1024.0, 1)) GB allocated)."
    } elseif ($pfTotalMb -gt 0 -and $pfCfg.Count -gt 0) {
      Chk 1 'Virtual memory' "Pagefile is small ($pfTotalMb MB allocated) - games using shared VRAM can run out of memory. Run Troubleshoot to expand." 'pagefile'
    } elseif ($pfCfg.Count -gt 0 -and $script:RestartPending) {
      Chk 1 'Virtual memory' 'Pagefile configured - activates after the next restart.' 'restart'
    } elseif ($pfCfg.Count -gt 0 -and ($isWtg -or $bootBus -eq 'USB')) {
      Chk 1 'Virtual memory' 'Pagefile is configured, but Windows blocked it on this USB/Windows To Go drive. Use an internal M.2 NVMe or fixed USB SSD for full pagefile support.'
    } elseif ($pfCfg.Count -gt 0) {
      Chk 1 'Virtual memory' 'Pagefile configured - activates after the next restart.' 'restart'
    } else {
      Chk 2 'Virtual memory' 'Windows pagefile is turned off - games can crash when RAM and shared VRAM fill up. Run Troubleshoot to enable.' 'pagefile'
    }
  } catch { }
  $crashSince = (Get-Date).AddDays(-7)
  try {
    $crClrFile = "$env:ProgramData\PSWloader\crashes-cleared-at.txt"
    if (Test-Path -LiteralPath $crClrFile) {
      $crClr = [datetime]::Parse((Get-Content -LiteralPath $crClrFile -Raw).Trim(), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
      if ($crClr -gt $crashSince) { $crashSince = $crClr }
    }
  } catch { }
  $dumps = @(Get-ChildItem "$env:SystemRoot\Minidump" -Filter *.dmp -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $crashSince } | Sort-Object LastWriteTime -Descending)
  if ($dumps.Count) {
    $latestDmp = $dumps[0].Name
    if ($dumps.Count -eq 1) {
      Chk 1 'Crashes' "Windows stopped with an error once in the last 7 days (log: C:\Windows\Minidump\$latestDmp; support zip: windows\minidump\ & events\critical-drivers-and-crashes.txt)." 'crashes'
    } else {
      Chk 1 'Crashes' "Windows stopped with an error $($dumps.Count) times in the last 7 days (latest: C:\Windows\Minidump\$latestDmp; support zip: windows\minidump\ & events\critical-drivers-and-crashes.txt)." 'crashes'
    }
  } else { Chk 0 'Crashes' 'No crash in the last 7 days.' }
  $up = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
  if ($up.Count) { Chk 0 'Network' "Connected ($(($up | ForEach-Object { switch ([int]$_.NdisPhysicalMedium) { 9 { 'Wi-Fi' } 14 { 'Ethernet' } 10 { 'Bluetooth' } default { $_.Name } } }) -join ', '))." } else { Chk 0 'Network' 'Not connected to a network.' }
  # v1.10: read/write check of every drive with a letter (internal, USB, sticks) - up to 512 MiB written and read
  # back per drive, MB/s = 10^6 bytes like GameOS. The check runs at every start and every 6 hours: each write pass stops after
  # 2.5 s (slow sticks), all drives together after 30 s. drive-check.json in the zip has the values (no serials, no labels).
  try {
    if (-not ('PswDriveTest' -as [type])) { Add-Type -TypeDefinition $PswDriveTestCs -ErrorAction Stop }
    $inv = [Globalization.CultureInfo]::InvariantCulture; $dStart = Get-Date; $drv = New-Object System.Collections.Generic.List[object]
    $errText = @{ 5 = 'no write access'; 19 = 'the drive is write-protected'; 112 = 'the drive is full'; 21 = 'the drive is not ready'; 1117 = 'I/O error'; 23 = 'data error (CRC)'; 483 = 'hardware error'; 1167 = 'the drive was disconnected' }
    $prevDrives = @{}
    foreach ($pf in @($ResultFile, "$env:ProgramData\PSWloader\dashboard\checks.json")) {
      if ($pf -and (Test-Path -LiteralPath $pf)) {
        try {
          $pj = Get-Content -LiteralPath $pf -Raw -ErrorAction Stop | ConvertFrom-Json
          foreach ($pd in @($pj.drives)) {
            if ($pd -and $pd.drive -and -not $prevDrives.ContainsKey([string]$pd.drive)) { $prevDrives[[string]$pd.drive] = $pd }
          }
          if ($prevDrives.Count) { break }
        } catch { }
      }
    }
    function Get-DriveBusyState([string]$DriveLetter) {
      try {
        $ld = Get-CimInstance Win32_PerfFormattedData_PerfDisk_LogicalDisk -Filter "Name='$DriveLetter'" -ErrorAction Stop | Select-Object -First 1
        if ($ld) {
          return @{ Queue = [int]$ld.CurrentDiskQueueLength; BytesPerSec = [double]$ld.DiskReadBytesPersec + [double]$ld.DiskWriteBytesPersec; IdlePct = [int]$ld.PercentIdleTime }
        }
      } catch { }
      @{ Queue = 0; BytesPerSec = 0.0; IdlePct = 100 }
    }
    $busyDisks = @{}
    foreach ($v in @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and [string]$_.DriveType -in 'Fixed', 'Removable' -and $_.FileSystem } | Sort-Object DriveLetter)) {
      $dl = "$($v.DriveLetter):"; $dk = $null; $pt = $null
      try {
        $pt = Get-Partition -DriveLetter $v.DriveLetter -ErrorAction Stop
        if ($pt -and ([string]$pt.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $pt.IsSystem)) { continue }
        $dk = $pt | Get-Disk -ErrorAction Stop
      } catch { }
      $model = if ($dk -and $dk.FriendlyName) { [string]$dk.FriendlyName } else { 'Drive' }; $bus = if ($dk) { [string]$dk.BusType } else { [string]$v.DriveType }
      $desc = [string]::Format($inv, '{0} ({1}, {2}, {3:N0} GB)', $model, $bus, $v.FileSystem, $v.Size / 1e9)
      $rec = [ordered]@{ drive = $dl; model = $model; bus = $bus; fileSystem = [string]$v.FileSystem; sizeGB = [math]::Round($v.Size / 1e9, 1); freeGB = [math]::Round($v.SizeRemaining / 1e9, 1)
                         testedMB = 0; writeMBs = $null; readMBs = $null; writeSec = $null; readSec = $null; verified = $false; contended = $false; result = ''; error = $null }
      if ($SkipDriveBench -and $prevDrives.ContainsKey($dl) -and $prevDrives[$dl].verified) {
        $pd = $prevDrives[$dl]
        $rec.readMBs = $pd.readMBs; $rec.writeMBs = $pd.writeMBs; $rec.verified = $true; $rec.contended = [bool]$pd.contended; $rec.result = 'ok (cached)'
        Chk 0 "Drive $dl" ([string]::Format($inv, '{0}: write {1:N0} MB/s, read {2:N0} MB/s (verified).', $desc, [int]$rec.writeMBs, [int]$rec.readMBs))
        $drv.Add($rec); continue
      }
      if ($dk -and $busyDisks.ContainsKey([int]$dk.Number)) {
        $prev = $prevDrives[$dl]
        if ($prev -and $prev.verified) {
          if ($null -ne $prev.readMBs) { $rec.readMBs = [int]$prev.readMBs }
          if ($null -ne $prev.writeMBs) { $rec.writeMBs = [int]$prev.writeMBs }
          $rec.verified = [bool]$prev.verified
        }
        $rec.contended = $true; $rec.result = 'skipped: drive busy'
        Chk 0 "Drive $dl" "$desc - drive is busy right now, write test skipped."
        $drv.Add($rec); continue
      }
      if (((Get-Date) - $dStart).TotalSeconds -gt 45) { $rec.result = 'skipped: time limit'; Chk 0 "Drive $dl" "$desc - not tested, the drive check reached its time limit."; $drv.Add($rec); continue }
      if ($v.Size -lt 4GB -and $dl -ne 'C:') { $rec.result = 'skipped: helper partition (< 4 GB)'; Chk 0 "Drive $dl" "$desc - small helper/boot partition, write test skipped."; $drv.Add($rec); continue }
      if ($v.SizeRemaining -lt 1GB) {
        $rec.result = 'skipped: less than 1 GB free'
        Chk 0 "Drive $dl" "$desc - not tested (less than 1 GB free)."
        $drv.Add($rec); continue
      }
      $isNvme = ($bus -eq 'NVMe')
      $blkMB = if ($isNvme -and $v.SizeRemaining -ge 1280MB) { 32 } else { 16 }
      $alignBytes = [int64]($blkMB * 1MB)
      $size = [int64]([math]::Min([double]256MB, [math]::Floor(([double]$v.SizeRemaining - 512MB) / [double]$alignBytes) * [double]$alignBytes))   # [double]: PS 5.1 picks Min(Int32, Int32) otherwise
      if ($size -lt 32MB) { $blkMB = 16; $size = [int64]([math]::Min([double]256MB, [math]::Floor(([double]$v.SizeRemaining - 512MB) / 16MB) * 16MB)) }
      $qWait = Get-DriveBusyState $dl
      for ($wi = 0; $wi -lt 12 -and ($qWait.Queue -gt 1 -or $qWait.BytesPerSec -ge 20MB); $wi++) {
        Start-Sleep -Milliseconds 500
        $qWait = Get-DriveBusyState $dl
      }
      $busyBefore = ($qWait.Queue -ge 2 -or $qWait.BytesPerSec -ge 20MB)
      $anyActivity = ($qWait.Queue -ge 1 -or $qWait.BytesPerSec -ge 5MB)
      if ($busyBefore -and $bus -eq 'USB') {
        if ($dk) { $busyDisks[[int]$dk.Number] = $true }
        $prev = $prevDrives[$dl]
        if ($prev -and $prev.verified) {
          if ($null -ne $prev.readMBs) { $rec.readMBs = [int]$prev.readMBs }
          if ($null -ne $prev.writeMBs) { $rec.writeMBs = [int]$prev.writeMBs }
          if ($null -ne $prev.readSec) { $rec.readSec = [double]$prev.readSec }
          if ($null -ne $prev.writeSec) { $rec.writeSec = [double]$prev.writeSec }
          if ($null -ne $prev.testedMB) { $rec.testedMB = [int]$prev.testedMB }
          $rec.verified = [bool]$prev.verified
        }
        $rec.contended = $true
        $rec.result = 'skipped: drive busy'
        L "drive $dl (USB) busy before test (q=$($qWait.Queue) bps=$([math]::Round($qWait.BytesPerSec / 1MB, 1)) MB/s) -> skipped USB write benchmark"
        Chk 0 "Drive $dl" "$desc - drive is busy right now, write test skipped."
        $drv.Add($rec); continue
      }
      $pdDir = "$env:ProgramData\PSWloader"
      $useExcl = ($dl -eq $env:SystemDrive) -and (Test-Path -LiteralPath $pdDir)
      $seed = [int64](Get-Random -Minimum 1 -Maximum 2147483647)   # v1.15.1: was inside the comment above - the test ran with seed 0
      $useTemp = $false
      $testPath = if ($useExcl) { Join-Path $pdDir ".pswloader-drivecheck-$PID.tmp" } else { "$dl\.pswloader-drivecheck-$PID.tmp" }
      $r = [PswDriveTest]::Run($testPath, $size, 2500, $seed, $blkMB)
      if ($r.Stage -eq 'open' -and $r.Error -eq 5 -and $useExcl) { $useExcl = $false; $r = [PswDriveTest]::Run("$dl\.pswloader-drivecheck-$PID.tmp", $size, 2500, $seed, $blkMB) }
      if ($r.Stage -eq 'open' -and $r.Error -eq 5 -and $dl -eq $env:SystemDrive) { $useTemp = $true; $r = [PswDriveTest]::Run((Join-Path $env:TEMP "pswloader-drivecheck-$PID.tmp"), $size, 2500, $seed, $blkMB) }   # no admin: the root of C: is not writable
      $qAfter = Get-DriveBusyState $dl
      $busyAfter = ($qAfter.Queue -ge 2 -or $qAfter.BytesPerSec -ge 20MB)
      if ($qAfter.Queue -ge 1 -or $qAfter.BytesPerSec -ge 5MB) { $anyActivity = $true }
      $diskBusy = ($busyBefore -or $busyAfter)
      $rec.testedMB = [math]::Round($r.ReadBack / 1e6)
      if ($r.WriteSec -gt 0) { $rec.writeMBs = [math]::Round($(if ($r.WritePeakMedMBs -gt 0) { $r.WritePeakMedMBs } else { $r.Written / 1e6 / $r.WriteSec })); $rec.writeSec = [math]::Round($r.WriteSec, 3) }
      if ($r.ReadSec -gt 0) { $rec.readMBs = [math]::Round($(if ($r.ReadPeakMedMBs -gt 0) { $r.ReadPeakMedMBs } else { $r.ReadBack / 1e6 / $r.ReadSec })); $rec.readSec = [math]::Round($r.ReadSec, 3) }
      if ($r.Error -eq 0 -and $r.BadOffset -lt 0 -and $isNvme -and ($rec.readMBs -lt 800 -or $rec.writeMBs -lt 400)) {
        for ($try = 1; $try -le 2 -and ($rec.readMBs -lt 800 -or $rec.writeMBs -lt 400); $try++) {
          for ($wi = 0; $wi -lt 6; $wi++) {
            Start-Sleep -Milliseconds 500
            $qt = Get-DriveBusyState $dl
            if ($qt.Queue -le 1 -and $qt.BytesPerSec -lt 10MB) { break }
          }
          $qtB = Get-DriveBusyState $dl
          $seed2 = [int64](Get-Random -Minimum 1 -Maximum 2147483647)
          $p2 = if ($useExcl) { Join-Path $pdDir ".pswloader-drivecheck-$PID-r$try.tmp" } elseif ($useTemp) { Join-Path $env:TEMP "pswloader-drivecheck-$PID-r$try.tmp" } else { "$dl\.pswloader-drivecheck-$PID-r$try.tmp" }
          $r2 = [PswDriveTest]::Run($p2, [int64]([math]::Min($size, [int64]192MB)), 2500, $seed2, $blkMB)
          $qtA = Get-DriveBusyState $dl
          if ($r2.Error -eq 0 -and $r2.BadOffset -lt 0 -and $r2.ReadSec -gt 0 -and $r2.WriteSec -gt 0) {
            $w2 = [math]::Round($(if ($r2.WritePeakMedMBs -gt 0) { $r2.WritePeakMedMBs } else { $r2.Written / 1e6 / $r2.WriteSec }))
            $rd2 = [math]::Round($(if ($r2.ReadPeakMedMBs -gt 0) { $r2.ReadPeakMedMBs } else { $r2.ReadBack / 1e6 / $r2.ReadSec }))
            if ($rd2 -gt $rec.readMBs) { $rec.readMBs = $rd2; $rec.readSec = [math]::Round($r2.ReadSec, 3) }
            if ($w2 -gt $rec.writeMBs) { $rec.writeMBs = $w2; $rec.writeSec = [math]::Round($r2.WriteSec, 3) }
            $rec.testedMB = [math]::Max($rec.testedMB, [math]::Round($r2.ReadBack / 1e6))
            $retryQuiet = ($qtB.Queue -le 1 -and $qtB.BytesPerSec -lt 10MB -and $qtA.Queue -le 1 -and $qtA.BytesPerSec -lt 10MB)
            if ($retryQuiet -and $rec.readMBs -ge 800 -and $rec.writeMBs -ge 400) { $diskBusy = $false }
          }
        }
      }
      $preservedClean = $false
      if ($r.Error -eq 0 -and $r.BadOffset -lt 0) {
        $prev = $prevDrives[$dl]
        if ($prev -and $prev.verified -and (-not ($prev.PSObject.Properties['contended'] -and $prev.contended)) -and (-not ($prev.PSObject.Properties['model'] -and $prev.model) -or $prev.model -eq $model)) {
          $prevR = if ($null -ne $prev.readMBs) { [int]$prev.readMBs } else { 0 }
          $prevW = if ($null -ne $prev.writeMBs) { [int]$prev.writeMBs } else { 0 }
          $ratioHit = $isNvme -and $anyActivity -and (($prevR -gt 0 -and $rec.readMBs -gt 0 -and ($prevR / $rec.readMBs) -ge 2.5) -or ($prevW -gt 0 -and $rec.writeMBs -gt 0 -and ($prevW / $rec.writeMBs) -ge 2.5))
          if ($diskBusy -or $ratioHit) {
            $rawR = $rec.readMBs; $rawW = $rec.writeMBs
            if ($prevR -gt $rec.readMBs) { $rec.readMBs = $prevR; $preservedClean = $true }
            if ($prevW -gt $rec.writeMBs) { $rec.writeMBs = $prevW; $preservedClean = $true }
            if ($preservedClean) { L "drive $dl preserved clean baseline during background I/O (raw r=$rawR w=$rawW -> kept r=$($rec.readMBs) w=$($rec.writeMBs))" }
          }
        }
        $rec.contended = [bool]($diskBusy -and (-not $preservedClean))
      }
      $why = if ($errText.ContainsKey($r.Error)) { $errText[$r.Error] } else { "error $($r.Error)" }
      if ($r.BadOffset -ge 0) {
        $rec.result = 'data mismatch'; $rec.error = "first wrong byte at $($r.BadOffset)"
        Chk 2 "Drive $dl" ([string]::Format($inv, '{0}: the data read back differs from what was written (at {1:N0} MB). The drive or its connection may be faulty - back up your data.', $desc, $r.BadOffset / 1e6)) }
      elseif ($r.Error -and $r.Stage -eq 'open') { $rec.result = "not writable: $why"; $rec.error = $r.Error; Chk 0 "Drive $dl" "$desc - not tested, $why." }
      elseif ($r.Error -eq 112) { $rec.result = 'drive full'; $rec.error = 112; Chk 0 "Drive $dl" "$desc - not tested, the drive is full." }
      elseif ($r.Error) { $rec.result = "$($r.Stage) failed: $why"; $rec.error = $r.Error; Chk 2 "Drive $dl" "$desc - $($r.Stage) failed ($why). The drive or its connection may be faulty - back up your data." }
      else { $rec.verified = $true; $rec.result = 'ok'
        Chk 0 "Drive $dl" ([string]::Format($inv, '{0}: write {1:N0} MB/s, read {2:N0} MB/s - {3:N0} MB written and read back without errors.', $desc, $rec.writeMBs, $rec.readMBs, $rec.testedMB)) }
      L "drive $dl $($rec.result) write=$($rec.writeMBs) read=$($rec.readMBs) MB/s tested=$($rec.testedMB) MB contended=$($rec.contended)"
      $drv.Add($rec)
    }
    ConvertTo-Json -InputObject @($drv.ToArray()) -Depth 3 | Set-Content (Join-Path $Work 'drive-check.json') -Encoding UTF8
    $script:DriveCheck = @($drv.ToArray())
  } catch { Chk 0 'Drive check' "The read/write check could not run: $($_.Exception.Message)" }
  # v1.4.13: compute Start history BEFORE writing checks.txt / checks.json so checks.txt, checks.json, and summary.json stay 100% consistent.
  $script:BootHistoryLast = @()
  try {
    $evBh = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 12, 41, 6008, 1001, 1074 } -MaxEvents 400 -ErrorAction SilentlyContinue | Sort-Object TimeCreated)
    $bootsBh = @()
    foreach ($eBh in $evBh) {
      if ($eBh.Id -eq 12 -and $eBh.ProviderName -match 'Kernel-General') { $bootsBh += [pscustomobject]@{ Start = $eBh.TimeCreated; Before = 'normal'; BugCheck = '' }; continue }
      if (-not $bootsBh.Count) { continue }
      $btBh = $bootsBh[-1]
      if ($eBh.Id -eq 1001) { $btBh.Before = 'bug check'; if ($eBh.Message -match '0x[0-9a-fA-F]{8}') { $btBh.BugCheck = $Matches[0] } }
      elseif ($eBh.Id -eq 41 -and $btBh.Before -eq 'normal') { $btBh.Before = 'unexpected (power lost or hang)' }
      elseif ($eBh.Id -eq 6008 -and $btBh.Before -eq 'normal') { $btBh.Before = 'unexpected shutdown' }
    }
    $script:BootHistoryLast = @($bootsBh | Select-Object -Last 10)
    $updCutoffBh = $null
    if ($vj -and $vj.updatedAt) {
      try { $updCutoffBh = ([datetime]::Parse([string]$vj.updatedAt, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime() } catch { }
    }
    $shClrCutoff = $null
    try {
      $shClrFile = "$env:ProgramData\PSWloader\starthistory-cleared-at.txt"
      if (Test-Path -LiteralPath $shClrFile) {
        $shClrCutoff = ([datetime]::Parse((Get-Content -LiteralPath $shClrFile -Raw).Trim(), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime()
      }
    } catch { }
    $ageCutoffBh = (Get-Date).ToUniversalTime().AddDays(-7)
    $recentBadBh = @($script:BootHistoryLast | Where-Object {
      $_.Before -eq 'bug check' -and $_.Start.ToUniversalTime() -ge $ageCutoffBh -and (-not $updCutoffBh -or $_.Start.ToUniversalTime() -ge $updCutoffBh.AddMinutes(-2)) -and (-not $shClrCutoff -or $_.Start.ToUniversalTime() -gt $shClrCutoff)
    })
    $last3Bh = @($script:BootHistoryLast | Select-Object -Last 3)
    $last3CleanBh = ($last3Bh.Count -ge 3 -and @($last3Bh | Where-Object { $_.Before -ne 'normal' }).Count -eq 0)
    if ($recentBadBh.Count -ge 2 -and -not $last3CleanBh) {
      Chk 1 'Start history' "$($recentBadBh.Count) recent start(s) followed a crash or an unexpected shutdown (Event Log: System ID 41/1001/6008; support zip: dev\boot-history.txt & events\boots-and-shutdowns.txt)." 'starthistory'
    } elseif ($script:BootHistoryLast.Count) {
      $allBadCnt = @($script:BootHistoryLast | Where-Object { $_.Before -ne 'normal' }).Count
      Chk 0 'Start history' "$($script:BootHistoryLast.Count - $allBadCnt) of the last $($script:BootHistoryLast.Count) starts after a normal shutdown."
    }
  } catch { }
  # M.2 GPT backup status
  try {
    $m2MetaPath = 'C:\PSWloader\recovery\m2-gpt-meta.json'
    if (Test-Path -LiteralPath $m2MetaPath) {
      $m2Meta = Get-Content -LiteralPath $m2MetaPath -Raw -Encoding UTF8 | ConvertFrom-Json
      Chk 0 'M.2 GPT backup' "Saved ($($m2Meta.capturedUtc), CRC OK, $(@($m2Meta.partitions).Count) partition(s))."
    }
  } catch { }
  ($Checks | ForEach-Object { '{0,-8} {1,-22} {2}' -f @('ok', 'note', 'PROBLEM')[$_.State], $_.Name, $_.Detail }) | Set-Content (Join-Path $Work 'checks.txt') -Encoding UTF8
  if ($SilentDiag -and $DiagTrigger -eq 'remote_pull' -and -not $ChecksOnly) {
    $rpOut = "$env:ProgramData\PSWloader\dashboard\checks.json"
    try {
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $rpOut) | Out-Null
      $rpJson = [ordered]@{ schema = 1; time = (Get-Date).ToString('s'); restartPending = [bool]$script:RestartPending; console = $script:Console
        checks = @($Checks | ForEach-Object { [ordered]@{ state = $_.State; name = $_.Name; detail = $_.Detail; fix = $_.Fix } })
        drives = @($script:DriveCheck | ForEach-Object { [ordered]@{ drive = $_.drive; model = $_.model; bus = $_.bus; readMBs = $_.readMBs; writeMBs = $_.writeMBs; verified = $_.verified; contended = [bool]$_.contended; result = $_.result } }) } | ConvertTo-Json -Depth 5
      $rpTmp = "$rpOut.$PID.tmp"
      Set-Content -LiteralPath $rpTmp -Value $rpJson -Encoding UTF8 -ErrorAction Stop
      Move-Item -LiteralPath $rpTmp -Destination $rpOut -Force -ErrorAction Stop
    } catch { }
  }
}

# v1.7 (PSWloader Dashboard): -ChecksOnly writes the results as JSON (default C:\ProgramData\PSWloader\dashboard\checks.json) immediately.
# v1.17 (PSWloader v1.4.1): write atomically via PID-unique temp file + retry, then detach background diagnostics collection into a
# separate BelowNormal process so the "PSWloader Check" scheduled task exits 0 immediately (never locking manual "Check now" with 0x800710E0).
if ($ChecksOnly) {
  $out = if ($ResultFile) { $ResultFile } else { "$env:ProgramData\PSWloader\dashboard\checks.json" }
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
  $json = [ordered]@{ schema = 1; time = (Get-Date).ToString('s'); restartPending = [bool]$script:RestartPending; console = $script:Console
    checks = @($Checks | ForEach-Object { [ordered]@{ state = $_.State; name = $_.Name; detail = $_.Detail; fix = $_.Fix } })
    drives = @($script:DriveCheck | ForEach-Object { [ordered]@{ drive = $_.drive; model = $_.model; bus = $_.bus; readMBs = $_.readMBs; writeMBs = $_.writeMBs; verified = $_.verified; contended = [bool]$_.contended; result = $_.result } }) } | ConvertTo-Json -Depth 5
  $tmpOut = "$out.$PID.tmp"
  try {
    Set-Content -LiteralPath $tmpOut -Value $json -Encoding UTF8 -ErrorAction Stop
    $moved = $false
    for ($mi = 0; $mi -lt 8 -and -not $moved; $mi++) {
      try {
        Move-Item -LiteralPath $tmpOut -Destination $out -Force -ErrorAction Stop
        $moved = $true
      } catch {
        try {
          [IO.File]::Copy($tmpOut, $out, $true)
          Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue
          $moved = $true
        } catch { Start-Sleep -Milliseconds 150 }
      }
    }
    if (-not $moved) { Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue }
  } catch {
    try { Set-Content -LiteralPath $out -Value $json -Encoding UTF8 -ErrorAction SilentlyContinue } catch { }
    Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue
  }
  $diagActive = $false
  if (-not $NoDiagUpload -and ($OneTimeDiag -or $DiagTrigger -eq 'remote_pull' -or -not $script:RestartPending)) {
    $dp = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -ErrorAction SilentlyContinue
    if ($dp -and [int]$dp.DiagnosticsPrompted -eq 1 -and ($null -eq $dp.ShareDiagnostics -or [int]$dp.ShareDiagnostics -ne 0)) {
      $diagActive = $true
    }
  }
  if ($diagActive) {
    $lockPath = "$env:ProgramData\PSWloader\logs\diag-collect.lock"
    $diagBusy = $false
    try {
      if (Test-Path -LiteralPath $lockPath) {
        $li = Get-Item -LiteralPath $lockPath -ErrorAction SilentlyContinue
        if ($li -and ((Get-Date) - $li.LastWriteTime).TotalMinutes -lt 15) {
          $lpid = 0; $rawPid = (Get-Content -LiteralPath $lockPath -Raw -ErrorAction SilentlyContinue)
          if ($rawPid -and [int]::TryParse($rawPid.Trim(), [ref]$lpid) -and $lpid -gt 0 -and (Get-Process -Id $lpid -ErrorAction SilentlyContinue)) {
            $diagBusy = $true
          }
        }
      }
    } catch { }
    if (-not $diagBusy) {
      $selfScript = if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) { $PSCommandPath } else {
        @("$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1", 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
      }
      if ($selfScript) {
        $psExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $cmdLine = "`"$psExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$selfScript`" -SilentDiag -SkipDriveBench -DiagTrigger health_check"
        $spawned = $false
        try {
          $wmiRet = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmdLine } -ErrorAction Stop
          if ($wmiRet -and [int]$wmiRet.ReturnValue -eq 0) { $spawned = $true }
        } catch { }
        if (-not $spawned) {
          try {
            Start-Process -FilePath $psExe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$selfScript`"", '-SilentDiag', '-SkipDriveBench', '-DiagTrigger', 'health_check') | Out-Null
          } catch { }
        }
      }
    }
  }
  Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
  exit 0
}

Prog 5 'Collecting system information'
# 1. summary
Step 'summary' {
  $os = Get-CimInstance Win32_OperatingSystem
  $cs = Get-CimInstance Win32_ComputerSystem
  $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
  $vj = $null; if (Test-Path 'C:\ProgramData\PSWloader\version.json') { $vj = Get-Content 'C:\ProgramData\PSWloader\version.json' -Raw | ConvertFrom-Json }
  $gpu = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_1002&DEV_13(FC|DB|DC|DA|F9|FA|FB|FE)' } | Select-Object -First 1
  $pwr = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_104D&DEV_9107' } | Select-Object -First 1
  $drv = { param($d) if ($d) { ($d | Get-PnpDeviceProperty DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data } }
  $bad = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' })
  $s = [ordered]@{
    'selfcheck version'     = $Ver
    'created'               = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
    'computer'              = $env:COMPUTERNAME
    'pswloader version'     = $(if ($vj) { $vj.version } else { 'no version.json' })
    'pswloader updated at'  = $(if ($vj) { $vj.updatedAt } else { '' })
    'pswloader previous'    = $(if ($vj) { $vj.previousVersion } else { '' })
    'windows installed at'  = $os.InstallDate.ToString('yyyy-MM-dd HH:mm:ss')
    'windows'               = "$($os.Caption) $($cv.DisplayVersion) build $($cv.CurrentBuild).$($cv.UBR) $($os.OSArchitecture)"
    'language'              = (Get-Culture).Name + ' / UI ' + (Get-UICulture).Name
    'last boot'             = $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm:ss')
    'model'                 = "$($cs.Manufacturer) $($cs.Model)"
    'console'               = $(if ($script:Console) { "$($script:Console.model)$(if ($script:Console.chassis) { ", chassis $($script:Console.chassis)" }), board $($script:Console.board), GPU $($script:Console.gpu)" } else { 'unknown' })
    'memory GB'             = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    'gpu'                   = $(if ($gpu) { "$($gpu.FriendlyName) | $($gpu.Status) $($gpu.Problem) | driver $(& $drv $gpu) | $($gpu.InstanceId)" } else { 'not found' })
    'viola gpu'             = $(if ($script:Console.gpu -in @('13DA','13DC')) { $vp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue; if ($vp) { $vResStr = if ($null -ne $vp.ViolaWgpResult) { $v64 = [int64]$vp.ViolaWgpResult; if ($v64 -gt 2147483647) { [int]($v64 - 4294967296) } else { [int]$v64 } } else { '' }; "state=$($vp.ViolaState) wgp=$($vp.ViolaWgpBefore)->$($vp.ViolaWgpAfter) ($([int]$vp.ViolaWgpAfter * 2) CU) result=$vResStr fw=$($vp.ViolaFirmware)" } else { 'no ps5pwr parameters' } } else { 'n/a (Oberon non-Pro)' })
    'ps5pwr'                = $(if ($pwr) {
      $pv = & $drv $pwr
      try {
        $pip = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
        $pinf2 = if ($pip) { Join-Path (Split-Path -Parent ($pip -replace '^\\SystemRoot', $env:SystemRoot)) 'ps5pwr.inf' } else { '' }
        $pm2 = if ($pinf2 -and (Test-Path -LiteralPath $pinf2)) { Select-String -LiteralPath $pinf2 -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1 } else { $null }
        if ($pm2) { $pv = $pm2.Matches[0].Groups[1].Value }
      } catch { }
      "$($pwr.Status) | driver $pv"
    } else { 'not found' })
    'devices not ok'        = $bad.Count
    'testsigning'           = ((bcdedit /enum '{current}' 2>$null | Select-String -Pattern 'testsigning') -join ' ').Trim()
    'memory integrity'      = $(try { $g = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop; "VBS status $($g.VirtualizationBasedSecurityStatus), running $(@($g.SecurityServicesRunning) -join ',') (2 = HVCI on: PS5 drivers cannot load)" } catch { 'unknown' })
  }
  (@($s.Keys) | ForEach-Object { '{0,-22} {1}' -f $_, $s[$_] }) | Set-Content (Join-Path $Work 'summary.txt') -Encoding UTF8
}

Prog 12 'Collecting PSWloader files and logs'
# 2. PSWloader files and logs
Step 'pswloader logs' {
  $d = Join-Path $Work 'pswloader'
  foreach ($p in 'C:\ProgramData\PSWloader\version.json', 'C:\ProgramData\PSWloader\journal.json', 'C:\ProgramData\PSWloader\updater.json',
                 'C:\ProgramData\PSWloader\language.txt', 'C:\ProgramData\PSWloader\install', 'C:\ProgramData\PSWloader\logs',
                 'C:\PSWloader\logs\watch', 'C:\ProgramData\PSWloader\update\update-run.log',
                 'C:\ProgramData\PSWloader\update\status.json', 'C:\ProgramData\PSWloader\update\result.json', 'C:\PSWloader\logs\ps5btx.log', 'C:\ps5-work\ps5-postboot.log', 'C:\ps5-work\swap-kmd.log') { Copy-IfThere $p $d }
  if (Test-Path 'C:\PSWSetup') { Get-ChildItem 'C:\PSWSetup' -File -Include *.log, *.txt, *.json -Recurse -ErrorAction SilentlyContinue |
      Where-Object { $_.Length -lt 20MB } | ForEach-Object { Copy-IfThere $_.FullName (Join-Path $d 'PSWSetup') } }
  Get-ChildItem 'C:\ps5-work' -Filter *.log -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -lt 20MB } |
    ForEach-Object { Copy-IfThere $_.FullName (Join-Path $d 'ps5-work') }
  try {
    $dlLines = New-Object System.Collections.Generic.List[string]
    Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -notin @('Public', 'Default', 'Default User', 'All Users') } |
      ForEach-Object {
        $cand = Join-Path $_.FullName 'AppData\Local\PSWloader\dxvk-device-lost.log'
        if (Test-Path -LiteralPath $cand) {
          try {
            $fsDl = [IO.File]::Open($cand, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try {
              $maxDl = 65536L
              $seekDl = [Math]::Max(0L, $fsDl.Length - $maxDl)
              [void]$fsDl.Seek($seekDl, [IO.SeekOrigin]::Begin)
              $bufDl = New-Object byte[] ([int]($fsDl.Length - $seekDl))
              $readDl = $fsDl.Read($bufDl, 0, $bufDl.Length)
              $txtDl = [Text.Encoding]::UTF8.GetString($bufDl, 0, $readDl) -replace '(?i)C:\\Users\\[^\\]+\\', 'C:\Users\<user>\'
              if ($txtDl.Trim()) { $dlLines.Add($txtDl.TrimEnd()) }
            } finally { $fsDl.Dispose() }
          } catch { }
        }
      }
    if ($dlLines.Count -gt 0) {
      New-Item -ItemType Directory -Force -Path $d | Out-Null
      Set-Content -LiteralPath (Join-Path $d 'dxvk-device-lost.log') -Value ($dlLines -join "`r`n") -Encoding UTF8 -Force
    }
  } catch { }
  try {
    $glSrc = 'C:\ProgramData\amdgpu-wddm\logs\games'
    if (Test-Path -LiteralPath $glSrc) {
      $glFiles = @(Get-ChildItem -LiteralPath $glSrc -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension.ToLowerInvariant() -in '.log', '.txt' } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 6)
      if ($glFiles.Count -gt 0) {
        $glDst = Join-Path $d 'amdgpu-wddm-games'
        New-Item -ItemType Directory -Force -Path $glDst | Out-Null
        foreach ($gf in $glFiles) {
          try {
            $fsGl = [IO.File]::Open($gf.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try {
              $maxGl = 131072L
              $seekGl = [Math]::Max(0L, $fsGl.Length - $maxGl)
              [void]$fsGl.Seek($seekGl, [IO.SeekOrigin]::Begin)
              $bufGl = New-Object byte[] ([int]($fsGl.Length - $seekGl))
              $readGl = $fsGl.Read($bufGl, 0, $bufGl.Length)
              $txtGl = [Text.Encoding]::UTF8.GetString($bufGl, 0, $readGl) -replace '(?i)C:\\Users\\[^\\]+\\', 'C:\Users\<user>\'
              if ($seekGl -gt 0L) { $nlGl = $txtGl.IndexOf("`n"); if ($nlGl -ge 0) { $txtGl = $txtGl.Substring($nlGl + 1) } }
              [IO.File]::WriteAllText((Join-Path $glDst $gf.Name), $txtGl, [Text.Encoding]::UTF8)
            } finally { $fsGl.Dispose() }
          } catch { }
        }
      }
    }
  } catch { }
  try {
    $tmJsonlSrc = 'C:\ps5-work\thermal-manager.jsonl'
    if (Test-Path -LiteralPath $tmJsonlSrc) {
      $tmDstDir = Join-Path $d 'ps5-work'
      New-Item -ItemType Directory -Force -Path $tmDstDir | Out-Null
      $fsTm = [IO.File]::Open($tmJsonlSrc, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
      try {
        $maxTm = 524288L
        $seekTm = [Math]::Max(0L, $fsTm.Length - $maxTm)
        [void]$fsTm.Seek($seekTm, [IO.SeekOrigin]::Begin)
        $bufTm = New-Object byte[] ([int]($fsTm.Length - $seekTm))
        $readTm = $fsTm.Read($bufTm, 0, $bufTm.Length)
        $txtTm = [Text.Encoding]::UTF8.GetString($bufTm, 0, $readTm)
        if ($seekTm -gt 0L) { $nlTm = $txtTm.IndexOf("`n"); if ($nlTm -ge 0) { $txtTm = $txtTm.Substring($nlTm + 1) } }
        [IO.File]::WriteAllText((Join-Path $tmDstDir 'thermal-manager.jsonl'), $txtTm, [Text.Encoding]::UTF8)
      } finally { $fsTm.Close() }
    }
  } catch { }
  try {
    foreach ($dr in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
      $pl = Join-Path $dr.Root 'PSWLOGS'
      if (Test-Path -LiteralPath $pl) {
        $dstPl = Join-Path $d 'winpe-pswlogs'
        New-Item -ItemType Directory -Force -Path $dstPl | Out-Null
        Get-ChildItem -LiteralPath $pl -File -Recurse -ErrorAction SilentlyContinue |
          Where-Object { $_.Extension.ToLowerInvariant() -in '.log', '.txt', '.json', '.csv', '.xml', '.cfg', '.ini', '' -and $_.Length -lt 16MB } |
          ForEach-Object {
            $relPl = $_.FullName.Substring($pl.Length).TrimStart('\')
            $tPl = Join-Path $dstPl $relPl
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tPl) | Out-Null
            Copy-Item -LiteralPath $_.FullName -Destination $tPl -Force -ErrorAction SilentlyContinue
          }
      }
    }
  } catch { }
}

Prog 20 'Reading devices and drivers'
# 3. devices and drivers
Step 'devices' {
  $all = Get-PnpDevice -ErrorAction SilentlyContinue
  Out-Txt 'devices-all.txt' ($all | Sort-Object Class, FriendlyName | Format-Table Status, Problem, Class, FriendlyName, InstanceId -AutoSize)
  $rows = foreach ($dv in ($all | Where-Object { $_.Present -and ($_.Status -ne 'OK' -or $_.InstanceId -match 'VEN_1002|VEN_104D|VEN_1B4B|VEN_14C3|VEN_1022|USB\\' -or @($_.CompatibleID) -like 'PCI\CC_0108*') })) {   # v1.4: every NVMe (any vendor); v1.2.2: MediaTek VEN_14C3
    $p = $dv | Get-PnpDeviceProperty DEVPKEY_Device_DriverVersion, DEVPKEY_Device_DriverInfPath, DEVPKEY_Device_Service, DEVPKEY_Device_ProblemStatus, DEVPKEY_Device_LocationInfo -ErrorAction SilentlyContinue
    $g = { param($k) ($p | Where-Object KeyName -eq $k).Data }
    [pscustomobject]@{ Status = $dv.Status; Problem = $dv.Problem; ProblemStatus = ('0x{0:X8}' -f [uint32](& $g 'DEVPKEY_Device_ProblemStatus'));
      Name = $dv.FriendlyName; Driver = (& $g 'DEVPKEY_Device_DriverVersion'); Inf = (& $g 'DEVPKEY_Device_DriverInfPath');
      Service = (& $g 'DEVPKEY_Device_Service'); Location = (& $g 'DEVPKEY_Device_LocationInfo'); Id = $dv.InstanceId }
  }
  Out-Txt 'devices-detail.txt' ($rows | Format-List)
  pnputil /enum-drivers > (Join-Path $Work 'drivers-pnputil.txt') 2>&1
  Out-Txt 'drivers-system.txt' (Get-CimInstance Win32_SystemDriver | Sort-Object Name | Format-Table Name, State, StartMode, PathName -AutoSize)
}

Prog 30 'Reading registry settings'
# 4. registry
Step 'registry' {
  $d = Join-Path $Work 'registry'; New-Item -ItemType Directory -Force $d | Out-Null
  foreach ($s in 'bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'ps5nvmsi', 'ps5m2flt', 'ps5cmos', 'pswdisk', 'pswsvc', 'stornvme', 'ps5usb') {
    if (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\$s") { reg export "HKLM\SYSTEM\CurrentControlSet\Services\$s" (Join-Path $d "service-$s.reg") /y | Out-Null }
  }
  foreach ($k in 'HKLM\SOFTWARE\amdgpu-wddm', 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers', 'HKLM\SYSTEM\Setup', 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion') {
    $n = ($k -replace '[\\ ]', '_') + '.reg'; reg export $k (Join-Path $d $n) /y 2>$null | Out-Null
  }
  # v1.15.4: also every USB 3 host controller (class 0C/03/30 - its MSI limit / CPU affinity, UsbMsi)
  # v1.4: GPU, Sony, Wi-Fi and every NVMe in the M.2 slot (any vendor - class 01/08/02 in the CompatibleIDs)
  Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI" -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match '^VEN_(1002|104D|1B4B|14C3)&' -or @(Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue | Where-Object { @($_.GetValue('CompatibleIDs')) -like 'PCI\CC_010802*' -or @($_.GetValue('CompatibleIDs')) -like 'PCI\CC_0C0330*' }).Count } |
    ForEach-Object { reg export ($_.Name) (Join-Path $d ("enum-" + $_.PSChildName.Replace('&', '_') + '.reg')) /y 2>$null | Out-Null }
}

Prog 38 'Reading boot configuration, disks and network'
# 5. boot configuration, disks, network
Step 'boot and disks' {
  bcdedit /enum all /v > (Join-Path $Work 'bcd.txt') 2>&1
  Out-Txt 'disks.txt' @((Get-Disk | Format-List Number, FriendlyName, SerialNumber, BusType, PartitionStyle, Size, HealthStatus, OperationalStatus),
                        (Get-Partition | Format-Table DiskNumber, PartitionNumber, DriveLetter, Type, GptType, Size -AutoSize),
                        (Get-Volume | Format-Table DriveLetter, FileSystemLabel, FileSystem, DriveType, HealthStatus, Size, SizeRemaining -AutoSize))
  Out-Txt 'network.txt' @((Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | Format-Table Name, InterfaceDescription, Status, LinkSpeed, MacAddress, DriverVersion -AutoSize),
                          (ipconfig /all))
  # Wi-Fi connected-no-internet triage (mirrors ps5-bazzite-deck v3.5.21 diagnostics)
  try {
    $wifiUp = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and [int]$_.NdisPhysicalMedium -eq 9 })
    if ($wifiUp.Count -gt 0) {
      $triage = New-Object System.Collections.Generic.List[string]
      $triage.Add('')
      $triage.Add('=== Wi-Fi Connected-No-Internet Triage ===')
      $triage.Add((netsh wlan show interfaces 2>&1 | Out-String).TrimEnd())
      $gw = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1)
      if ($gw.Count -gt 0 -and $gw[0].NextHop) {
        $gwOk = Test-Connection -ComputerName $gw[0].NextHop -Count 1 -Quiet -ErrorAction SilentlyContinue
        $triage.Add("Default gateway: $($gw[0].NextHop) reachable=$gwOk")
      } else {
        $triage.Add('Default gateway: none')
      }
      try {
        $dnsOk = [bool](Resolve-DnsName -Name 'github.com' -Type A -DnsOnly -QuickTimeout -ErrorAction Stop)
        $triage.Add("DNS resolve github.com: ok=$dnsOk")
      } catch {
        $triage.Add("DNS resolve github.com: ok=False ($($_.Exception.Message))")
      }
      $triage | Add-Content -LiteralPath (Join-Path $Work 'network.txt') -Encoding UTF8
    }
  } catch { }
}

Prog 46 'Reading firmware logs'
# 6. UEFI self check and firmware logs (EFI system partition and USB drives)
Step 'uefi logs' {
  $d = Join-Path $Work 'uefi'; New-Item -ItemType Directory -Force $d | Out-Null
  $names = 'PS5DIAG.LOG', 'PS5UEFI.LOG', 'PS5WARM.LOG', 'PS5RESCU.LOG', 'PS5UEFI.CFG', 'PS5POWER.CFG', 'PSWloader\logs\PS5DIAG.LOG'
  # v1.4: access ESP(s) silently via Volume-GUID (\\?\Volume{...}) first so Windows Explorer never flashes a "Local Disk (S:)" popup
  $espTargets = New-Object System.Collections.Generic.List[object]
  $allEsps = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.IsSystem -or $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } | Sort-Object @{ e = { -not $_.IsSystem } }, DiskNumber, PartitionNumber)
  for ($ei = 0; $ei -lt $allEsps.Count; $ei++) {
    $ep = $allEsps[$ei]
    $er = $null
    $volGuid = @($ep.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' }) | Select-Object -First 1
    if ($volGuid -and (Test-Path -LiteralPath ($volGuid.TrimEnd('\') + '\'))) {
      $er = $volGuid.TrimEnd('\')
    } elseif ($ep.DriveLetter -and $ep.DriveLetter -ne [char]0 -and (Test-Path -LiteralPath "$($ep.DriveLetter):\")) {
      $er = "$($ep.DriveLetter):"
    }
    if ($er) {
      $pfx = if ($espTargets.Count -eq 0) { 'esp' } else { "esp$($ep.DiskNumber)" }
      if ($espTargets.Count -eq 0 -or (Test-Path -LiteralPath "$er\PSWloader") -or (Test-Path -LiteralPath "$er\PS5UEFI.CFG")) {
        $espTargets.Add([pscustomobject]@{ Root = $er; Prefix = $pfx; TempLetter = $null })
      }
    }
  }
  if ($espTargets.Count -eq 0) {
    $letter = $null
    foreach ($c in [char[]]'SRQPONMLKJIHGT') { if (-not (Test-Path "${c}:\")) { $letter = $c; break } }
    if ($letter) {
      mountvol "${letter}:" /s 2>$null | Out-Null
      if (Test-Path "${letter}:\") {
        $espTargets.Add([pscustomobject]@{ Root = "${letter}:"; Prefix = 'esp'; TempLetter = $letter })
      }
    }
  }
  foreach ($et in $espTargets) {
    $espRoot = $et.Root; $pfx = $et.Prefix
    try {
      foreach ($n in $names) {
        $srcF = "$espRoot\$n"
        if (Test-Path -LiteralPath $srcF) { Copy-Item -LiteralPath $srcF -Destination (Join-Path $d ($pfx + '-' + ($n -replace '\\', '_'))) -Force -ErrorAction SilentlyContinue }
      }
      @(Get-ChildItem -LiteralPath "$espRoot\" -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
        $fn = [string]$_.FullName
        $relEf = if ($fn.StartsWith($espRoot, [StringComparison]::OrdinalIgnoreCase)) { "${pfx}:" + $fn.Substring($espRoot.Length) } else { $fn }
        [pscustomobject]@{ FullName = $relEf; Length = $_.Length; LastWriteTime = $_.LastWriteTime }
      }) | Format-Table -AutoSize | Out-String -Width 300 | Set-Content (Join-Path $d "${pfx}-files.txt")
    } catch { } finally {
      if ($et.TempLetter) { mountvol "$($et.TempLetter):" /d 2>$null | Out-Null }
    }
  }
  # firmware log slots are a ring (16-byte file marker, 'PS5LOG1', u64 bytes written, 64 KiB ring): readable copy in order
  foreach ($f in Get-ChildItem $d -Filter 'esp*-PS5*.LOG' -File -ErrorAction SilentlyContinue) {
    $b = [IO.File]::ReadAllBytes($f.FullName)
    if ($b.Length -lt 32 + 65536 -or [Text.Encoding]::ASCII.GetString($b, 16, 7) -ne 'PS5LOG1') { continue }
    $tot = [BitConverter]::ToUInt64($b, 24); $r = 65536
    if ($tot -le $r) { $txt = [Text.Encoding]::ASCII.GetString($b, 32, [int]$tot) }
    else { $s = [int]($tot % $r); $txt = [Text.Encoding]::ASCII.GetString($b, 32 + $s, $r - $s) + [Text.Encoding]::ASCII.GetString($b, 32, $s) }
    Set-Content -Path ($f.FullName -replace '\.LOG$', '.txt') -Value $txt -Encoding ASCII
  }
  foreach ($v in (Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Removable' -or ($_.DriveLetter -and (Get-Partition -DriveLetter $_.DriveLetter -ErrorAction SilentlyContinue | Get-Disk -ErrorAction SilentlyContinue).BusType -eq 'USB') })) {
    foreach ($n in $names) { $p = "$($v.DriveLetter):\$n"; if (Test-Path $p) { Copy-Item $p (Join-Path $d ("usb$($v.DriveLetter)-" + ($n -replace '\\', '_'))) -Force } }
  }
}

Prog 55 'Collecting event logs'
# 7. event logs (full evtx of the last 14 days plus a readable list of errors and warnings)
Step 'event logs' {
  $d = Join-Path $Work 'events'; New-Item -ItemType Directory -Force $d | Out-Null
  $ms = 14 * 24 * 3600 * 1000
  $evLevelName = { param($lv) switch ([int]$lv) { 1 { 'Critical' } 2 { 'Error' } 3 { 'Warning' } 4 { 'Information' } 5 { 'Verbose' } default { "Level $lv" } } }
  foreach ($ln in 'System', 'Application', 'Setup') {
    # v1.5: all events of the last 14 days as text (anonymizable); the raw .evtx is not kept
    Get-WinEvent -FilterHashtable @{ LogName = $ln; StartTime = (Get-Date).AddDays(-14) } -MaxEvents 6000 -ErrorAction SilentlyContinue |
      Select-Object TimeCreated, Id, @{ n = 'Level'; e = { & $evLevelName $_.Level } }, ProviderName, @{ n = 'Message'; e = { ($_.Message -replace '\s+', ' ') } } |
      Format-Table -AutoSize -Wrap | Out-String -Width 400 | Set-Content (Join-Path $d "$ln-all.txt") -Encoding UTF8
    Get-WinEvent -FilterHashtable @{ LogName = $ln; Level = 1, 2, 3; StartTime = (Get-Date).AddDays(-14) } -MaxEvents 3000 -ErrorAction SilentlyContinue |
      Select-Object TimeCreated, Id, @{ n = 'Level'; e = { & $evLevelName $_.Level } }, ProviderName, @{ n = 'Message'; e = { ($_.Message -replace '\s+', ' ') } } |
      Format-Table -AutoSize -Wrap | Out-String -Width 400 | Set-Content (Join-Path $d "$ln-errors.txt") -Encoding UTF8
  }
  Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074, 6005, 6006, 6008, 41, 12, 13, 20, 27 } -MaxEvents 200 -ErrorAction SilentlyContinue |
    Select-Object TimeCreated, Id, ProviderName, @{ n = 'Message'; e = { ($_.Message -replace '\s+', ' ') } } | Format-Table -AutoSize -Wrap |
    Out-String -Width 400 | Set-Content (Join-Path $d 'boots-and-shutdowns.txt') -Encoding UTF8
  # v1.16: focused crash, TDR, storage timeout, PnP driver failure & CodeIntegrity summary for instant root-cause triage
  $critOut = New-Object System.Collections.Generic.List[string]
  foreach ($evSpec in @(
    @{ Label = 'Kernel BugCheck / Display TDR / Storage / PnP'; Hash = @{ LogName = 'System'; Id = 1001, 4101, 219, 129, 153, 140, 51, 7000, 7026; StartTime = (Get-Date).AddDays(-30) } },
    @{ Label = 'CodeIntegrity Refusals & Policy'; Hash = @{ LogName = 'Microsoft-Windows-CodeIntegrity/Operational'; Id = 3077, 3033, 3004, 3089; StartTime = (Get-Date).AddDays(-14) } },
    @{ Label = 'WHEA Hardware Errors'; Hash = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = (Get-Date).AddDays(-30) } }
  )) {
    $critOut.Add("=== $($evSpec.Label) ===")
    $evHits = @(Get-WinEvent -FilterHashtable $evSpec.Hash -MaxEvents 150 -ErrorAction SilentlyContinue)
    foreach ($eh in $evHits) {
      $critOut.Add(("{0:yyyy-MM-dd HH:mm:ss} [{1} #{2}] {3}" -f $eh.TimeCreated, $eh.ProviderName, $eh.Id, ($eh.Message -replace '\s+', ' ')))
    }
  }
  $critOut | Set-Content (Join-Path $d 'critical-drivers-and-crashes.txt') -Encoding UTF8
}

Prog 68 'Collecting setup logs and crash dumps'
# 8. Windows setup and driver install logs, crash dumps
Step 'setup logs and dumps' {
  $d = Join-Path $Work 'windows'
  foreach ($p in 'C:\Windows\INF\setupapi.dev.log', 'C:\Windows\INF\setupapi.setup.log', 'C:\Windows\Panther\setupact.log', 'C:\Windows\Panther\setuperr.log',
                 'C:\Windows\Panther\UnattendGC\setupact.log', 'C:\Windows\debug\netsetup.log',
                 'C:\Windows\Setup\Scripts\psw-setupcomplete.log', 'C:\Windows\Setup\Scripts\psw-specialize.log') { Copy-IfThere $p $d }   # v1.3: SetupComplete/specialize logs ("Just a moment..." hangs)
  Get-ChildItem 'C:\Windows\Minidump' -Filter *.dmp -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5 |
    ForEach-Object { Copy-IfThere $_.FullName (Join-Path $d 'minidump') }
  Get-ChildItem 'C:\Windows\LiveKernelReports' -Recurse -File -ErrorAction SilentlyContinue | Select-Object FullName, Length, LastWriteTime |
    Format-Table -AutoSize | Out-String -Width 300 | Set-Content (Join-Path $d 'livekernelreports-list.txt')
  if (Test-Path 'C:\Windows\MEMORY.DMP') { Get-Item 'C:\Windows\MEMORY.DMP' | Select-Object Length, LastWriteTime | Out-String | Set-Content (Join-Path $d 'memory-dmp-info.txt') }
}

Prog 76 'Reading scheduled tasks and processes'
# 9. scheduled tasks and processes of PSWloader
Step 'tasks' {
  Out-Txt 'tasks.txt' (Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match 'PSW|PS5' } |
    ForEach-Object { $i = $_ | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue; [pscustomobject]@{ Name = $_.TaskName; State = $_.State; LastRun = $i.LastRunTime; LastResult = ('0x{0:X}' -f $i.LastTaskResult); Action = ($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join '; ' } } |
    Format-List)
}

Prog 82 'Creating the graphics report'
# 10. graphics report (dxdiag, takes up to a minute)
Step 'dxdiag' {
  $dxArg = if ($SilentDiag) { "/whql:off /t `"$(Join-Path $Work 'dxdiag.txt')`"" } else { "/t `"$(Join-Path $Work 'dxdiag.txt')`"" }
  $dxTimeoutMs = if ($SilentDiag) { 30000 } else { 90000 }
  $p = Start-Process -FilePath "$env:SystemRoot\System32\dxdiag.exe" -ArgumentList $dxArg -PassThru -WindowStyle Hidden
  if (-not $p.WaitForExit($dxTimeoutMs)) { try { $p.Kill() } catch { }; L "dxdiag stopped after $([int]($dxTimeoutMs / 1000)) s" }
}

Prog 88 'Collecting developer details'
# 10b. v1.5: developer details - ps5pwr live log, driver parameters, boot history, summary.json
Step 'developer details' {
  $d = Join-Path $Work 'dev'; New-Item -ItemType Directory -Force $d | Out-Null
  $cli = @('C:\ProgramData\PSWloader\tools\ps5pwr\ps5pwr.ps1', 'C:\BC250\drivers\ps5pwr\v1.10\ps5pwr.ps1') | Where-Object { Test-Path $_ } | Select-Object -First 1
  if ($cli) {
    foreach ($a in @(@('-Hotplug', 'ps5pwr-hotplug-and-fan.txt'), @('-Status', 'ps5pwr-status.txt'))) {
      try { & powershell -NoProfile -ExecutionPolicy Bypass -File $cli $a[0] -Log (Join-Path $d 'ps5pwr-last.txt') *>&1 | Out-String -Width 300 | Set-Content (Join-Path $d $a[1]) -Encoding UTF8 } catch { }
    }
    try {
      $umcRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $cli -MemClock 2>$null | Out-String).Trim()
      if ($umcRaw -match '^\{') { $umcRaw | Set-Content (Join-Path $d 'umc-clock.json') -Encoding UTF8 }
    } catch { }
  }
  try {
    $d12Lines = New-Object System.Collections.Generic.List[string]
    $glReg = Get-ItemProperty 'HKLM:\SOFTWARE\amdgpu-wddm\Diagnostics' -Name GameLogUntil -ErrorAction SilentlyContinue
    if ($glReg -and $null -ne $glReg.GameLogUntil -and [long]$glReg.GameLogUntil -gt 0) {
      $untilUtc = [DateTime]::FromFileTimeUtc([long]$glReg.GameLogUntil)
      $glState = if ($untilUtc -gt [DateTime]::UtcNow) { 'active' } else { 'expired' }
      $d12Lines.Add("GameLogUntil=$glState ($($untilUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')))")
    } else {
      $d12Lines.Add('GameLogUntil=unset')
    }
    if (-not ('PswD3D12Probe' -as [type])) {
      Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class PswD3D12Probe {
    [DllImport("d3d12.dll")]
    public static extern int D3D12CreateDevice(IntPtr pAdapter, uint MinimumFeatureLevel, ref Guid riid, out IntPtr ppDevice);
    public static string Run() {
        var iid = new Guid("189819f1-1db6-4b57-be54-1821339b85f7");
        uint[] fls = new uint[] { 0xb000, 0xb100, 0xc000, 0xc100, 0xc200 };
        string[] names = new string[] { "11_0", "11_1", "12_0", "12_1", "12_2" };
        var sb = new StringBuilder();
        for (int i = 0; i < fls.Length; i++) {
            IntPtr dev = IntPtr.Zero;
            int hr = D3D12CreateDevice(IntPtr.Zero, fls[i], ref iid, out dev);
            sb.AppendLine(string.Format("FL_{0} (0x{1:X4}): HR=0x{2:X8}", names[i], fls[i], unchecked((uint)hr)));
            if (dev != IntPtr.Zero) Marshal.Release(dev);
        }
        return sb.ToString().TrimEnd();
    }
}
"@
    }
    $d12Lines.Add([PswD3D12Probe]::Run())
    Set-Content -LiteralPath (Join-Path $d 'd3d12-probe.txt') -Value ($d12Lines -join "`r`n") -Encoding UTF8
  } catch {
    try { Set-Content -LiteralPath (Join-Path $d 'd3d12-probe.txt') -Value ("ERROR: " + $_.Exception.Message) -Encoding UTF8 } catch { }
  }
  foreach ($svc in 'ps5pwr', 'ps5nvmsi', 'ps5m2flt', 'bc250kmd', 'ps5wifi', 'ps5btx', 'ps5gbe') {
    $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
    if (Test-Path $k) { Get-ChildItem $k -Recurse -ErrorAction SilentlyContinue | ForEach-Object { "[$($_.Name)]"; $_ | Get-ItemProperty | Select-Object * -ExcludeProperty PS* | Format-List | Out-String -Width 400 } |
      Set-Content (Join-Path $d "params-$svc.txt") -Encoding UTF8 }
  }
  # PSWloader v1.3.2: the GPU driver's display trail (hotplug, mode changes, mode list) in full - Format-List cuts arrays
  try {
    $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'; $ga = (Get-ItemProperty $sv2 -ErrorAction Stop).Active
    @((Get-ItemProperty "$sv2\Generations\$ga\Data\Ps5Modes" -ErrorAction Stop).DisplayTrail) | Set-Content (Join-Path $d 'display-trail.txt') -Encoding UTF8
  } catch { }
  # v1.15.3: the GPU driver's start records in full (Format-List above cuts the Log lines to "..."). A record keeps only the
  # last lines of the driver's log ring; the ring files (KeepLog) in the driver's shared service directory hold a whole
  # start, with the early lines (for example "psp: PS5 Pro viola_*.bin incomplete/absent (<file>: <status>)").
  try {
    foreach ($g in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2\Generations' -ErrorAction Stop)) {
      $sr = Get-ItemProperty "$($g.PSPath)\Data\StartRecord" -ErrorAction SilentlyContinue
      if (-not $sr) { continue }
      $o = @("generation $($g.PSChildName)")
      foreach ($pn in @($sr.PSObject.Properties.Name | Where-Object { $_ -notlike 'PS*' -and $_ -ne 'Log' })) { $o += "$pn = $($sr.$pn)" }
      $o += 'Log:'; $o += @($sr.Log)
      $o | Set-Content (Join-Path $d "kmd-startrecord-$($g.PSChildName).txt") -Encoding UTF8
    }
  } catch { }
  try {
    $hr = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters\HangRecovery' -ErrorAction SilentlyContinue
    if ($hr) {
      $ho = @('HKLM\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters\HangRecovery')
      foreach ($pn in @($hr.PSObject.Properties.Name | Where-Object { $_ -notlike 'PS*' })) {
        $val = $hr.$pn
        if ($pn -eq 'LastTime' -and ($val -is [long] -or $val -is [int]) -and [long]$val -gt 0) {
          try { $val = "$val (" + [DateTime]::FromFileTimeUtc([long]$val).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture) + ")" } catch { }
        }
        $ho += "$pn = $val"
      }
      $ho | Set-Content (Join-Path $d 'kmd-hangrecovery.txt') -Encoding UTF8
    }
  } catch { }
  try {
    $kdirs = @()
    try {
      if (-not ('PswSvcDir' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class PswSvcDir {
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr OpenSCManagerW(string m, string d, uint a);
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr OpenServiceW(IntPtr m, string n, uint a);
  [DllImport("advapi32.dll")] static extern bool CloseServiceHandle(IntPtr h);
  [DllImport("api-ms-win-service-core-l1-1-5.dll", CharSet = CharSet.Unicode)] static extern uint GetSharedServiceDirectory(IntPtr s, int t, StringBuilder b, uint n, out uint need);
  public static string Get(string name) {
    IntPtr m = OpenSCManagerW(null, null, 1); if (m == IntPtr.Zero) return null;
    IntPtr s = OpenServiceW(m, name, 1);
    string r = null;
    if (s != IntPtr.Zero) { var b = new StringBuilder(520); uint need; if (GetSharedServiceDirectory(s, 0, b, 520, out need) == 0) r = b.ToString(); CloseServiceHandle(s); }
    CloseServiceHandle(m); return r;
  }
}
'@
      }
      $sd = [PswSvcDir]::Get('bc250kmd'); if ($sd) { $kdirs += (Join-Path $sd 'Logs') }
    } catch { L "kmd ring: shared service directory not resolved: $($_.Exception.Message)" }
    if (-not @($kdirs | Where-Object { Test-Path $_ }).Count) {
      $kdirs += @(Get-ChildItem "$env:SystemRoot\System32\drivers\DriverData", "$env:SystemRoot\ServiceState" -Recurse -Depth 5 -Filter 'ring-*.log' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match 'bc250' } | ForEach-Object { $_.DirectoryName } | Select-Object -Unique)
    }
    $rings = @($kdirs | Where-Object { $_ -and (Test-Path $_) } | ForEach-Object { Get-ChildItem $_ -Filter 'ring-*.log' -File -ErrorAction SilentlyContinue } |
      Sort-Object LastWriteTime -Descending | Select-Object -First 15)
    $rd = Join-Path $d 'kmd-ring'; $sum = 0
    foreach ($f in $rings) {
      if ($sum + $f.Length -gt 30MB) { break }
      New-Item -ItemType Directory -Force $rd | Out-Null; Copy-Item -LiteralPath $f.FullName $rd -Force -ErrorAction SilentlyContinue; $sum += $f.Length
    }
    L "kmd ring: $($rings.Count) file(s) from $(@($kdirs) -join ', ')"
  } catch { L "kmd ring: $($_.Exception.Message)" }
  # last 10 starts: reuse computed Start history from Step 'pswloader check' (fallback compute if absent)
  if ($script:BootHistoryLast -and $script:BootHistoryLast.Count) {
    $last = @($script:BootHistoryLast)
  } else {
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 12, 41, 6008, 1001, 1074 } -MaxEvents 400 -ErrorAction SilentlyContinue | Sort-Object TimeCreated)
    $boots = @()
    foreach ($e in $ev) {
      if ($e.Id -eq 12 -and $e.ProviderName -match 'Kernel-General') { $boots += [pscustomobject]@{ Start = $e.TimeCreated; Before = 'normal'; BugCheck = '' }; continue }
      if (-not $boots.Count) { continue }
      $bt = $boots[-1]
      if ($e.Id -eq 1001) { $bt.Before = 'bug check'; if ($e.Message -match '0x[0-9a-fA-F]{8}') { $bt.BugCheck = $Matches[0] } }
      elseif ($e.Id -eq 41 -and $bt.Before -eq 'normal') { $bt.Before = 'unexpected (power lost or hang)' }
      elseif ($e.Id -eq 6008 -and $bt.Before -eq 'normal') { $bt.Before = 'unexpected shutdown' }
    }
    $last = @($boots | Select-Object -Last 10)
  }
  $last | Format-Table Start, Before, BugCheck -AutoSize | Out-String -Width 200 | Set-Content (Join-Path $d 'boot-history.txt') -Encoding UTF8
  # machine-readable hardware, PCIe topology & scrubbed EDID snapshot (no serial numbers, no user/computer names)
  $script:PcieList = New-Object System.Collections.Generic.List[object]
  $script:EdidInfo = [ordered]@{ active = [ordered]@{}; enableHotplugModeSet = $null; hotplugMode = $null; ps5EdidDescriptor = $null; displayTrail = @(); monitors = @() }
  $script:DisplaySummary = ''
  $script:ThermalInfo = [ordered]@{ preset = ''; tempC = $null; fanPct = $null }
  $script:StorageInfo = @()
  $drv = @{}; foreach ($svc in 'bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx', 'ps5nvmsi', 'ps5m2flt') {
    $e2 = Get-CimInstance Win32_PnPEntity -Filter "Service='$svc'" -ErrorAction SilentlyContinue | Select-Object -First 1
    $sd2 = Get-CimInstance Win32_SystemDriver -Filter "Name='$svc'" -ErrorAction SilentlyContinue | Select-Object -First 1
    $imgVer = ''
    try {
      $ip2 = [string](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$svc" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
      if ($ip2) {
        $infBase = if ($svc -eq 'bc250kmd') { 'ps5gpu.inf' } elseif ($svc -eq 'mtkwlex') { 'mtkwl6ex.inf' } else { "$svc.inf" }
        $pinf2 = Join-Path (Split-Path -Parent ($ip2 -replace '^\\SystemRoot', $env:SystemRoot)) $infBase
        if (Test-Path -LiteralPath $pinf2) {
          $m2 = Select-String -LiteralPath $pinf2 -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1
          if ($m2) { $imgVer = $m2.Matches[0].Groups[1].Value }
        }
      }
    } catch { }
    if ($e2) {
      $ver2 = if ($imgVer -and $svc -in 'ps5pwr', 'ps5btx', 'ps5gbe') { $imgVer } else { (Get-PnpDeviceProperty -InstanceId $e2.PNPDeviceID -KeyName DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data }
      $err2 = 0; if (-not [int]::TryParse("$($e2.ConfigManagerErrorCode)", [ref]$err2)) {
        $pc2 = (Get-PnpDeviceProperty -InstanceId $e2.PNPDeviceID -KeyName DEVPKEY_Device_ProblemCode -ErrorAction SilentlyContinue).Data
        if ($null -ne $pc2) { [void][int]::TryParse("$pc2", [ref]$err2) }
      }
      $drv[$svc] = [ordered]@{ version = [string]$ver2; error = $err2; state = $(if ($sd2) { [string]$sd2.State } else { [string]$e2.Status }) }
    } elseif ($sd2) {
      $drv[$svc] = [ordered]@{ version = $imgVer; error = 0; state = [string]$sd2.State }
    } elseif ($svc -in 'ps5nvmsi', 'ps5m2flt' -and $imgVer) {
      $enumCnt = [int](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$svc\Enum" -Name Count -ErrorAction SilentlyContinue).Count
      $drv[$svc] = [ordered]@{ version = $imgVer; error = 0; state = $(if ($enumCnt -gt 0) { 'Running' } else { 'Installed' }) }
    } else {
      $drv[$svc] = $null
    }
  }
  Step 'hardware topology & edid' {
    # 1. PCIe topology (all present PCI devices)
    $pciDevs = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' } | Sort-Object InstanceId)
    foreach ($pd in $pciDevs) {
      $iid = [string]$pd.InstanceId
      $vid = ''; $did = ''; $subsys = ''; $rev = ''; $pcls = ''
      if ($iid -match 'VEN_([0-9A-Fa-f]{4})') { $vid = $Matches[1].ToUpperInvariant() }
      if ($iid -match 'DEV_([0-9A-Fa-f]{4})') { $did = $Matches[1].ToUpperInvariant() }
      if ($iid -match 'SUBSYS_([0-9A-Fa-f]{8})') { $subsys = $Matches[1].ToUpperInvariant() }
      if ($iid -match 'REV_([0-9A-Fa-f]{2})') { $rev = $Matches[1].ToUpperInvariant() }
      foreach ($cidItem in @($pd.CompatibleID)) {
        if ("$cidItem" -match 'PCI\\CC_([0-9A-Fa-f]{4,6})') { $pcls = $Matches[1].ToUpperInvariant(); break }
      }
      $props = $null
      try { $props = Get-PnpDeviceProperty -InstanceId $iid -KeyName DEVPKEY_Device_DriverVersion, DEVPKEY_Device_Service, DEVPKEY_Device_LocationInfo, DEVPKEY_Device_ProblemCode -ErrorAction SilentlyContinue } catch { }
      $pg = { param($kn) ($props | Where-Object { $_.KeyName -eq $kn } | Select-Object -First 1).Data }
      $ek = "HKLM:\SYSTEM\CurrentControlSet\Enum\$iid"
      $msiLim = $null; $lfs = @()
      try {
        $mlv = (Get-ItemProperty "$ek\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit
        if ($null -ne $mlv) { $msiLim = [int]$mlv }
        $lfRaw = (Get-ItemProperty $ek -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters
        if ($lfRaw) { $lfs = @(@($lfRaw) | ForEach-Object { [string]$_ } | Where-Object { $_ }) }
      } catch { }
      $errC = 0
      $pcVal = & $pg 'DEVPKEY_Device_ProblemCode'
      if ($null -ne $pcVal) { $errC = [int]$pcVal }
      $script:PcieList.Add([ordered]@{
        location      = [string](& $pg 'DEVPKEY_Device_LocationInfo')
        vendorId      = $vid
        deviceId      = $did
        subsys        = $subsys
        rev           = $rev
        pciClass      = $pcls
        name          = [string]$pd.FriendlyName
        service       = [string](& $pg 'DEVPKEY_Device_Service')
        driverVersion = [string](& $pg 'DEVPKEY_Device_DriverVersion')
        status        = [string]$pd.Status
        errorCode     = $errC
        msiLimit      = $msiLim
        lowerFilters  = $lfs
      })
    }
    $pcieArr = @($script:PcieList.ToArray())
    ConvertTo-Json -InputObject $pcieArr -Depth 4 | Set-Content (Join-Path $d 'pcie-topology.json') -Encoding UTF8
    ($pcieArr | ForEach-Object {
      '{0,-22} {1}:{2} sub={3} cls={4,-6} svc={5,-10} msi={6,-2} err={7,-2} {8}' -f $_.location, $_.vendorId, $_.deviceId, $_.subsys, $_.pciClass, $_.service, $(if ($null -ne $_.msiLimit) { $_.msiLimit } else { '-' }), $_.errorCode, $_.name
    }) | Set-Content (Join-Path $d 'pcie-topology.txt') -Encoding UTF8

    # 2. Active display mode(s), USB-C DP status & EDID (serial number bytes 12-15 & 0xFF descriptor zeroed before saving!)
    $kmdP2 = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -ErrorAction SilentlyContinue
    $pwrP2 = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
    $vc2 = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'VEN_1002' }) | Select-Object -First 1
    if (-not $vc2) { $vc2 = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Select-Object -First 1 }
    if ($vc2) {
      $script:EdidInfo.active = [ordered]@{
        name      = [string]$vc2.Name
        width     = [int]$vc2.CurrentHorizontalResolution
        height    = [int]$vc2.CurrentVerticalResolution
        refreshHz = [int]$vc2.CurrentRefreshRate
      }
    }
    $activeDispList = New-Object System.Collections.Generic.List[object]
    try {
      if (-not ('PswScDisplayEnum' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public class PswScDisp {
  public string Name { get; set; }
  public int Width { get; set; }
  public int Height { get; set; }
  public int RefreshHz { get; set; }
  public string Connector { get; set; }
  public bool Primary { get; set; }
  public string GdiName { get; set; }
}
public static class PswScDisplayEnum {
  const uint QDC_ONLY_ACTIVE_PATHS = 2;
  const int ENUM_CURRENT_SETTINGS = -1;
  const int GET_SOURCE_NAME = 1;
  const int GET_TARGET_NAME = 2;
  [StructLayout(LayoutKind.Sequential)] struct LUID { public uint LowPart; public int HighPart; }
  [StructLayout(LayoutKind.Sequential)] struct RATIONAL { public uint Numerator; public uint Denominator; }
  [StructLayout(LayoutKind.Sequential)] struct PATH_SRC { public LUID adapterId; public uint id; public uint modeInfoIdx; public uint statusFlags; }
  [StructLayout(LayoutKind.Sequential)] struct PATH_TGT { public LUID adapterId; public uint id; public uint modeInfoIdx; public uint outputTechnology; public uint rotation; public uint scaling; public RATIONAL refreshRate; public uint scanLineOrdering; public int targetAvailable; public uint statusFlags; }
  [StructLayout(LayoutKind.Sequential)] struct PATH_INFO { public PATH_SRC sourceInfo; public PATH_TGT targetInfo; public uint flags; }
  [StructLayout(LayoutKind.Sequential)] struct MODE_INFO { public uint infoType; public uint id; public LUID adapterId; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 48)] public byte[] data; }
  [StructLayout(LayoutKind.Sequential)] struct HDR { public int type; public uint size; public LUID adapterId; public uint id; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct SRC_NAME { public HDR header; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string viewGdiDeviceName; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct TGT_NAME { public HDR header; public uint flags; public uint outputTechnology; public ushort edidMfg; public ushort edidProd; public uint connectorInstance; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string monitorFriendlyDeviceName; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string monitorDevicePath; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct DEVMODEW {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
    public ushort dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
    public uint dmFields;
    public int dmPositionX, dmPositionY;
    public uint dmDisplayOrientation, dmDisplayFixedOutput;
    public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
    public ushort dmLogPixels;
    public uint dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
    public uint dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
  }
  [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint np, out uint nm);
  [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint np, [Out] PATH_INFO[] paths, ref uint nm, [Out] MODE_INFO[] modes, IntPtr tid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int DisplayConfigGetDeviceInfo(ref SRC_NAME pkt);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int DisplayConfigGetDeviceInfo(ref TGT_NAME pkt);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsEx(string dev, int modeNum, ref DEVMODEW dm, uint flags);
  static string Conn(uint t) { return (t == 5 || t == 15) ? "HDMI" : (t == 10 || t == 11) ? "DisplayPort" : (t == 4) ? "DVI" : (t == 0) ? "VGA" : "Display"; }
  public static PswScDisp[] Get() {
    var list = new List<PswScDisp>();
    try {
      uint np = 0, nm = 0;
      if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, out np, out nm) != 0 || np == 0) return list.ToArray();
      var paths = new PATH_INFO[np]; var modes = new MODE_INFO[nm];
      if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, ref np, paths, ref nm, modes, IntPtr.Zero) != 0) return list.ToArray();
      var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
      for (int i = 0; i < np; i++) {
        var p = paths[i];
        var sn = new SRC_NAME(); sn.header.type = GET_SOURCE_NAME; sn.header.size = (uint)Marshal.SizeOf(typeof(SRC_NAME)); sn.header.adapterId = p.sourceInfo.adapterId; sn.header.id = p.sourceInfo.id;
        string gdi = (DisplayConfigGetDeviceInfo(ref sn) == 0 && sn.viewGdiDeviceName != null) ? sn.viewGdiDeviceName : "";
        var tn = new TGT_NAME(); tn.header.type = GET_TARGET_NAME; tn.header.size = (uint)Marshal.SizeOf(typeof(TGT_NAME)); tn.header.adapterId = p.targetInfo.adapterId; tn.header.id = p.targetInfo.id;
        string nmMon = ""; uint tech = p.targetInfo.outputTechnology;
        if (DisplayConfigGetDeviceInfo(ref tn) == 0) {
          var rawMon = tn.monitorFriendlyDeviceName ?? "";
          var sbMon = new System.Text.StringBuilder(rawMon.Length);
          for (int ci = 0; ci < rawMon.Length; ci++) { if (rawMon[ci] >= 0x20 && rawMon[ci] != 0x7F) sbMon.Append(rawMon[ci]); }
          nmMon = sbMon.ToString().Trim();
          if (tn.outputTechnology != 0) tech = tn.outputTechnology;
        }
        int w = 0, h = 0, hz = 0; bool pri = false;
        if (gdi.Length > 0) {
          var dm = new DEVMODEW(); dm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODEW));
          if (EnumDisplaySettingsEx(gdi, ENUM_CURRENT_SETTINGS, ref dm, 0)) { w = (int)dm.dmPelsWidth; h = (int)dm.dmPelsHeight; hz = (int)dm.dmDisplayFrequency; pri = (dm.dmPositionX == 0 && dm.dmPositionY == 0); }
        }
        if (hz <= 0 && p.targetInfo.refreshRate.Denominator > 0) hz = (int)Math.Round((double)p.targetInfo.refreshRate.Numerator / p.targetInfo.refreshRate.Denominator);
        if (!seen.Add(gdi + "|" + nmMon + "|" + p.targetInfo.id)) continue;
        list.Add(new PswScDisp { Name = nmMon.Length > 0 ? nmMon : gdi, Width = w, Height = h, RefreshHz = hz, Connector = Conn(tech), Primary = pri, GdiName = gdi });
      }
      list.Sort((a, b) => b.Primary.CompareTo(a.Primary));
    } catch { }
    return list.ToArray();
  }
}
'@ -ErrorAction SilentlyContinue
      }
      foreach ($ad in @([PswScDisplayEnum]::Get())) {
        $activeDispList.Add([ordered]@{
          name      = [string]$ad.Name
          width     = [int]$ad.Width
          height    = [int]$ad.Height
          refreshHz = [int]$ad.RefreshHz
          connector = [string]$ad.Connector
          primary   = [bool]$ad.Primary
          gdiName   = [string]$ad.GdiName
        })
      }
    } catch { }
    if ($activeDispList.Count -gt 0) {
      $script:EdidInfo.activeDisplays = @($activeDispList.ToArray())
      $script:EdidInfo.active = [ordered]@{
        name      = [string]$activeDispList[0].name
        width     = [int]$activeDispList[0].width
        height    = [int]$activeDispList[0].height
        refreshHz = [int]$activeDispList[0].refreshHz
      }
    }
    $usbcObj = [ordered]@{
      enabled        = $(if ($pwrP2 -and $null -ne $pwrP2.UsbcDpEnable) { [bool]([int]$pwrP2.UsbcDpEnable -ne 0) } else { $true })
      autoProbe      = $(if ($pwrP2 -and $null -ne $pwrP2.UsbcDpAutoProbe) { [bool]([int]$pwrP2.UsbcDpAutoProbe -ne 0) } else { $true })
      autoProbeMode  = $(if ($pwrP2 -and $null -ne $pwrP2.UsbcDpAutoProbe) { [int]$pwrP2.UsbcDpAutoProbe } else { 2 })
      learnedVid     = $(if ($pwrP2 -and $null -ne $pwrP2.UsbcDpLearnedVid -and [int]$pwrP2.UsbcDpLearnedVid -gt 0) { ('0x{0:X4}' -f [int]$pwrP2.UsbcDpLearnedVid) } else { $null })
      customDevices  = $(if ($pwrP2 -and $pwrP2.UsbcDpDevices) { [string]$pwrP2.UsbcDpDevices } else { $null })
      kmdDpEnable    = $(if ($kmdP2 -and $null -ne $kmdP2.Ps5UsbcDpEnable) { [int]$kmdP2.Ps5UsbcDpEnable } else { $null })
    }
    try {
      $pwrPs = @('C:\BC250\drivers\ps5pwr\v1.10\ps5pwr.ps1', 'C:\ProgramData\PSWloader\tools\ps5pwr\ps5pwr.ps1', "$env:ProgramFiles\PSWloader\ps5pwr.ps1", 'C:\PSWSetup\payload\drivers\ps5pwr\ps5pwr.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
      if ($pwrPs) {
        $usRaw = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $pwrPs -UsbcStatus 2>$null | Out-String).Trim()
        if ($usRaw -match '^\{') {
          $usJson = $usRaw | ConvertFrom-Json
          $usbcObj.policyOk = [bool]($usJson.policy_ok -eq 1)
          $usbcObj.tableCount = [int]$usJson.table_count
          $usbcObj.pdconMode = [int]$usJson.pdcon_mode
          $usbcObj.stateHex = [string]$usJson.state_hex
          if ($null -ne $usJson.dp_alt) { $usbcObj.dpAlt = [int]$usJson.dp_alt }
          if ($null -ne $usJson.hpd) { $usbcObj.hpd = [int]$usJson.hpd }
          if ($usJson.active_vids) { $usbcObj.activeVids = @($usJson.active_vids) }
        }
      }
    } catch { }
    $script:EdidInfo.usbcDp = $usbcObj
    if ($kmdP2 -and $null -ne $kmdP2.EnableHotplugModeSet) { $script:EdidInfo.enableHotplugModeSet = [int]$kmdP2.EnableHotplugModeSet }
    if ($pwrP2 -and $null -ne $pwrP2.HotplugMode) { $script:EdidInfo.hotplugMode = [int]$pwrP2.HotplugMode }
    if ($kmdP2 -and $null -ne $kmdP2.Ps5EdidDescriptor) { $script:EdidInfo.ps5EdidDescriptor = [int]$kmdP2.Ps5EdidDescriptor }
    try {
      $sv2t = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
      $gat = (Get-ItemProperty $sv2t -ErrorAction Stop).Active
      $dtRaw = @((Get-ItemProperty "$sv2t\Generations\$gat\Data\Ps5Modes" -ErrorAction Stop).DisplayTrail)
      $script:EdidInfo.displayTrail = @($dtRaw | Select-Object -Last 25 | ForEach-Object { [string]$_ })
    } catch { }

    $monList = New-Object System.Collections.Generic.List[object]
    $seenHex = @{}
    foreach ($hwK in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\DISPLAY' -ErrorAction SilentlyContinue)) {
      foreach ($instK in @(Get-ChildItem $hwK.PSPath -ErrorAction SilentlyContinue)) {
        $edRaw = (Get-ItemProperty "$($instK.PSPath)\Device Parameters" -Name EDID -ErrorAction SilentlyContinue).EDID
        if ($edRaw -isnot [byte[]] -or $edRaw.Length -lt 128) { continue }
        # Clone & scrub serial number fields in-place before decoding/exporting
        $eb = [byte[]]$edRaw.Clone()
        if ($eb.Length -ge 16) { $eb[12] = 0; $eb[13] = 0; $eb[14] = 0; $eb[15] = 0 }
        $mfgW = ([int]$eb[8] -shl 8) -bor [int]$eb[9]
        $mfg = ([string][char]((($mfgW -shr 10) -band 0x1F) + 64)) + ([string][char]((($mfgW -shr 5) -band 0x1F) + 64)) + ([string][char](($mfgW -band 0x1F) + 64))
        $prodHex = '{0:X4}' -f ([int]$eb[10] -bor ([int]$eb[11] -shl 8))
        $edVer = "$($eb[18]).$($eb[19])"
        $wCm = [int]$eb[21]; $hCm = [int]$eb[22]
        $diagIn = if ($wCm -gt 0 -and $hCm -gt 0) { [math]::Round([math]::Sqrt($wCm * $wCm + $hCm * $hCm) / 2.54, 1) } else { $null }
        $model = ''; $nativeMode = ''
        foreach ($off in 54, 72, 90, 108) {
          $pclk = ([int]$eb[$off] -bor ([int]$eb[$off + 1] -shl 8)) * 10000
          if ($pclk -gt 0 -and -not $nativeMode) {
            $ha = [int]$eb[$off + 2] -bor (([int]$eb[$off + 4] -band 0xF0) -shl 4)
            $hb = [int]$eb[$off + 3] -bor (([int]$eb[$off + 4] -band 0x0F) -shl 8)
            $va = [int]$eb[$off + 5] -bor (([int]$eb[$off + 7] -band 0xF0) -shl 4)
            $vb = [int]$eb[$off + 6] -bor (([int]$eb[$off + 7] -band 0x0F) -shl 8)
            $tot = ($ha + $hb) * ($va + $vb)
            $hz = if ($tot -gt 0) { [math]::Round($pclk / $tot) } else { 0 }
            if ($ha -gt 0 -and $va -gt 0) { $nativeMode = if ($hz -gt 0) { "${ha}x${va}@${hz}Hz" } else { "${ha}x${va}" } }
          } elseif ($pclk -eq 0 -and $eb[$off + 3] -eq 0xFF) {
            # Zero out ASCII monitor serial descriptor bytes 5..17
            for ($si = 5; $si -le 17; $si++) { $eb[$off + $si] = 0x20 }
          } elseif ($pclk -eq 0 -and $eb[$off + 3] -eq 0xFC -and -not $model) {
            $mBytes = $eb[($off + 5)..($off + 17)]
            $model = (([Text.Encoding]::ASCII.GetString($mBytes) -split "`n")[0] -replace '[\x00-\x1F\x7F]', '').Trim()
          }
        }
        # Recompute base block checksum (byte 127) after scrubbing
        $csum = 0; for ($ci = 0; $ci -lt 127; $ci++) { $csum = ($csum + [int]$eb[$ci]) -band 0xFF }
        $eb[127] = [byte]((256 - $csum) -band 0xFF)
        $rawHex = -join ($eb | ForEach-Object { '{0:X2}' -f $_ })
        if ($seenHex.ContainsKey($rawHex)) { continue }
        $seenHex[$rawHex] = $true
        $monList.Add([ordered]@{
          manufacturer = $mfg
          productCode  = $prodHex
          model        = $model
          nativeMode   = $nativeMode
          widthCm      = $wCm
          heightCm     = $hCm
          diagInch     = $diagIn
          edidVersion  = $edVer
          rawBytes     = $eb.Length
          rawHex       = $rawHex
        })
      }
    }
    $script:EdidInfo.monitors = @($monList.ToArray())
    if ($activeDispList.Count -gt 1) {
      $sumParts = @($activeDispList | ForEach-Object {
        $r = if ($_.width -gt 0 -and $_.height -gt 0) { "$($_.width)x$($_.height)@$($_.refreshHz)Hz" } else { '' }
        ((@($r, $_.name) | Where-Object { $_ }) -join ' ')
      })
      $script:DisplaySummary = ($sumParts -join ' + ')
    } else {
      $actTxt = if ($script:EdidInfo.active.width) { "$($script:EdidInfo.active.width)x$($script:EdidInfo.active.height)@$($script:EdidInfo.active.refreshHz)Hz" } else { '' }
      $mTxt = if ($monList.Count -gt 0) { "$($monList[0].manufacturer) $($monList[0].model)".Trim() } else { '' }
      $script:DisplaySummary = ((@($actTxt, $mTxt) | Where-Object { $_ }) -join ' · ')
    }
    ($script:EdidInfo | ConvertTo-Json -Depth 5) | Set-Content (Join-Path $d 'edid.json') -Encoding UTF8
    $edLines = New-Object System.Collections.Generic.List[string]
    if ($activeDispList.Count -gt 0) {
      foreach ($ad in $activeDispList) {
        $edLines.Add("Active: $($ad.width)x$($ad.height)@$($ad.refreshHz)Hz ($($ad.name), $($ad.connector), primary=$($ad.primary))")
      }
    } else {
      $edLines.Add("Active: $actTxt ($($script:EdidInfo.active.name))")
    }
    if ($usbcObj) {
      $edLines.Add("USB-C DP: enabled=$($usbcObj.enabled) policyOk=$($usbcObj.policyOk) mode=$($usbcObj.pdconMode) dpAlt=$($usbcObj.dpAlt) hpd=$($usbcObj.hpd) learnedVid=$($usbcObj.learnedVid) state=$($usbcObj.stateHex)")
    }
    $edLines.Add("EnableHotplugModeSet=$($script:EdidInfo.enableHotplugModeSet) HotplugMode=$($script:EdidInfo.hotplugMode) Ps5EdidDescriptor=$($script:EdidInfo.ps5EdidDescriptor)")
    foreach ($mm in $monList) {
      $edLines.Add("Monitor: $($mm.manufacturer) $($mm.model) prod=$($mm.productCode) native=$($mm.nativeMode) edid=$($mm.edidVersion) diag=$($mm.diagInch)in bytes=$($mm.rawBytes) (serial scrubbed)")
      $edLines.Add("RAW: $($mm.rawHex)")
    }
    $edLines | Set-Content (Join-Path $d 'edid.txt') -Encoding UTF8

    # 3. Enriched console / security / thermal / storage snapshot
    $csH = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $cpuH = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $sbOnH = $false
    try { $sbOnH = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch {
      try { $sbOnH = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled -eq 1) } catch { }
    }
    $cksH = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction SilentlyContinue).CustomKernelSignerLockedEnabled -eq 1)
    $tpmH = $false
    try { $tpmDev = Get-Tpm -ErrorAction Stop; $tpmH = [bool]($tpmDev.TpmPresent -and $tpmDev.TpmReady) } catch {
      $tpmH = [bool](Get-CimInstance -Namespace 'root\cimv2\security\microsofttpm' -ClassName Win32_Tpm -ErrorAction SilentlyContinue)
    }
    $vramGB = $null
    try {
      $vramSplit = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -Name VramMB -ErrorAction SilentlyContinue).VramMB
      if ($vramSplit -gt 0) { $vramGB = [math]::Round([double]$vramSplit / 1024.0, 1) }
      elseif ($vc2 -and $vc2.AdapterRAM -gt 0) { $vramGB = [math]::Round([double]$vc2.AdapterRAM / 1GB, 1) }
    } catch { }
    $violaObj = $null
    if ($script:Console -and $script:Console.gpu -in @('13DA', '13DC') -and $pwrP2) {
      $violaObj = [ordered]@{
        state     = $pwrP2.ViolaState
        wgpBefore = $pwrP2.ViolaWgpBefore
        wgpAfter  = $pwrP2.ViolaWgpAfter
        result    = $pwrP2.ViolaWgpResult
      }
    }
    $conFull = [ordered]@{}
    if ($script:Console) { foreach ($ck in $script:Console.Keys) { $conFull[$ck] = $script:Console[$ck] } }
    $conFull['cpu'] = if ($cpuH) { [string]$cpuH.Name.Trim() } else { '' }
    $conFull['cores'] = [Environment]::ProcessorCount
    $conFull['ramGB'] = if ($csH) { [math]::Round($csH.TotalPhysicalMemory / 1GB, 1) } else { $null }
    $conFull['vramGB'] = $vramGB
    $conFull['secureBoot'] = $sbOnH
    $conFull['cks'] = $cksH
    $conFull['tpm'] = $tpmH
    if ($violaObj) { $conFull['viola'] = $violaObj }
    $script:ConsoleFull = $conFull

    try {
      $pswRegT = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -ErrorAction SilentlyContinue
      if ($pswRegT -and $pswRegT.ThermalPreset) { $script:ThermalInfo.preset = [string]$pswRegT.ThermalPreset }
      $ppTxt = "$env:ProgramData\PSWloader\power-profile.txt"
      if (-not $script:ThermalInfo.preset -and (Test-Path -LiteralPath $ppTxt)) {
        $script:ThermalInfo.preset = ([IO.File]::ReadAllText($ppTxt, [Text.Encoding]::UTF8)).Trim()
      }
      if (-not $script:ThermalInfo.preset) {
        $fpVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name FanPreset -ErrorAction SilentlyContinue).FanPreset
        if ($null -ne $fpVal) {
          $script:ThermalInfo.preset = @{ 0 = 'Silent'; 1 = 'Balanced'; 2 = 'Performance'; 3 = 'Custom' }[[int]$fpVal]
          if (-not $script:ThermalInfo.preset) { $script:ThermalInfo.preset = "Preset $fpVal" }
        }
      }
      $tmJsonl = 'C:\ps5-work\thermal-manager.jsonl'
      if (Test-Path -LiteralPath $tmJsonl) {
        $fsT = [IO.File]::Open($tmJsonl, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
          $seekT = [Math]::Max(0L, $fsT.Length - 16384L)
          [void]$fsT.Seek($seekT, [IO.SeekOrigin]::Begin)
          $srT = New-Object IO.StreamReader($fsT, [Text.Encoding]::UTF8)
          $linesT = $srT.ReadToEnd() -split "`r?`n"
          for ($ti = $linesT.Count - 1; $ti -ge 0; $ti--) {
            $lnT = $linesT[$ti]
            if ($lnT -match '"event"\s*:\s*"fan_status"') {
              try {
                $fj = $lnT | ConvertFrom-Json
                if ($null -ne $fj.zone0_mainsoc) { $script:ThermalInfo.tempC = [math]::Round([double]$fj.zone0_mainsoc, 1) }
                elseif ($null -ne $fj.tctl_c) { $script:ThermalInfo.tempC = [math]::Round([double]$fj.tctl_c, 1) }
                if ($null -ne $fj.duty_percent) { $script:ThermalInfo.fanPct = [math]::Round([double]$fj.duty_percent, 1) }
                break
              } catch { }
            }
          }
        } finally { $fsT.Close() }
      }
    } catch { }

    $usbModeStr = ''
    try {
      $uipS = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
      $usbModeStr = if ($uipS -match '(?i)\\pswbot\.sys$') { 'BOT' } elseif ($uipS -match '(?i)\\uaspstor\.sys$') { 'UASP' } else { '' }
    } catch { }
    $stList = New-Object System.Collections.Generic.List[object]
    foreach ($dc in @($script:DriveCheck)) {
      $stList.Add([ordered]@{
        drive      = [string]$dc.drive
        model      = [string]$dc.model
        bus        = [string]$dc.bus
        fileSystem = [string]$dc.fileSystem
        sizeGB     = $dc.sizeGB
        freeGB     = $dc.freeGB
        readMBs    = $dc.readMBs
        writeMBs   = $dc.writeMBs
        verified   = [bool]$dc.verified
        result     = [string]$dc.result
        usbMode    = $(if ([string]$dc.bus -eq 'USB') { $usbModeStr } else { '' })
      })
    }
    $script:StorageInfo = @($stList.ToArray())

    ([ordered]@{
      schema  = 1
      console = $conFull
      thermal = $script:ThermalInfo
      pcie    = $pcieArr
      edid    = $script:EdidInfo
      storage = $script:StorageInfo
      drivers = $drv
    } | ConvertTo-Json -Depth 6) | Set-Content (Join-Path $d 'hardware.json') -Encoding UTF8
  }
  $os = Get-CimInstance Win32_OperatingSystem; $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
  $vj = $null; if (Test-Path 'C:\ProgramData\PSWloader\version.json') { $vj = Get-Content 'C:\ProgramData\PSWloader\version.json' -Raw | ConvertFrom-Json }
  $diagIdSum = ''
  try {
    $dpSum = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -ErrorAction SilentlyContinue
    if ($dpSum -and [int]$dpSum.DiagnosticsIdConfirmed -eq 1 -and [string]$dpSum.DiagnosticsId) {
      $diagIdSum = [string]$dpSum.DiagnosticsId
    }
  } catch { }
  $conSum = if ($script:ConsoleFull) { $script:ConsoleFull } else { $script:Console }
  [ordered]@{ schema = 2; selfcheck = $Ver; created = (Get-Date).ToString('s'); diagnosticsId = $diagIdSum; pswloader = $(if ($vj) { $vj.version }); firmware = [string](Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion
    console = $conSum; displaySummary = $script:DisplaySummary; restartPending = [bool]$script:RestartPending
    windows = "$($cv.DisplayVersion) $($cv.CurrentBuild).$($cv.UBR)"; language = $(if ($script:OrigUiCulture) { $script:OrigUiCulture } else { 'en-US' }); lastBoot = $os.LastBootUpTime.ToString('s')
    drivers = $drv; drives = $script:StorageInfo; bootHistory = @($last | ForEach-Object { [ordered]@{ start = $_.Start.ToString('s'); before = $_.Before; bugCheck = $_.BugCheck } })
    checks = @($Checks | ForEach-Object { [ordered]@{ state = [int]$_.State; stateName = @('ok', 'note', 'problem')[$_.State]; name = $_.Name; detail = $_.Detail; fix = $_.Fix } }) } |
    ConvertTo-Json -Depth 6 | Set-Content (Join-Path $Work 'summary.json') -Encoding UTF8
}

# 10b2. v1.3: Security, TPM 2.0, Secure Boot, CKS, Signed Drivers & Rolled Game/Anti-Cheat logs
Step 'security-and-game-logs' {
  $secDir = Join-Path $Work 'security'; New-Item -ItemType Directory -Force $secDir | Out-Null
  $sbLines = New-Object System.Collections.Generic.List[string]
  $sbLines.Add("=== PSWloader v1.4.3 Security, TPM 2.0, Secure Boot & Signed Drivers ===")
  $sbLines.Add("Generated: $((Get-Date).ToString('s')) (UTC: $((Get-Date).ToUniversalTime().ToString('u')))")
  try {
    $cvSec = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    if ($cvSec) { $sbLines.Add("OS Edition/Build: $($cvSec.EditionID) $($cvSec.DisplayVersion) $($cvSec.CurrentBuild).$($cvSec.UBR) (LCUVer=$($cvSec.LCUVer))") }
  } catch { }
  try {
    if (-not ('PswSelfCheckNative.Slc' -as [type])) {
      Add-Type -Namespace PswSelfCheckNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
    }
    [uint32]$cksOutVal = 0
    $hr = [PswSelfCheckNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$cksOutVal)
    $sbLines.Add(("CustomKernelSigners (ProductPolicy): {0} (HR=0x{1:X8})" -f $(if ($hr -eq 0) { $cksOutVal } else { 0 }), ([uint32]$hr)))
  } catch { $sbLines.Add("CustomKernelSigners (ProductPolicy): ERROR ($($_.Exception.Message))") }
  try { $sbLines.Add("Confirm-SecureBootUEFI: $(Confirm-SecureBootUEFI)") } catch { $sbLines.Add("Confirm-SecureBootUEFI: ERROR ($($_.Exception.Message))") }
  try { $sbLines.Add("Get-SecureBootPolicy: $((Get-SecureBootPolicy | Out-String).Trim())") } catch { }
  $sbLines.Add("`n--- USB-C DisplayPort (Dual Display) ---")
  try {
    $upPwr = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name UsbcDpEnable, UsbcDpDevices -ErrorAction SilentlyContinue
    $upKmd = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -Name Ps5UsbcDpEnable -ErrorAction SilentlyContinue
    $sbLines.Add("Registry: ps5pwr.UsbcDpEnable=$($upPwr.UsbcDpEnable) kmd.Ps5UsbcDpEnable=$($upKmd.Ps5UsbcDpEnable) devices=$($upPwr.UsbcDpDevices)")
    $pwrScript = Join-Path $PSScriptRoot '..\drivers\ps5pwr\ps5pwr.ps1'
    if (-not (Test-Path -LiteralPath $pwrScript)) { $pwrScript = "$env:ProgramData\PSWloader\ps5pwr.ps1" }
    if (Test-Path -LiteralPath $pwrScript) {
      $usbcJson = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $pwrScript -UsbcStatus 2>$null
      if ($usbcJson) { $sbLines.Add("ps5pwr -UsbcStatus: $(($usbcJson -join ' ').Trim())") }
    }
  } catch { $sbLines.Add("USB-C DP telemetry unavailable") }
  $sbLines.Add("`n--- BCD {current} ---")
  try { $sbLines.Add(((bcdedit.exe /enum '{current}' 2>&1) -join "`n")) } catch { }
  $sbLines.Add("`n--- TPM 2.0 (Get-Tpm / Win32_Tpm / Services / PnP) ---")
  try { $sbLines.Add((Get-Tpm -ErrorAction Stop | Select-Object * -ExcludeProperty OwnerAuth | Format-List | Out-String).Trim()) } catch { $sbLines.Add("Get-Tpm: $($_.Exception.Message)") }
  try { $sbLines.Add((Get-CimInstance -Namespace root\cimv2\Security\MicrosoftTpm -ClassName Win32_Tpm -ErrorAction Stop | Format-List SpecVersion,ManufacturerIdTxt,IsActivated_InitialValue,IsEnabled_InitialValue,IsOwned_InitialValue | Out-String).Trim()) } catch { }
  try { $sbLines.Add(((sc.exe query ps5tpm 2>&1) -join "`n")); $sbLines.Add(((sc.exe query Ps5TpmService 2>&1) -join "`n")) } catch { }
  try { $sbLines.Add((Get-CimInstance Win32_PnPEntity -Filter "Name LIKE '%Trusted Platform Module%'" -ErrorAction SilentlyContinue | Format-Table Name,Status,ConfigManagerErrorCode,Service,PNPDeviceID -AutoSize | Out-String -Width 200).Trim()) } catch { }
  $sbLines.Add("`n--- Code Integrity / CKS 2026 Policies (CiTool) ---")
  try { $sbLines.Add(((CiTool.exe --list-policies -json 2>&1) -join "`n")) } catch { }
  $sbLines.Add("`n--- CI Config, CI Protected & DeviceGuard / HVCI ---")
  try { $sbLines.Add((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config' -ErrorAction SilentlyContinue | Out-String).Trim()) } catch { }
  try { $sbLines.Add("[CI\Protected]`n" + (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -ErrorAction SilentlyContinue | Out-String).Trim()) } catch { }
  try { $sbLines.Add((Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue | Format-List SecurityServicesConfigured,SecurityServicesRunning,CodeIntegrityPolicyEnforcementStatus,UsermodeCodeIntegrityPolicyEnforcementStatus | Out-String).Trim()) } catch { }
  $sbLines.Add("`n--- Signed Drivers (PS5 / GPU / Wi-Fi / BT / Anti-Cheat) ---")
  try {
    $sd = Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue |
      Where-Object { $_.DeviceName -match 'PS5|Oberon|Salina|MediaTek|AMD|TPM|Vanguard|EasyAntiCheat|BattlEye|FACEIT|EA AntiCheat|Riot' -or $_.InfName -like 'oem*.inf' } |
      Sort-Object DeviceName |
      Format-Table DeviceName, DriverVersion, IsSigned, Signer, InfName -AutoSize | Out-String -Width 220
    $sbLines.Add($sd.Trim())
  } catch { }
  ($sbLines -join "`n") | Set-Content (Join-Path $secDir 'security-tpm-cks.txt') -Encoding UTF8

  # Rolled Game & Anti-Cheat crash / requirement failure logs (last 14 days, bounded size)
  $gDir = Join-Path $Work 'games'; New-Item -ItemType Directory -Force $gDir | Out-Null
  $gLines = New-Object System.Collections.Generic.List[string]
  $since = (Get-Date).AddDays(-14)
  $gLines.Add("=== Rolled Game Crash & Anti-Cheat Requirement Diagnostics (last 14 days) ===")
  $gLines.Add("Generated: $((Get-Date).ToString('s'))")

  $gLines.Add("`n--- 1. Application Crashes & Hangs (EventID 1000/1001/1002, newest 50) ---")
  try {
    $appEv = Get-WinEvent -FilterHashtable @{ LogName='Application'; Id=@(1000,1001,1002); StartTime=$since } -MaxEvents 50 -ErrorAction SilentlyContinue
    foreach ($e in $appEv) {
      $msg = ($e.Message -replace '\r?\n', ' | ')
      if ($msg.Length -gt 400) { $msg = $msg.Substring(0, 400) + '...' }
      $gLines.Add("[$($e.TimeCreated.ToString('s'))] ID=$($e.Id) [$($e.ProviderName)] $msg")
    }
  } catch { }

  $gLines.Add("`n--- 2. Code Integrity / Blocked Drivers (CodeIntegrity/Operational, newest 50) ---")
  try {
    $ciEv = Get-WinEvent -FilterHashtable @{ LogName='Microsoft-Windows-CodeIntegrity/Operational'; StartTime=$since } -MaxEvents 50 -ErrorAction SilentlyContinue
    foreach ($e in $ciEv) {
      $msg = ($e.Message -replace '\r?\n', ' | ')
      if ($msg.Length -gt 400) { $msg = $msg.Substring(0, 400) + '...' }
      $gLines.Add("[$($e.TimeCreated.ToString('s'))] ID=$($e.Id) $msg")
    }
  } catch { }

  $gLines.Add("`n--- 3. System Anti-Cheat / Service / TPM / SecureBoot Events (newest 50) ---")
  try {
    $acPat = 'Vanguard|vgk|vgc|EasyAntiCheat|EAC|BattlEye|BEDaisy|FACEIT|EAAntiCheat|Javelin|RICOCHET|randgrid|GameGuard|XIGNCODE|TPM|SecureBoot|CodeIntegrity'
    $sysEv = Get-WinEvent -FilterHashtable @{ LogName='System'; StartTime=$since } -MaxEvents 400 -ErrorAction SilentlyContinue |
      Where-Object { $_.Id -in 7000,7009,7023,7024,7031,7034 -or $_.ProviderName -match $acPat -or $_.Message -match $acPat } |
      Select-Object -First 50
    foreach ($e in $sysEv) {
      $msg = ($e.Message -replace '\r?\n', ' | ')
      if ($msg.Length -gt 400) { $msg = $msg.Substring(0, 400) + '...' }
      $gLines.Add("[$($e.TimeCreated.ToString('s'))] ID=$($e.Id) [$($e.ProviderName)] $msg")
    }
  } catch { }

  $gLines.Add("`n--- 4. Rolled Anti-Cheat Log Tails (newest 3 files per product, last 60 lines each) ---")
  $acLogDirs = @(
    'C:\Program Files\Riot Vanguard\Logs',
    'C:\Program Files\EA\AC',
    'C:\Program Files\FACEIT AC',
    'C:\Program Files (x86)\EasyAntiCheat',
    'C:\Program Files (x86)\EasyAntiCheat_EOS',
    "$env:APPDATA\EasyAntiCheat",
    "$env:LOCALAPPDATA\EasyAntiCheat"
  )
  foreach ($ld in $acLogDirs) {
    if (Test-Path -LiteralPath $ld) {
      $files = Get-ChildItem -LiteralPath $ld -File -Include *.log,*.txt -Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 3
      foreach ($lf in $files) {
        $gLines.Add("`n>> $($lf.FullName) ($($lf.LastWriteTime.ToString('s')), $($lf.Length) B)")
        try {
          foreach ($ln in (Get-Content -LiteralPath $lf.FullName -Tail 60 -ErrorAction SilentlyContinue)) { $gLines.Add("   $ln") }
        } catch { }
      }
    }
  }

  $gLines.Add("`n--- 5. Recent User-Mode Crash Dumps (listing only, newest 20) ---")
  $dmpDir = Join-Path $env:LOCALAPPDATA 'CrashDumps'
  if (Test-Path -LiteralPath $dmpDir) {
    Get-ChildItem -LiteralPath $dmpDir -Filter '*.dmp' -File -ErrorAction SilentlyContinue |
      Sort-Object LastWriteTime -Descending | Select-Object -First 20 |
      ForEach-Object { $gLines.Add("  $($_.LastWriteTime.ToString('s'))  $([math]::Round($_.Length/1MB,1)) MB  $($_.Name)") }
  }
  ($gLines -join "`n") | Set-Content (Join-Path $gDir 'game-anticheat-logs.txt') -Encoding UTF8
}

Prog 91 'Removing personal details'
# 10c. v1.5: anonymize - user and computer names, Wi-Fi names, MAC addresses, serial numbers, device UUID and e-mail addresses are
# replaced in every text file; raw event logs (.evtx, binary, carry the computer name) are not kept - their readable copies are
Step 'anonymize' {
  $map = [ordered]@{}
  $skipAnon = @('system', 'administrator', 'administrators', 'default', 'defaultaccount', 'guest', 'wdagutilityaccount', 'user', 'admin', 'localservice', 'networkservice', 'ps5', 'ps5pro', 'psw', 'pswloader', 'amd', 'gpu', 'sony', 'oberon', 'viola', 'windows', 'owner', 'gaming', 'playstation', 'playstation 5', 'playstation5', 'console', 'desktop', 'ps5win11', 'pswldr')
  $add = { param($v, $t) if ($v -and "$v".Trim().Length -ge 3 -and -not $map.Contains("$v".Trim())) { $map["$v".Trim()] = $t } }
  $addUser = { param($v, $t)
    if ($v) {
      $tv = "$v".Trim()
      if ($tv.Length -ge 3 -and ($tv.ToLowerInvariant() -notin $skipAnon) -and -not $tv.EndsWith('$')) { & $add $tv $t }
    }
  }
  & $addUser $env:COMPUTERNAME '<computer>'
  try { $i = 0; foreach ($u in Get-ChildItem C:\Users -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin 'Public', 'Default', 'Default User', 'All Users' }) { $i++; & $addUser $u.Name "<user$i>" } } catch { }
  & $addUser $env:USERNAME '<user>'
  try { foreach ($lu in Get-LocalUser -ErrorAction Stop) { if ($lu.FullName) { & $addUser $lu.FullName '<user-name>' } } } catch { }
  try {
    $j = 0
    foreach ($l in @(netsh wlan show profiles 2>$null)) {
      if ($l -and ($l -match 'All User Profile|Profil f|Perfil de todos|Profil Tous|所有用户') -and ($l -match ':\s*(.+)$') -and $Matches[1]) {
        $j++; & $add $Matches[1].Trim() "<wifi$j>"
      }
    }
  } catch { }
  try {
    $k = 0
    foreach ($sn in @((Get-PhysicalDisk -ErrorAction SilentlyContinue).SerialNumber) + @((Get-Disk -ErrorAction SilentlyContinue).SerialNumber) + @((Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SerialNumber)) {
      if ($sn) {
        $tsn = "$sn".Trim()
        if ($tsn.Length -ge 5 -and $tsn -notmatch '^[0_\-\.\s]+$' -and $tsn -notmatch '^(?i)(none|default|unknown|null|n/a|not\s+specified|to\s+be\s+filled.*|system\s+serial.*|0x0+)$') {
          $k++; & $add $tsn "<serial$k>"
        }
      }
    }
  } catch { }
  try { & $add (Get-CimInstance Win32_ComputerSystemProduct -ErrorAction SilentlyContinue).UUID '<device-uuid>' } catch { }
  try { & $add (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).ProductId '<product-id>' } catch { }
  $keys = @($map.Keys | Where-Object { $_ } | Sort-Object Length -Descending)
  Get-ChildItem $Work -Recurse -File -Include *.evtx -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  foreach ($f in Get-ChildItem $Work -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(txt|log|json|xml|csv|ini|cfg|reg|inf)$' -or $_.Extension -eq '' }) {
    try {
      $t = [IO.File]::ReadAllText($f.FullName); $o = $t
      foreach ($kk in $keys) {
        $rxPat = if ($kk.Length -le 5) { "(?<![A-Za-z0-9_])$([regex]::Escape($kk))(?![A-Za-z0-9_])" } else { [regex]::Escape($kk) }
        $t = [regex]::Replace($t, $rxPat, $map[$kk], 'IgnoreCase')
      }
      $t = [regex]::Replace($t, '\b([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b', '<mac>')
      $t = [regex]::Replace($t, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<e-mail>')
      $t = [regex]::Replace($t, '(?im)^(\s*OwnerAuth\s*[:=]\s*).*$', '$1<redacted>')
      $t = [regex]::Replace($t, '(?im)^("DigitalProductId4?"=hex(?:[^:]*):)[0-9a-fA-F,\\\r\n\s]+', '$1<redacted>')
      $t = [regex]::Replace($t, '\bS-1-5-21-\d+-\d+-\d+(?:-\d+)?\b', 'S-1-5-21-<redacted>')
      $t = [regex]::Replace($t, '\b192\.168\.\d{1,3}\.\d{1,3}\b', '<lan-ip>')
      $t = [regex]::Replace($t, '\b172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}\b', '<lan-ip>')
      $t = [regex]::Replace($t, '\b10\.(?!0\.(?:1\d{4}|2\d{4})\b)\d{1,3}\.\d{1,3}\.\d{1,3}\b', '<lan-ip>')
      if ($t -ne $o) { [IO.File]::WriteAllText($f.FullName, $t) }
    } catch { }
  }
  # Same-length in-place ASCII + UTF-16LE redaction inside binary .dmp crash dumps (preserves 100% of WinDbg RVAs/offsets/stacks)
  $dmpSecrets = @($keys | Where-Object { $_ -and ([string]$_).Length -ge 5 -and (([string]$_).ToLowerInvariant() -notin @('driver', 'drivers', 'kernel', 'directx', 'microsoft', 'radeon', 'vulkan', 'desktop')) })
  $dmpFiles = @(Get-ChildItem $Work -Recurse -File -Filter '*.dmp' -ErrorAction SilentlyContinue)
  if ($dmpFiles.Count -gt 0 -and $dmpSecrets.Count -gt 0) {
    try {
      if (-not ('PswDmpScrubber' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
public static class PswDmpScrubber {
  private static int ReplaceSameLen(byte[] buf, byte[] patUpper, byte[] patLower, bool utf16) {
    int n = patUpper.Length, hits = 0, limit = buf.Length - n;
    for (int i = 0; i <= limit; i++) {
      byte b0 = buf[i];
      if (b0 != patUpper[0] && b0 != patLower[0]) continue;
      bool ok = true;
      for (int j = 1; j < n; j++) {
        byte bj = buf[i + j];
        if (bj != patUpper[j] && bj != patLower[j]) { ok = false; break; }
      }
      if (ok) {
        if (utf16) {
          for (int j = 0; j < n; j += 2) { buf[i + j] = (byte)'X'; buf[i + j + 1] = 0; }
        } else {
          for (int j = 0; j < n; j++) { buf[i + j] = (byte)'X'; }
        }
        hits++;
        i += n - 1;
      }
    }
    return hits;
  }
  public static void Scrub(string path, string[] secrets) {
    byte[] buf = File.ReadAllBytes(path);
    int changed = 0;
    foreach (string s in secrets) {
      if (string.IsNullOrEmpty(s) || s.Length < 5) continue;
      string up = s.ToUpperInvariant(), lo = s.ToLowerInvariant();
      changed += ReplaceSameLen(buf, Encoding.UTF8.GetBytes(up), Encoding.UTF8.GetBytes(lo), false);
      changed += ReplaceSameLen(buf, Encoding.Unicode.GetBytes(up), Encoding.Unicode.GetBytes(lo), true);
    }
    if (changed > 0) File.WriteAllBytes(path, buf);
  }
}
'@
      }
      foreach ($df in $dmpFiles) {
        try { [PswDmpScrubber]::Scrub($df.FullName, [string[]]$dmpSecrets) } catch { }
      }
    } catch { }
  }
  "Replaced in the text files: user and computer names, Wi-Fi names, MAC addresses, serial numbers, device UUID, product id, DigitalProductId, TPM OwnerAuth, account SIDs, LAN IPv4 addresses, e-mail addresses ($($keys.Count) values). Raw event logs removed (readable copies kept). Crash dumps scrubbed in-place (computer/user/serial identifiers masked at identical byte offsets so debug symbols and stack traces stay intact)." |
    Set-Content (Join-Path $Work 'ANONYMIZED.txt') -Encoding UTF8
}

Prog 94 'Creating the zip file'
# 11. zip
L 'creating zip'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
if (Test-Path $Zip) { Remove-Item $Zip -Force }
# entry by entry with '/' separators (CreateFromDirectory in Windows PowerShell 5.1 writes '\', which other tools misread)
$workParent = Split-Path -Parent $Work
$zipEntries = 0
$hasSummaryOrChecks = $false
$za = [IO.Compression.ZipFile]::Open($Zip, [IO.Compression.ZipArchiveMode]::Create)
try {
  foreach ($f in Get-ChildItem -LiteralPath $Work -Recurse -File) {
    $rel = $f.FullName.Substring($workParent.Length + 1).Replace('\', '/')
    try {
      [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($za, $f.FullName, $rel, [IO.Compression.CompressionLevel]::Optimal)
      $zipEntries++
      if ($f.Name -in 'summary.json', 'checks.json') { $hasSummaryOrChecks = $true }
    } catch {
      L "zip skip $rel : $($_.Exception.Message)"
    }
  }
} finally { $za.Dispose() }
Remove-Item $Work -Recurse -Force -ErrorAction SilentlyContinue
$isTempDiag = ($ChecksOnly -or $SilentDiag)
if (-not $isTempDiag) {
  # keep the newest 10 support zips
  Get-ChildItem $Base -Filter 'PSW-selfcheck-*.zip' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Force -ErrorAction SilentlyContinue
  $mb = [math]::Round((Get-Item $Zip).Length / 1MB, 1)
  Write-Host ''
  Write-Host "Done: $Zip ($mb MB)"
  Write-Host 'Send this file with your support request.'
  Prog 100 'Done'; if ($ProgressFile) { try { Add-Content -LiteralPath $ProgressFile -Value "ZIP`t$Zip" -Encoding UTF8 } catch { } }
}
$skipPreRebootAutoDiag = $false
if ($script:RestartPending) {
  $skipPreRebootAutoDiag = $true
  try {
    foreach ($ep in @(Get-PswEspVolumeRoots)) {
      if (Test-Path -LiteralPath "$ep\PSWloader\installing.flag") { $skipPreRebootAutoDiag = $true; break }
    }
  } catch { }
}
if ($zipEntries -ge 3 -and $hasSummaryOrChecks -and -not $NoDiagUpload -and ($OneTimeDiag -or $DiagTrigger -eq 'remote_pull' -or -not $skipPreRebootAutoDiag)) {
  $upCandidates = @(
    (Join-Path $PSScriptRoot 'PSWDiagUpload.ps1'),
    "$env:ProgramFiles\PSWloader\PSWDiagUpload.ps1",
    'C:\PSWloader\selfcheck\PSWDiagUpload.ps1'
  )
  $upScript = $upCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($upScript) {
    $psExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    if ($OneTimeDiag) {
      Prog 96 'Encrypting and sending diagnostics'
      try {
        $upArgs = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $upScript, '-ZipPath', $Zip, '-Trigger', 'one_time', '-OneTime', '-DeleteZipAfter')
        if ($DiagResultFile) { $upArgs += @('-ResultFile', $DiagResultFile) }
        & $psExe @upArgs | Out-Null
      } catch {
        if ($DiagResultFile) {
          try { ([ordered]@{ status = 'failed'; encrypted = $true; deviceId = ''; error = $_.Exception.Message; timeUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json) | Set-Content -LiteralPath $DiagResultFile -Encoding UTF8 } catch { }
        }
      }
      Remove-Item -LiteralPath $Zip -Force -ErrorAction SilentlyContinue
      Prog 100 'Done'
    } elseif ($isTempDiag) {
      try {
        $upTempArgs = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $upScript, '-ZipPath', $Zip, '-Trigger', $DiagTrigger, '-DeleteZipAfter')
        if ($PullId) { $upTempArgs += @('-PullId', $PullId) }
        & $psExe @upTempArgs | Out-Null
      } catch { }
      Remove-Item -LiteralPath $Zip -Force -ErrorAction SilentlyContinue
    } else {
      try { Start-Process -FilePath $psExe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "`"$upScript`"", '-ZipPath', "`"$Zip`"", '-Trigger', $DiagTrigger) | Out-Null } catch { }
    }
  } elseif ($isTempDiag) {
    if ($OneTimeDiag -and $DiagResultFile) {
      try { ([ordered]@{ status = 'failed'; encrypted = $true; deviceId = ''; error = 'PSWDiagUpload.ps1 missing'; timeUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json) | Set-Content -LiteralPath $DiagResultFile -Encoding UTF8 } catch { }
    }
    Remove-Item -LiteralPath $Zip -Force -ErrorAction SilentlyContinue
  }
} elseif ($isTempDiag) {
  Remove-Item -LiteralPath $Zip -Force -ErrorAction SilentlyContinue
}
if ($script:DiagCollectLock) { Remove-Item -LiteralPath $script:DiagCollectLock -Force -ErrorAction SilentlyContinue }
if (-not $NoExplorer -and -not $isTempDiag) { Start-Process explorer.exe "/select,`"$Zip`"" }
