<#
  Intune - BitLocker startup PIN (TPM+PIN) setup for standard users
  Used as the install command of the Win32 app (or as a Remediations remediation script).

  How it works
    1. Runs as SYSTEM (needed for Add-BitLockerKeyProtector).
    2. Opens a named pipe that only the logged-on user (and SYSTEM) can access.
    3. Starts a one-off scheduled task in the USER's session that shows a PIN dialog.
    4. The dialog sends the PIN over the pipe (never written to disk or logs).
    5. SYSTEM swaps the TPM-only protector for TPM+PIN and replies to the dialog.
  If the user cancels or nobody is logged on, nothing changes and the next
  run prompts again.

  PIN rules
    - Minimum length: default 6 (max 20). If the BitLocker policy "Configure minimum PIN length
      for startup" is set on the device (HKLM\SOFTWARE\Policies\Microsoft\FVE\MinimumPIN),
      that value is used instead, unless -MinLength is given explicitly.
    - Enhanced PIN: if the policy "Allow enhanced PINs for startup" is enabled on the device
      (HKLM\SOFTWARE\Policies\Microsoft\FVE\UseEnhancedPin = 1), the PIN may contain letters,
      digits and special characters (printable ASCII only). Otherwise digits only.
      The -AllowEnhancedPin switch forces enhanced mode regardless of the registry.

  Dialog
    - WPF dialog (follows the user's light/dark theme). Header colour: -AccentColor '#RRGGBB'.
    - Optional logo: add Logo.png (transparent PNG, square, e.g. 256x256) to the package folder next to this script.
      It is shown on a white rounded badge in the header, so it works on any header colour.

  Timeout
    - The dialog closes itself after -TimeoutMinutes (default 10) and the script exits with 0 (not detected -> Intune retries later).
      Set the app's Maximum allowed run time above this, e.g. 20 minutes.

  Hardening
    - PIN is passed over an ACL-restricted named pipe, never written to disk or logs.
    - SecureString is built char by char (no ConvertTo-SecureString -AsPlainText).
    - Simple PINs (111111, 123456, 121212, qwerty ...) are rejected in the dialog and again on the SYSTEM side.
    - The temporary work folder (unique per run) is locked down (SYSTEM/Administrators full, user read only) and removed afterwards.
    - TPM+PIN is added and verified BEFORE the TPM-only protector is removed; only one run at a time (mutex).

  NOTE: save this file as UTF-8 WITH BOM, otherwise Windows PowerShell 5.1 garbles ä/ö in the dialog text.
  Requires: Windows PowerShell 5.1, Windows 10/11 Pro or higher, TPM.
#>
param(
    [int]$MinLength = 6,
    [switch]$AllowEnhancedPin,
    [int]$TimeoutMinutes = 10,
    [string]$AccentColor = '#0F6CBD',  # header colour of the dialog, e.g. your brand colour
    [switch]$PreviewDialog             # shows the dialog only (no BitLocker changes); run as a normal user: powershell -STA -File .\Remediate-BitLockerPin.ps1 -PreviewDialog
)

# The Intune agent may start us as a 32-bit process; BitLocker cmdlets need 64-bit PowerShell
if (-not $PreviewDialog -and -not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
    $ps64 = Join-Path $env:windir 'sysnative\WindowsPowerShell\v1.0\powershell.exe'
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-TimeoutMinutes', $TimeoutMinutes, '-AccentColor', $AccentColor)
    if ($PSBoundParameters.ContainsKey('MinLength')) { $a += @('-MinLength', $MinLength) }
    if ($AllowEnhancedPin) { $a += '-AllowEnhancedPin' }
    & $ps64 @a
    exit $LASTEXITCODE
}

$ErrorActionPreference = 'Stop'
$mp       = $env:SystemDrive
$runId    = [guid]::NewGuid().ToString('N')
$workDir  = Join-Path $env:ProgramData ('BitLockerPin-' + $runId)   # unique per run
$uiScript = Join-Path $workDir 'Prompt-UI.ps1'
$taskName = 'BitLockerPinPrompt-' + $runId
$pipeName = 'BLPin-' + [guid]::NewGuid().ToString('N')

if ($AccentColor -notmatch '^#[0-9A-Fa-f]{6}$') { $AccentColor = '#0F6CBD' }

# ---------- Resolve PIN rules from device policy (unless given explicitly) ----------
$fve = 'HKLM:\SOFTWARE\Policies\Microsoft\FVE'
if (-not $PSBoundParameters.ContainsKey('MinLength')) {
    $regMin = (Get-ItemProperty -Path $fve -Name 'MinimumPIN' -ErrorAction SilentlyContinue).MinimumPIN
    if ($regMin -and $regMin -ge 4 -and $regMin -le 20) { $MinLength = [int]$regMin }
}
$enhanced = $AllowEnhancedPin.IsPresent
if (-not $enhanced) {
    $regEnh = (Get-ItemProperty -Path $fve -Name 'UseEnhancedPin' -ErrorAction SilentlyContinue).UseEnhancedPin
    if ($regEnh -eq 1) { $enhanced = $true }
}

# ---------- Simple PIN check (shared by the dialog and the SYSTEM side) ----------
$fnCode = @'
function Test-SimplePin([string]$Pin) {
    $p = $Pin.ToLowerInvariant()
    $n = $p.Length
    if ($n -lt 2) { return $true }
    # same character repeated: 111111
    if ($p -match '^(.)\1+$') { return $true }
    # sequential up or down: 123456, 654321, abcdef
    $asc = $true; $desc = $true
    for ($i = 1; $i -lt $n; $i++) {
        $d = [int][char]$p[$i] - [int][char]$p[$i - 1]
        if ($d -ne 1)  { $asc = $false }
        if ($d -ne -1) { $desc = $false }
    }
    if ($asc -or $desc) { return $true }
    # repeated block: 121212, 123123, 12341234
    for ($len = 1; $len -le [math]::Floor($n / 2); $len++) {
        if ($n % $len -eq 0) {
            $block = $p.Substring(0, $len)
            if (($block * [int]($n / $len)) -eq $p) { return $true }
        }
    }
    # common PINs / passwords
    $common = @('112233','123321','147258','147258369','159753','1357924680','696969','789456','password','qwerty','qwerty123','salasana','admin123')
    if ($common -contains $p) { return $true }
    return $false
}
'@
. ([scriptblock]::Create($fnCode))

# ---------- UI script (runs in the user's session) ----------
$uiCode = @'
param(
    [string]$PipeName,
    [int]$MinLength = 6,
    [switch]$AllowEnhancedPin,
    [string]$AccentColor = '#0F6CBD',
    [string]$LogoPath = '',
    [int]$TimeoutMinutes = 10
)
#FNMARKER
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$preview = [string]::IsNullOrEmpty($PipeName)   # preview mode: no pipe, nothing is changed
function Write-UiLog($text) {
    try { Add-Content -Path (Join-Path $env:TEMP 'BitLockerPinUI.log') -Value ('{0} {1}' -f (Get-Date -Format s), $text) } catch {}
}
try {
if (-not $preview) {
    $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PipeName, [System.IO.Pipes.PipeDirection]::InOut)
    $client.Connect(15000)
    $reader = New-Object System.IO.StreamReader($client)
    $writer = New-Object System.IO.StreamWriter($client)
    $writer.AutoFlush = $true
} else {
    $client = $null
    $writer = New-Object System.IO.StreamWriter([System.IO.Stream]::Null)
    $reader = New-Object System.IO.StringReader('OK')
}

# ---- theme: follow the user's light/dark setting ----
$light = 1
try { $light = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme } catch {}
if ($light -eq 0) { $bg = '#202020'; $fg = '#FFFFFF'; $sub = '#B3B3B3'; $border = '#5A5A5A'; $inputBg = '#2D2D2D' }
else              { $bg = '#FFFFFF'; $fg = '#1F1F1F'; $sub = '#605E5C'; $border = '#C8C6C4'; $inputBg = '#FFFFFF' }
if ($AccentColor -notmatch '^#[0-9A-Fa-f]{6}$') { $AccentColor = '#0F6CBD' }

$xamlText = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="BitLocker-aloitus-PIN" Width="460" SizeToContent="Height"
        WindowStartupLocation="CenterScreen" ResizeMode="NoResize" Topmost="True"
        Background="__BG__" Foreground="__FG__" FontFamily="Segoe UI" FontSize="13"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="__ACCENT__"/>
      <Setter Property="BorderBrush" Value="__ACCENT__"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="20,7"/>
      <Setter Property="Margin" Value="10,0,0,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnSecondary" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="__FG__"/>
      <Setter Property="BorderBrush" Value="__BORDER__"/>
    </Style>
    <Style TargetType="PasswordBox">
      <Setter Property="Height" Value="34"/>
      <Setter Property="Padding" Value="8,0"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Background" Value="__INPUTBG__"/>
      <Setter Property="Foreground" Value="__FG__"/>
      <Setter Property="BorderBrush" Value="__BORDER__"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Margin" Value="0,4,0,12"/>
    </Style>
  </Window.Resources>
  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <Border Grid.Row="0" Background="__ACCENT__" Padding="24,18">
      <StackPanel Orientation="Horizontal">
        <Border x:Name="LogoBadge" Background="White" CornerRadius="10" Padding="6" Margin="0,0,16,0" Visibility="Collapsed" VerticalAlignment="Center">
          <Image x:Name="Logo" Width="44" Height="44" RenderOptions.BitmapScalingMode="HighQuality"/>
        </Border>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Suojaa laitteesi" FontSize="20" FontWeight="SemiBold" Foreground="White"/>
          <TextBlock Text="BitLocker-aloitus-PIN" FontSize="12" Foreground="#E6FFFFFF" Margin="0,2,0,0"/>
        </StackPanel>
      </StackPanel>
    </Border>
    <Grid Grid.Row="1" Margin="24,20,24,22">
      <StackPanel x:Name="FormPanel">
        <TextBlock x:Name="Info" TextWrapping="Wrap"/>
        <TextBlock x:Name="Rule" TextWrapping="Wrap" Foreground="__SUB__" FontSize="12" Margin="0,8,0,16"/>
        <TextBlock Text="PIN-koodi"/>
        <PasswordBox x:Name="Pin1"/>
        <TextBlock Text="PIN-koodi uudelleen"/>
        <PasswordBox x:Name="Pin2"/>
        <TextBlock x:Name="Err" TextWrapping="Wrap" Foreground="#D13438" MinHeight="20" Margin="0,0,0,4"/>
        <TextBlock x:Name="Countdown" TextWrapping="Wrap" Foreground="__SUB__" FontSize="11" MinHeight="16" Margin="0,0,0,12"/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
          <Button x:Name="BtnLater" Content="Myöhemmin" Style="{StaticResource BtnSecondary}"/>
          <Button x:Name="BtnOk" Content="Aseta PIN" Style="{StaticResource Btn}" IsDefault="True"/>
        </StackPanel>
      </StackPanel>
      <StackPanel x:Name="ResultPanel" Visibility="Collapsed" HorizontalAlignment="Center">
        <TextBlock x:Name="ResIcon" FontFamily="Segoe UI Symbol" FontSize="44" HorizontalAlignment="Center" Margin="0,4,0,6"/>
        <TextBlock x:Name="ResTitle" FontSize="18" FontWeight="SemiBold" HorizontalAlignment="Center"/>
        <TextBlock x:Name="ResText" TextWrapping="Wrap" TextAlignment="Center" Foreground="__SUB__" Margin="0,8,0,18" MaxWidth="380"/>
        <Button x:Name="BtnClose" Content="Sulje" Style="{StaticResource Btn}" HorizontalAlignment="Center" Margin="0"/>
      </StackPanel>
    </Grid>
  </Grid>
</Window>
"@
$xamlText = $xamlText.Replace('__ACCENT__', $AccentColor).Replace('__BG__', $bg).Replace('__FG__', $fg).Replace('__SUB__', $sub).Replace('__BORDER__', $border).Replace('__INPUTBG__', $inputBg)

[xml]$xml = $xamlText
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
$c = @{}
foreach ($n in 'Logo','LogoBadge','FormPanel','ResultPanel','Info','Rule','Pin1','Pin2','Err','Countdown','BtnOk','BtnLater','BtnClose','ResIcon','ResTitle','ResText') { $c[$n] = $win.FindName($n) }
$brush = New-Object System.Windows.Media.BrushConverter

$c.Info.Text = 'Organisaatiosi vaatii laitteen käynnistyksessä kysyttävän BitLocker-PIN-koodin. PIN kysytään aina, kun laite käynnistetään.'
if ($AllowEnhancedPin) {
    $c.Rule.Text = "PIN:n pituus on $MinLength-20 merkkiä. Voit käyttää kirjaimia, numeroita ja erikoismerkkejä, mutta vain englantilaisella näppäimistöllä kirjoitettavia merkkejä (ei ä, ö, å), koska PIN syötetään ennen Windowsin käynnistymistä."
} else {
    $c.Rule.Text = "PIN:n pituus on $MinLength-20 numeroa."
}

if ($LogoPath -and (Test-Path $LogoPath)) {
    try {
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.UriSource = New-Object System.Uri($LogoPath); $bi.CacheOption = 'OnLoad'; $bi.EndInit()
        $c.Logo.Source = $bi; $c.LogoBadge.Visibility = 'Visible'
    } catch {}
}

$script:sent = $false

function Show-Result([bool]$success) {
    $c.FormPanel.Visibility = 'Collapsed'
    $c.ResultPanel.Visibility = 'Visible'
    if ($success) {
        $c.ResIcon.Text = [string][char]0x2714; $c.ResIcon.Foreground = $brush.ConvertFromString('#107C10')
        $c.ResTitle.Text = 'PIN-koodi asetettu'
        $c.ResText.Text = 'Laite kysyy PIN-koodia seuraavassa käynnistyksessä. Muista PIN-koodi äläkä säilytä sitä laitteen mukana.'
    } else {
        $c.ResIcon.Text = '!'; $c.ResIcon.Foreground = $brush.ConvertFromString('#D13438')
        $c.ResTitle.Text = 'PIN-koodin asetus epäonnistui'
        $c.ResText.Text = 'Yritä myöhemmin uudelleen tai ota yhteys IT-tukeen.'
    }
}

$c.BtnOk.Add_Click({
  try {
    $p = $c.Pin1.Password
    if ($p -ne $c.Pin2.Password) { $c.Err.Text = 'PIN-koodit eivät täsmää.'; return }
    if ($p.Length -lt $MinLength -or $p.Length -gt 20) { $c.Err.Text = "PIN:n pituus on $MinLength-20 merkkiä."; return }
    if ($AllowEnhancedPin) {
        if ($p -notmatch '^[\x20-\x7E]+$') { $c.Err.Text = 'Käytä vain englantilaisen näppäimistön merkkejä (ei ä, ö, å).'; return }
    } else {
        if ($p -notmatch '^\d+$') { $c.Err.Text = 'PIN saa sisältää vain numeroita.'; return }
    }
    if (Test-SimplePin $p) { $c.Err.Text = 'PIN on liian yksinkertainen (esim. toistuvia tai peräkkäisiä merkkejä). Valitse toinen.'; return }

    $c.Pin1.IsEnabled = $false; $c.Pin2.IsEnabled = $false; $c.BtnOk.IsEnabled = $false; $c.BtnLater.IsEnabled = $false
    $timer.Stop(); $c.Countdown.Text = ''
    $c.Err.Foreground = $brush.ConvertFromString($sub); $c.Err.Text = 'Asetetaan PIN-koodia...'
    $win.Dispatcher.Invoke([System.Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)

    $script:sent = $true
    $writer.WriteLine('PIN:' + $p)
    $reply = $reader.ReadLine()
    $p = $null
    Show-Result ($reply -eq 'OK')
  } catch {
    Write-UiLog ($_ | Out-String)
    try { $writer.WriteLine('UIERROR:' + ($_.Exception.Message -replace '\s+', ' ')) } catch {}
    $script:sent = $true
    $win.Close()
  }
})
$c.BtnLater.Add_Click({ $script:sent = $true; $writer.WriteLine('CANCEL'); $win.Close() })
$c.BtnClose.Add_Click({ $win.Close() })
$win.Add_ContentRendered({ $win.Activate() | Out-Null; $c.Pin1.Focus() | Out-Null })

# ---- the dialog closes itself when nobody reacts; the install is then retried later by Intune ----
$script:deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)
$timer.Add_Tick({
    $left = $script:deadline - (Get-Date)
    if ($left.TotalSeconds -le 0) {
        $timer.Stop()
        if (-not $script:sent) { $script:sent = $true; try { $writer.WriteLine('TIMEOUT') } catch {}; $win.Close() }
        return
    }
    $c.Countdown.Text = ('Ikkuna sulkeutuu automaattisesti {0}:{1:00} kuluttua ja avautuu myöhemmin uudelleen.' -f [int][math]::Floor($left.TotalMinutes), $left.Seconds)
})
$timer.Start()

[void]$win.ShowDialog()
if (-not $script:sent) { $writer.WriteLine('CANCEL') }   # window closed with X
if ($client) { $client.Dispose() }
} catch {
    Write-UiLog ($_ | Out-String)
    if ($preview) { throw }
    try { $writer.WriteLine('UIERROR:' + ($_.Exception.Message -replace '\s+', ' ')) } catch {}
}
'@
$uiCode = $uiCode.Replace('#FNMARKER', $fnCode)

