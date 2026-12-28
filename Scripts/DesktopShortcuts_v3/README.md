# Desktop shortcuts as Intune Win32 apps

- `User\`: the signed-in user's desktop (OneDrive aware)
- `Public\`: C:\Users\Public\Desktop, visible to all users of the device

## Package (run inside User\ or Public\)
    .\Update-DetectionVersion.ps1
    IntuneWinAppUtil.exe -c .\Source -s Install.ps1 -o .\Output

## Intune settings
- Install: `%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File .\Install.ps1`
- Uninstall: `%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File .\Uninstall.ps1`
- Install behavior: **User** for User\, **System** for Public\
- Detection: custom script `Detect.ps1`, not as 32-bit
- Return codes: keep the default `1618 = Retry`

## Updating
Add or remove files in `Source\Shortcuts`, update `Source\version.txt`, run `Update-DetectionVersion.ps1` in that package folder, then repackage. The helper copies the version into `Detect.ps1` so it does not need to be updated by hand.

Detection checks both that each deployed shortcut exists and that its content matches the manifest. The installer stores SHA-256 hashes in the manifest. Update and uninstall remove old shortcuts only when their content still matches the recorded hash; modified or legacy shortcuts without a recorded hash are left in place.

## Icons
Put `Source\Icons\<shortcut name>.ico` next to `Source\Shortcuts\<shortcut name>.lnk|.url`.
The script copies the icon to the device and points the shortcut to it.

## OneDrive and Autopilot (User\ only)
With silent Known Folder Move configured, the install returns 1618 until the desktop is redirected.
After 24 hours it installs to the current desktop.

## Logs
`install.log` in `%LOCALAPPDATA%\\DesktopShortcuts` or `%ProgramFiles%\\PublicDesktopShortcuts`.

The included `Esimerkki.url` opens the Intune admin portal and can be replaced with your own `.lnk` or `.url` files.

The `User\` package creates the Company Portal shortcut on the Windows device from `Source\Shortcuts\Company Portal.appshortcut.json`. Its filename follows the installed app display name (for example, `Yritysportaali.lnk` in Finnish Windows). This uses the Company Portal app AUMID and extracts the app logo into `%LOCALAPPDATA%\DesktopShortcuts\Icons\Company Portal-<version>.ico` when the app is installed before this shortcut package runs. It prefers the highest-resolution scaled version of the compact app-list icon and preserves the source PNG colors and transparency when creating the ICO. If Company Portal is not installed yet, Windows uses the default icon until the package is reinstalled after Company Portal. No icon file is required in the package.
