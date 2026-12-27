# Disables Windows Fast Startup for the computer.
# Run as SYSTEM or an elevated administrator in 64-bit PowerShell.

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$registryPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$valueName = 'HiberbootEnabled'

try {
    if (-not (Test-Path -LiteralPath $registryPath)) {
        New-Item -Path $registryPath -Force | Out-Null
    }

    New-ItemProperty -LiteralPath $registryPath -Name $valueName -PropertyType DWord -Value 0 -Force | Out-Null

    $actualValue = (Get-ItemProperty -LiteralPath $registryPath -Name $valueName).$valueName
    if ($actualValue -ne 0) {
        throw "Fast Startup could not be disabled. Current value: $actualValue"
    }

    Write-Output 'Fast Startup disabled (HiberbootEnabled=0).'
    exit 0
}
catch {
    Write-Error $_
    exit 1
}
