<#
    Deploys every .lnk and .url file in .\Shortcuts to the desktop.
    Custom icon: put .\Icons\<same name as shortcut>.ico in the package.
#>
$ErrorActionPreference = 'Stop'
$Scope = 'User'

$AppRoot  = Join-Path $env:LOCALAPPDATA 'DesktopShortcuts'
$Manifest = Join-Path $AppRoot 'manifest.json'
$IconDir  = Join-Path $AppRoot 'Icons'
$Staging  = Join-Path $AppRoot 'Staging'
New-Item -Path $AppRoot, $IconDir, $Staging -ItemType Directory -Force | Out-Null
Start-Transcript -Path (Join-Path $AppRoot 'install.log') -Append | Out-Null
$ExitCode = 0

try {
    if ([Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) {
        throw 'Running as SYSTEM. Set the app install behavior to User.'
    }

    # If policy silently moves known folders to OneDrive, wait until the desktop has moved
    $Policy = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\OneDrive' -ErrorAction SilentlyContinue
    if ($Policy.KFMSilentOptIn -and $Policy.KFMSilentOptInDesktop -ne 0) {
        $Desktop  = [Environment]::GetFolderPath('Desktop')
        $Accounts = Get-ChildItem 'HKCU:\Software\Microsoft\OneDrive\Accounts' -ErrorAction SilentlyContinue
        $OneDriveFolders = @($Accounts | ForEach-Object {
            (Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue).UserFolder
        } | Where-Object { $_ })
        $Moved = @($OneDriveFolders | Where-Object {
            $Desktop.StartsWith("$($_.TrimEnd('\'))\", [StringComparison]::OrdinalIgnoreCase)
        }).Count -gt 0
        $WaitFile = Join-Path $AppRoot 'waiting.txt'
        if (-not $Moved) {
            if (-not (Test-Path -LiteralPath $WaitFile)) { Set-Content -LiteralPath $WaitFile -Value (Get-Date).ToString('o') }
            $Since = [datetime]::Parse((Get-Content -LiteralPath $WaitFile -Raw).Trim())
            # Give up after 24 h and use the current desktop, so a failed redirection does not block forever
            if (((Get-Date) - $Since).TotalHours -lt 24) {
                Write-Output 'Desktop not yet redirected to OneDrive, asking Intune to retry.'
                exit 1618
            }
        }
    }
    $Desktop = [Environment]::GetFolderPath('Desktop')
    if ([string]::IsNullOrWhiteSpace($Desktop)) { throw 'Desktop path not found.' }
    Write-Output "Desktop: $Desktop"

    $Version = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'version.txt') -Raw).Trim()
    $Files = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Shortcuts') -File |
        Where-Object { $_.Extension -in '.lnk', '.url' })

    # Generate the Store app shortcut on the Windows device from its AUMID config.
    $AppShortcutConfig = Join-Path (Join-Path $PSScriptRoot 'Shortcuts') 'Company Portal.appshortcut.json'
    if (Test-Path -LiteralPath $AppShortcutConfig) {
        $Config = Get-Content -LiteralPath $AppShortcutConfig -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $Config.FileName -or -not $Config.AUMID) { throw 'Company Portal shortcut config needs FileName and AUMID.' }
        $GeneratedDir = Join-Path $Staging 'Generated'
        New-Item -Path $GeneratedDir -ItemType Directory -Force | Out-Null
        $AUMID = $Config.AUMID
        $InstalledApp = Get-StartApps -ErrorAction SilentlyContinue |
            Where-Object { $_.AppID -match '^Microsoft\.CompanyPortal_.*!App$' } |
            Select-Object -First 1
        $ShortcutName = $Config.FileName
        if ($InstalledApp) {
            if ($InstalledApp.AppID) { $AUMID = $InstalledApp.AppID }
            if ($InstalledApp.Name) {
                $LocalizedName = [regex]::Replace($InstalledApp.Name, '[<>:"/\\|?*\x00-\x1F]', '_').Trim()
                if ($LocalizedName) { $ShortcutName = "$LocalizedName.lnk" }
            }
        }
        $GeneratedLink = Join-Path $GeneratedDir $ShortcutName

        # Extract the installed app's own logo to a stable per-user ICO path.
        $CompanyPortalIcon = Join-Path $IconDir "Company Portal-$Version.ico"
        try {
            $PackageFamily = ($AUMID -split '!')[0]
            $AppId = ($AUMID -split '!')[1]
            $AppPackage = Get-AppxPackage | Where-Object { $_.PackageFamilyName -eq $PackageFamily } | Select-Object -First 1
            if ($AppPackage) {
                [xml]$PackageManifest = Get-AppxPackageManifest -Package $AppPackage
                $AppNode = $PackageManifest.SelectSingleNode("//*[local-name()='Application' and @Id='$AppId']")
                $VisualElements = $AppNode.SelectSingleNode("./*[local-name()='VisualElements']")
                # Prefer the compact app-list icon; the larger tile logo can contain excessive padding.
                $LogoNames = @(
                    $VisualElements.GetAttribute('Square44x44Logo'),
                    $VisualElements.GetAttribute('Logo'),
                    $VisualElements.GetAttribute('Square150x150Logo')
                ) | Where-Object { $_ }
                $LogoPath = $null
                foreach ($LogoName in $LogoNames) {
                    $LogoBase = [IO.Path]::GetFileNameWithoutExtension($LogoName)
                    $Candidates = @(Get-ChildItem -LiteralPath $AppPackage.InstallLocation -Filter "$LogoBase*.png" -File -Recurse -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -notmatch '(?i)unplated|targetsize|contrast' } |
                        Sort-Object -Descending -Property @{ Expression = {
                            $Scale = 100
                            if ($_.Name -match '\.scale-(\d+)') { $Scale = [int]$Matches[1] }
                            $Scale
                        } })
                    if ($Candidates.Count -gt 0) {
                        $LogoPath = $Candidates[0].FullName
                        break
                    }
                }
                if ($LogoPath -and (Test-Path -LiteralPath $LogoPath)) {
                    # Wrap the original PNG in an ICO container, preserving its exact colors and alpha.
                    $PngBytes = [IO.File]::ReadAllBytes($LogoPath)
                    if ($PngBytes.Length -lt 24 -or $PngBytes[0] -ne 0x89 -or $PngBytes[1] -ne 0x50) {
                        throw "Company Portal logo is not a valid PNG: $LogoPath"
                    }
                    $Width = [BitConverter]::ToUInt32($PngBytes, 16)
                    $Height = [BitConverter]::ToUInt32($PngBytes, 20)
                    $IconWidth = if ($Width -ge 256) { 0 } else { [byte]$Width }
                    $IconHeight = if ($Height -ge 256) { 0 } else { [byte]$Height }
                    $Header = New-Object byte[] 22
                    $Header[2] = 1      # ICO image type
                    $Header[4] = 1      # One image
                    $Header[6] = $IconWidth
                    $Header[7] = $IconHeight
                    $Header[10] = 1     # One color plane
                    $Header[12] = 32    # 32-bit color
                    [Array]::Copy([BitConverter]::GetBytes([uint32]$PngBytes.Length), 0, $Header, 14, 4)
                    [Array]::Copy([BitConverter]::GetBytes([uint32]22), 0, $Header, 18, 4)
                    $IconStream = [IO.File]::Open($CompanyPortalIcon, [IO.FileMode]::Create, [IO.FileAccess]::Write)
                    try {
                        $IconStream.Write($Header, 0, $Header.Length)
                        $IconStream.Write($PngBytes, 0, $PngBytes.Length)
                    }
                    finally { $IconStream.Dispose() }
                }
            }
        }
        catch { Write-Output "Could not extract Company Portal icon: $($_.Exception.Message)" }

        $Shell = New-Object -ComObject WScript.Shell
        $Link = $Shell.CreateShortcut($GeneratedLink)
        $Link.TargetPath = Join-Path $env:SystemRoot 'explorer.exe'
        $Link.Arguments = "shell:AppsFolder\$AUMID"
        $Link.Description = 'Microsoft Company Portal'
        if (Test-Path -LiteralPath $CompanyPortalIcon) { $Link.IconLocation = "$CompanyPortalIcon,0" }
        $Link.Save()
        $Files += Get-Item -LiteralPath $GeneratedLink
    }
    if ($Files.Count -eq 0) { throw 'No shortcuts in package.' }

    # Read prior hashes so user edits are never removed during an update.
    if (Test-Path -LiteralPath $Manifest) {
        $Old = Get-Content -LiteralPath $Manifest -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($Name in @($Old.Files)) {
            if ($Name -and $Files.Name -notcontains $Name) {
                $Path = Join-Path $Desktop ([IO.Path]::GetFileName($Name))
                $OldHash = $Old.Hashes.PSObject.Properties[$Name].Value
                if ($OldHash -and (Test-Path -LiteralPath $Path) -and
                    (Get-FileHash -LiteralPath $Path).Hash -eq $OldHash) {
                    Remove-Item -LiteralPath $Path -Force
                }
            }
        }
    }

    if (-not $Shell) { $Shell = New-Object -ComObject WScript.Shell }
    foreach ($File in $Files) {
        $Staged = Join-Path $Staging $File.Name
        Copy-Item -LiteralPath $File.FullName -Destination $Staged -Force

        # Apply icon with a matching name, if the package has one
        $Icon = Join-Path $PSScriptRoot "Icons\$($File.BaseName).ico"
        if (Test-Path -LiteralPath $Icon) {
            $IconPath = Join-Path $IconDir "$($File.BaseName).ico"
            Copy-Item -LiteralPath $Icon -Destination $IconPath -Force

            if ($File.Extension -eq '.lnk') {
                $Link = $Shell.CreateShortcut($Staged)
                $Link.IconLocation = "$IconPath,0"
                $Link.Save()
            }
            else {
                $Text = Get-Content -LiteralPath $Staged -Raw -Encoding Default
                if ($Text -notmatch '(?im)^\[InternetShortcut\]\s*$') { throw "Invalid URL shortcut: $($File.Name)" }
                $Text = [regex]::Replace($Text, '(?im)^Icon(File|Index)=.*(?:\r?\n)?', '')
                $Text = [regex]::Replace($Text, '(?im)^\[InternetShortcut\]\s*$', "[InternetShortcut]`r`nIconFile=$IconPath`r`nIconIndex=0", 1)
                [IO.File]::WriteAllText($Staged, $Text, [Text.Encoding]::Default)
            }
        }

        $Target = Join-Path $Desktop $File.Name
        if ((Test-Path -LiteralPath $Target) -and
            (Get-FileHash -LiteralPath $Target).Hash -eq (Get-FileHash -LiteralPath $Staged).Hash) {
            Write-Output "Unchanged: $($File.Name)"
            continue
        }
        Copy-Item -LiteralPath $Staged -Destination $Target -Force
        Write-Output "Copied: $($File.Name)"
    }

    $Hashes = @{}
    foreach ($File in $Files) {
        $Hashes[$File.Name] = (Get-FileHash -LiteralPath (Join-Path $Desktop $File.Name)).Hash
    }
    @{ Version = $Version; Files = @($Files.Name); Hashes = $Hashes } |
        ConvertTo-Json | Set-Content -LiteralPath $Manifest -Encoding UTF8
    Remove-Item -LiteralPath $Staging -Recurse -Force
}
catch {
    Write-Output "ERROR: $($_.Exception.Message)"
    $ExitCode = 1
}
finally {
    if (Test-Path -LiteralPath $Staging) { Remove-Item -LiteralPath $Staging -Recurse -Force -ErrorAction SilentlyContinue }
    Stop-Transcript | Out-Null
}
exit $ExitCode
