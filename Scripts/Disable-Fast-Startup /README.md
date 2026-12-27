# Disable Windows Fast Startup (Intune Win32 app)

PowerShell scripts for disabling Windows Fast Startup with a Microsoft Intune Win32 app. All three use the same registry value:

- **Key:** `HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power`
- **Value:** `HiberbootEnabled` (DWORD): `0` = disabled, `1` = enabled

## Scripts

| Script | Purpose | Behavior |
|---|---|---|
| `Install-DisableFastStartup.ps1` | Install: disables Fast Startup | Creates the key if missing, sets the value to `0` and verifies it. Exits `0` on success, `1` on failure. |
| `Uninstall-EnableFastStartup.ps1` | Uninstall: enables Fast Startup | Creates the key if missing, sets the value to `1` and verifies it. Exits `0` on success, `1` on failure. |
| `Detect-FastStartupDisabled.ps1` | Detection rule | Writes to STDOUT only when the value is `0`. Always exits `0`. |

Intune treats the app as detected only when the detection script exits `0` **and** writes to STDOUT. A missing or unreadable value therefore counts as not detected.

## Intune configuration

**Install command**

```
%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-DisableFastStartup.ps1
```

**Uninstall command**

```
%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Uninstall-EnableFastStartup.ps1
```

- **Install behavior:** System
- **Detection rule:** custom script, `Detect-FastStartupDisabled.ps1`
- **Run script as 32-bit process on 64-bit clients:** No

## Notes

- Run the scripts as SYSTEM or an elevated administrator in 64-bit PowerShell.
- Uninstalling always sets Fast Startup to enabled. It does not restore the value the device had before installation.