if ($PreviewDialog) {
    $tmpUi = Join-Path $env:TEMP 'BitLockerPinPreview.ps1'
    Set-Content -Path $tmpUi -Value $uiCode -Encoding UTF8
    $a = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $tmpUi, '-MinLength', $MinLength, '-AccentColor', $AccentColor, '-TimeoutMinutes', $TimeoutMinutes)
    if ($enhanced) { $a += '-AllowEnhancedPin' }
    $logo = Join-Path $PSScriptRoot 'Logo.png'
    if (Test-Path $logo) { $a += @('-LogoPath', $logo) }
    & powershell.exe @a
    Remove-Item -Path $tmpUi -Force -ErrorAction SilentlyContinue
    exit 0
}

# ---------- Pre-checks ----------
$vol = Get-BitLockerVolume -MountPoint $mp
if ($vol.VolumeStatus -eq 'FullyDecrypted') { Write-Output 'OS drive not encrypted'; exit 0 }
$types = $vol.KeyProtector.KeyProtectorType
if (($types -contains 'TpmPin') -and -not ($types -contains 'Tpm')) { Write-Output 'PIN already set'; exit 0 }
if ($types -contains 'TpmPin') {
    # TPM+PIN exists but a TPM-only protector is still there (an earlier run was interrupted) -> finish the swap, no dialog
    try {
        foreach ($k in @($vol.KeyProtector | Where-Object KeyProtectorType -eq 'Tpm')) {
            Remove-BitLockerKeyProtector -MountPoint $mp -KeyProtectorId $k.KeyProtectorId -ErrorAction Stop | Out-Null
        }
        Resume-BitLocker -MountPoint $mp -ErrorAction SilentlyContinue | Out-Null
        Write-Output 'Removed leftover TPM-only protector'; exit 0
    } catch { Write-Output "Error: $($_.Exception.Message)"; exit 1 }
}

