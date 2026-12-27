<#
    Uninstall.ps1
    Removes AutoAcceptSsoPermission, restoring the default SSO prompt behavior.
    Only the value is removed; the AAD key may hold other policies.
    Run as SYSTEM.
#>
$ErrorActionPreference = 'Stop'

$RegPath   = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AAD'
$ValueName = 'AutoAcceptSsoPermission'

$LogDir  = Join-Path $env:ProgramData 'Microsoft\IntuneManagementExtension\Logs'
$LogFile = Join-Path $LogDir 'SsoPrompt-Uninstall.log'

function Write-Log {
    param([string]$Message)
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $LogFile -Value $line -ErrorAction SilentlyContinue
    Write-Output $line
}

try {
    if (-not (Test-Path $LogDir)) { New-Item -Path $LogDir -ItemType Directory -Force | Out-Null }

    $props = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
    if ($null -ne $props -and $null -ne $props.$ValueName) {
        Remove-ItemProperty -Path $RegPath -Name $ValueName -Force
        Write-Log "OK: removed $ValueName"
    }
    else {
        Write-Log "OK: $ValueName not present"
    }
    exit 0
}
catch {
    Write-Log "FAILED: $($_.Exception.Message)"
    exit 1
}
