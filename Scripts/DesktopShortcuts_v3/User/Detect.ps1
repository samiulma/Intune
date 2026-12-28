# Intune custom detection script. Detected = exit 0 AND output to STDOUT.
$RequiredVersion = '1.6'    # Updated by Update-DetectionVersion.ps1
$CheckFiles      = $true    # $true: restore deleted shortcuts

$AppRoot  = Join-Path $env:LOCALAPPDATA 'DesktopShortcuts'
$Manifest = Join-Path $AppRoot 'manifest.json'

try {
    if (-not (Test-Path -LiteralPath $Manifest)) { exit 1 }
    $Data = Get-Content -LiteralPath $Manifest -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    if ([version]$Data.Version -lt [version]$RequiredVersion) { exit 1 }
    if ($CheckFiles) {
        $Desktop = [Environment]::GetFolderPath('Desktop')
        foreach ($Name in @($Data.Files)) {
            $Path = Join-Path $Desktop $Name
            $ExpectedHash = $Data.Hashes.PSObject.Properties[$Name].Value
            if (-not $ExpectedHash -or -not (Test-Path -LiteralPath $Path) -or
                (Get-FileHash -LiteralPath $Path).Hash -ne $ExpectedHash) { exit 1 }
        }
    }
    Write-Output "Detected version $($Data.Version)"
    exit 0
}
catch { exit 1 }