# Safety: never touch protectors unless a recovery password exists (and should be escrowed to Entra ID)
if (-not ($vol.KeyProtector.KeyProtectorType -contains 'RecoveryPassword')) {
    Write-Output 'No recovery password protector - aborting'; exit 1
}

# Remove leftovers of earlier runs that were killed (older than 2 hours) and idle prompt tasks
Get-ChildItem -Path $env:ProgramData -Directory -Filter 'BitLockerPin*' -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddHours(-2) } |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
Get-ScheduledTask -TaskName 'BitLockerPinPrompt*' -ErrorAction SilentlyContinue |
    Where-Object { $_.State -ne 'Running' } | Unregister-ScheduledTask -Confirm:$false -ErrorAction SilentlyContinue

# Only one run at a time (a second dialog on top of the first would confuse the user)
$mutex = New-Object System.Threading.Mutex($false, 'Global\BitLockerPinSetup')
try { $gotMutex = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $gotMutex = $true }
if (-not $gotMutex) { Write-Output 'Another run is already in progress'; exit 0 }

$userName = (Get-CimInstance Win32_ComputerSystem).UserName
if (-not $userName) { Write-Output 'No interactive user logged on'; exit 0 }
$sid = (New-Object System.Security.Principal.NTAccount($userName)).Translate([System.Security.Principal.SecurityIdentifier])

