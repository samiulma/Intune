<#
  Intune Win32 app - REQUIREMENT script for the "Set BitLocker startup PIN" app.
  Requirement is met only when:
    1. the OS drive is fully encrypted and protection is on,
    2. an interactive user is logged on (so the PIN dialog can be shown),
    3. the screen is not locked and the desktop (explorer) is running,
    4. the session is not the Autopilot/OOBE "defaultuser0" session (ESP phase).

  Intune settings (Requirements > Add > Script):
    Script file:                       this file
    Run script as 32-bit process:      No
    Run this script using the signed-in credentials: No (SYSTEM)
    Enforce script signature check:    No
    Select output data type:           Integer
    Operator:                          Equals
    Value:                             1

  When the requirement is not met nothing is written to STDOUT, so the app is
  reported as "Not applicable" and is evaluated again at the next check-in.
#>
try {
    # 1. OS drive fully encrypted and protection on
    $vol = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
    if ($vol.VolumeStatus -ne 'FullyEncrypted' -or $vol.ProtectionStatus -ne 'On') { exit 0 }

    # 2. Interactive user logged on
    $user = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).UserName
    if (-not $user) { exit 0 }

    # 3. Session is not locked (LogonUI runs when the lock screen / sign-in screen is shown) and the desktop is up
    if (Get-Process -Name LogonUI -ErrorAction SilentlyContinue) { exit 0 }
    if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { exit 0 }

    # 4. Not the Autopilot/OOBE temporary user
    if ($user -like '*\defaultuser0') { exit 0 }

    Write-Output 1
    exit 0
}
catch {
    exit 0   # on errors the requirement is simply not met
}
