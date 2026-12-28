<#
    Deploys every .lnk and .url file in .\Shortcuts to the desktop.
    Custom icon: put .\Icons\<same name as shortcut>.ico in the package.
#>
$ErrorActionPreference = 'Stop'
$Scope = 'Public'

# Program Files is writable by admins only (64-bit path also from a 32-bit process)
$Base     = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
$AppRoot  = Join-Path $Base 'PublicDesktopShortcuts'
$Manifest = Join-Path $AppRoot 'manifest.json'
$IconDir  = Join-Path $AppRoot 'Icons'
$Staging  = Join-Path $AppRoot 'Staging'
New-Item -Path $AppRoot, $IconDir, $Staging -ItemType Directory -Force | Out-Null
Start-Transcript -Path (Join-Path $AppRoot 'install.log') -Append | Out-Null
$ExitCode = 0

try {
    $Desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
    if ([string]::IsNullOrWhiteSpace($Desktop)) { throw 'Desktop path not found.' }
    Write-Output "Desktop: $Desktop"

    $Version = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'version.txt') -Raw).Trim()
    $Files = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Shortcuts') -File |
        Where-Object { $_.Extension -in '.lnk', '.url' })
    if ($Files.Count -eq 0) { throw 'No shortcuts in package.' }

    # Read prior hashes so user edits are never removed during an update.
    $Old = $null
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

    $Shell = New-Object -ComObject WScript.Shell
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