# ---------- Pipe server restricted to the user + SYSTEM ----------
$pipeSec = New-Object System.IO.Pipes.PipeSecurity
$pipeSec.AddAccessRule((New-Object System.IO.Pipes.PipeAccessRule($sid, 'ReadWrite', 'Allow')))
$system = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-18')
$pipeSec.AddAccessRule((New-Object System.IO.Pipes.PipeAccessRule($system, 'FullControl', 'Allow')))
$server = New-Object System.IO.Pipes.NamedPipeServerStream(
    $pipeName, [System.IO.Pipes.PipeDirection]::InOut, 1,
    [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::Asynchronous,
    4096, 4096, $pipeSec)

try {
    # ---------- Work folder: SYSTEM/Administrators full control, logged-on user read & execute only ----------
    if (Test-Path $workDir) { Remove-Item -Path $workDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $workDir -Force | Out-Null
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)   # no inheritance from C:\ProgramData
    $inherit = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
    $noProp  = [System.Security.AccessControl.PropagationFlags]::None
    $admins  = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
    foreach ($r in @(
        @($system, 'FullControl'), @($admins, 'FullControl'), @($sid, 'ReadAndExecute'))) {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($r[0], $r[1], $inherit, $noProp, 'Allow')))
    }
    Set-Acl -Path $workDir -AclObject $acl
    Set-Content -Path $uiScript -Value $uiCode -Encoding UTF8   # UTF8 with BOM in Windows PowerShell 5.1

    # optional logo: put Logo.png (transparent PNG) next to this script in the package
    $logoArg = ''
    $logoSrc = Join-Path $PSScriptRoot 'Logo.png'
    if (Test-Path $logoSrc) {
        Copy-Item -Path $logoSrc -Destination (Join-Path $workDir 'Logo.png') -Force
        $logoArg = " -LogoPath `"$(Join-Path $workDir 'Logo.png')`""
    }

    # ---------- Launch the dialog in the user's session ----------
    $argList = "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$uiScript`" -PipeName $pipeName -MinLength $MinLength -AccentColor $AccentColor -TimeoutMinutes $TimeoutMinutes$logoArg"
    if ($enhanced) { $argList += ' -AllowEnhancedPin' }
    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argList
    $principal = New-ScheduledTaskPrincipal -UserId $userName -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Force | Out-Null
    Start-ScheduledTask -TaskName $taskName

    # ---------- Wait for the PIN ----------
    $wait = $server.WaitForConnectionAsync()
    if (-not $wait.Wait($TimeoutMinutes * 60 * 1000)) { Write-Output 'Timed out waiting for user'; exit 0 }

    $reader = New-Object System.IO.StreamReader($server)
    $writer = New-Object System.IO.StreamWriter($server)
    $writer.AutoFlush = $true
    function Stop-Dialog {
        Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like "*$pipeName*" } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }
    $readTask = $reader.ReadLineAsync()
    if (-not $readTask.Wait(($TimeoutMinutes + 1) * 60 * 1000)) {
        Stop-Dialog
        Write-Output 'Timed out waiting for user'; exit 0
    }
    $line = $readTask.Result

    if ($null -eq $line) { Write-Output 'Dialog closed unexpectedly without data (UI crashed?). See %TEMP%\BitLockerPinUI.log of the user.'; exit 1 }
    if ($line.StartsWith('UIERROR:')) { Write-Output "Dialog error: $($line.Substring(8))"; exit 1 }
    if ($line -eq 'TIMEOUT') { Write-Output 'User did not react within the time limit'; exit 0 }
    if ($line -eq 'CANCEL' -or $line -eq '') { Write-Output 'User postponed'; exit 0 }
    if (-not $line.StartsWith('PIN:')) { Write-Output 'Unexpected data'; exit 1 }

    $pin = $line.Substring(4)
    $valid = ($pin.Length -ge $MinLength -and $pin.Length -le 20)
    if ($valid) {
        if ($enhanced) { $valid = ($pin -match '^[\x20-\x7E]+$') }
        else           { $valid = ($pin -match '^\d+$') }
    }
    if ($valid -and (Test-SimplePin $pin)) { $valid = $false }
    if (-not $valid) { $writer.WriteLine('ERR'); Write-Output 'PIN failed validation'; exit 1 }

    # Build the SecureString char by char (ConvertTo-SecureString -AsPlainText can end up in PowerShell module logs)
    $securePin = New-Object System.Security.SecureString
    foreach ($c in $pin.ToCharArray()) { $securePin.AppendChar($c) }
    $securePin.MakeReadOnly()
    $pin = $null; $line = $null

    # ---------- Add and verify TPM+PIN BEFORE removing the TPM-only protector ----------
    Add-BitLockerKeyProtector -MountPoint $mp -TpmAndPinProtector -Pin $securePin -ErrorAction Stop | Out-Null
    $afterAdd = Get-BitLockerVolume -MountPoint $mp -ErrorAction Stop
    if (-not ($afterAdd.KeyProtector.KeyProtectorType -contains 'TpmPin')) {
        throw 'TPM+PIN protector was not found after adding it; existing protectors were preserved.'
    }
    foreach ($k in @($afterAdd.KeyProtector | Where-Object KeyProtectorType -eq 'Tpm')) {
        Remove-BitLockerKeyProtector -MountPoint $mp -KeyProtectorId $k.KeyProtectorId -ErrorAction Stop | Out-Null
    }

    # Changing protectors can leave protection suspended; resume and wait briefly for it to show On
    Resume-BitLocker -MountPoint $mp -ErrorAction SilentlyContinue | Out-Null
    for ($i = 0; $i -lt 10; $i++) {
        $after = Get-BitLockerVolume -MountPoint $mp -ErrorAction Stop
        if ($after.ProtectionStatus -eq 'On') { break }
        Start-Sleep -Seconds 1
    }
    $types = $after.KeyProtector.KeyProtectorType
    if (-not ($types -contains 'TpmPin') -or ($types -contains 'Tpm')) { throw "Unexpected protector state: $($types -join ', ')" }
    if ($after.ProtectionStatus -ne 'On') { throw "TPM+PIN was set, but BitLocker protection is not On (status: $($after.ProtectionStatus))" }
    $writer.WriteLine('OK')
    Write-Output "TPM+PIN protector set (min length $MinLength, enhanced PIN: $enhanced)"
    exit 0
}
catch {
    Write-Output "Error: $($_.Exception.Message)"
    exit 1
}
finally {
    $server.Dispose()
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -Path $workDir -Recurse -Force -ErrorAction SilentlyContinue   # includes the copied Logo.png
    try { $mutex.ReleaseMutex() } catch {}
}
