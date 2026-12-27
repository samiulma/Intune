# Remove preinstalled Windows 11 apps with Intune

PowerShell scripts that remove preinstalled consumer apps from Windows 11 devices. Two options are included: a **Win32 app** (for Autopilot) and a **Remediations** pair (for recurring cleanup).

## Apps removed

| App | Package name |
|---|---|
| Solitaire & Casual Games | `Microsoft.MicrosoftSolitaireCollection` |
| Microsoft Teams (personal) / Chat | `MicrosoftTeams` |
| Xbox app | `Microsoft.GamingApp` |
| Xbox Console Companion | `Microsoft.XboxApp` |
| Xbox Game Bar | `Microsoft.XboxGamingOverlay` |
| Xbox components | `Microsoft.XboxGameOverlay`, `Microsoft.XboxSpeechToTextOverlay`, `Microsoft.Xbox.TCUI` |
| Xbox Live sign-in | `Microsoft.XboxIdentityProvider` |

The work or school Teams client (`MSTeams`) is **not** removed.

## Scripts

| File | Purpose |
|---|---|
| `Install.ps1` | Removes both provisioned packages (new user profiles) and installed packages (all users). Relaunches itself in 64-bit PowerShell if needed. |
| `Detection.ps1` | Custom detection rule for the Win32 app. Reports "installed" when none of the listed apps are present. |
| `Remediation-Detect.ps1` | Checks for the listed apps. Exit `0` = compliant, exit `1` = run remediation. |
| `Remediation-Remediate.ps1` | Removes the apps. Exit `1` if any removal fails. |

## Option 1: Win32 app

Intended for the device phase of the Autopilot Enrollment Status Page (ESP), running as SYSTEM.

- **Install command:** `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1`
- **Install behavior:** System
- **Detection rule:** custom script `Detection.ps1`
  - Run script as 32-bit process on 64-bit clients: **No**
  - Enforce script signature check: **No**

`Install.ps1` logs to `%ProgramData%\Microsoft\IntuneManagementExtension\Logs\Remove-PreinstalledApps.log`. It always exits `0`, so the detection script determines whether the removal succeeded.

## Option 2: Remediations

In Intune, go to **Devices > Scripts and remediations > Remediations**.

- Run this script using the logged-on credentials: **No**
- Run script in 64-bit PowerShell: **Yes**

**Licensing:** users need an eligible Windows license, such as Windows Enterprise E3/E5 (included in Microsoft 365 F3, E3 and E5) or Windows Education A3/A5.

## Maintenance

The app list is defined separately in all four scripts. When you change it, update every file.

## Disclaimer

Test on a pilot group before deploying to production.
