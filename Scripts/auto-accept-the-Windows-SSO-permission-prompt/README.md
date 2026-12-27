# Auto-accept the Windows SSO prompt (Intune Win32 app)

PowerShell scripts for an Intune Win32 app that automatically accepts the Windows "Continue to sign in" SSO permission prompt on managed devices.

## Registry setting

| Item  | Value                                            |
|-------|--------------------------------------------------|
| Key   | `HKLM\SOFTWARE\Policies\Microsoft\Windows\AAD`   |
| Name  | `AutoAcceptSsoPermission`                        |
| Type  | `DWORD`                                          |
| Data  | `1`                                              |

## Scripts

| Script          | Description |
|-----------------|-------------|
| `Install.ps1`   | Creates the key if missing, sets the value, verifies it and logs the OS build. |
| `Uninstall.ps1` | Removes only this value, restoring the default prompt behavior. The key is left in place. |
| `Detect.ps1`    | Reports the app as detected when the value is `1` (exit code 0 with output). Otherwise exits 1. |

Logs are written to `%ProgramData%\Microsoft\IntuneManagementExtension\Logs\` as `SsoPrompt-Install.log` and `SsoPrompt-Uninstall.log`.

## Requirements

- Windows 11 24H2 or 25H2 with KB5101650 (July 2026) or later
- Organization-managed device with a Microsoft Entra work or school account

## Intune configuration

| Setting           | Value |
|-------------------|-------|
| Install command   | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1` |
| Uninstall command | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Uninstall.ps1` |
| Install behavior  | System |
| Minimum OS        | Windows 11 24H2 |
| Detection         | Custom script: `Detect.ps1` |

## Credits

Based on [Auto-Accepting the "Continue to sign in" SSO Prompt with Intune](https://sastu-insights.com/posts/Auto-Accepting-the-Continue-to-Sign-in-SSO-Prompt-with-Intune/) by Sastu Insights.
