$ErrorActionPreference = 'Stop'

# Program Files is writable by admins only (64-bit path also from a 32-bit process)
$Base     = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
$AppRoot  = Join-Path $Base 'PublicDesktopShortcuts'
$Manifest = Join-Path $AppRoot 'manifest.json'

try {
    if (Test-Path -LiteralPath $Manifest) {
        $Desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
        if ([string]::IsNullOrWhiteSpace($Desktop)) { throw 'Desktop path not found.' }
        $Data = Get-Content -LiteralPath $Manifest -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($Name in @($Data.Files)) {
            if (-not $Name) { continue }
            $Path = Join-Path $Desktop ([IO.Path]::GetFileName($Name))
            $ExpectedHash = $Data.Hashes.PSObject.Properties[$Name].Value
            if ($ExpectedHash -and (Test-Path -LiteralPath $Path) -and
                (Get-FileHash -LiteralPath $Path).Hash -eq $ExpectedHash) {
                Remove-Item -LiteralPath $Path -Force
            }
        }
    }
    if (Test-Path -LiteralPath $AppRoot) { Remove-Item -LiteralPath $AppRoot -Recurse -Force }
    exit 0
}
catch {
    Write-Output "ERROR: $($_.Exception.Message)"
    exit 1
}
