# BitLocker startup PIN for standard users (Intune)

PowerShell scripts for an Intune Win32 app that lets a standard user set a BitLocker startup PIN (TPM+PIN) without local admin rights.

## Contents

| File | Intune use | What it does |
|---|---|---|
| `Win32/Remediate-BitLockerPin.ps1` | Install command | Shows a PIN window to the signed-in user and replaces the TPM protector with a TPM+PIN protector. |
| `Win32/Remove-BitLockerPin.ps1` | Uninstall command | Removes the PIN and returns the device to TPM-only. |
| `Detect-BitLockerPin.ps1` | Detection rule | Detected when a TPM+PIN protector exists and no TPM-only protector remains. |
| `Requirement-BitLockerPin.ps1` | Requirement rule | Lets the app run only when the drive is encrypted and protected and a user is at an unlocked desktop. |
| `Logo.png` | Optional | Logo shown in the PIN window. |

## How it works

1. The install script runs as SYSTEM and opens a named pipe that only the signed-in user and SYSTEM can access.
2. A temporary scheduled task shows a WPF window in the user's session.
3. The PIN is sent over the pipe. It is never written to disk or logs.
4. SYSTEM validates the PIN, adds the TPM+PIN protector and then removes the TPM protector.
5. The temporary task and work folder are removed.

The window texts are in Finnish.

## Prerequisites

- Windows PowerShell 5.1, Windows Pro or higher, TPM
- OS drive encrypted with BitLocker, with a recovery password protector
- BitLocker policy that **allows** (does not require) a startup PIN with TPM

## Install script parameters

| Parameter | Default | Description |
|---|---|---|
| `-MinLength` | 6 | Minimum PIN length. If not given, the device policy value is used when set. |
| `-AllowEnhancedPin` | Off | Forces letters and special characters to be allowed. The device policy can also enable this. |
| `-TimeoutMinutes` | 10 | The window closes after this time. |
| `-AccentColor` | `#0F6CBD` | Header colour of the window. |
| `-PreviewDialog` | Off | Shows the window only, without changing BitLocker. |

Preview the window:

```powershell
powershell -STA -File .\Win32\Remediate-BitLockerPin.ps1 -PreviewDialog
```

## Packaging

Put the two `Win32` scripts and the optional `Logo.png` in one source folder, then use the [Microsoft Win32 Content Prep Tool](https://github.com/microsoft/microsoft-win32-content-prep-tool):

```
IntuneWinAppUtil.exe -c <folder> -s Remediate-BitLockerPin.ps1 -o <output> -q
```

## Intune settings

- **Install command:** `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Remediate-BitLockerPin.ps1"`
- **Uninstall command:** `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Remove-BitLockerPin.ps1"`
- **Install behavior:** System
- **Requirement script:** output type Integer, Equals `1`
- **Detection and requirement scripts:** not as a 32-bit process, no signature check, run as SYSTEM
- **Maximum run time:** longer than the window timeout (for example 20 minutes or more)

Do not add the app to the Enrollment Status Page required apps. An **Available** assignment (Company Portal) works most reliably. A **Required** assignment can fail if the user does not respond to the window.

## Logging

`%ProgramData%\Microsoft\IntuneManagementExtension\Logs\BitLockerPinSetup.log`

The PIN is never logged.

## Disclaimer

Provided as is. Test on pilot devices before wider deployment, and make sure recovery keys are backed up.
