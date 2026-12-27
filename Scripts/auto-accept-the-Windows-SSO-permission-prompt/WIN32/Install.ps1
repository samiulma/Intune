<#
    Install.ps1
    Sets AutoAcceptSsoPermission = 1 (auto-accept the Windows SSO permission prompt).
    Run as SYSTEM.
#>
$ErrorActionPreference = 'Stop'

$RegPath   = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AAD'
$ValueName = 'AutoAcceptSsoPermission'
$Value     = 1

$LogDir  = Join-Path $env:ProgramData 'Microsoft\IntuneManagementExtension\Logs'
$LogFile = Join-Path $LogDir 'SsoPrompt-Install.log'

function Write-Log {
    param([string]$Message)
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $LogFile -Value $line -ErrorAction SilentlyContinue
    Write-Output $line
}

try {
    if (-not (Test-Path $LogDir)) { New-Item -Path $LogDir -ItemType Directory -Force | Out-Null }

    $build = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    Write-Log "OS build $($build.CurrentBuild).$($build.UBR)"

    # -Force on an existing key would wipe its values, so create only if missing
    if (-not (Test-Path $RegPath)) {
        New-Item -Path $RegPath -Force | Out-Null
        Write-Log "Created $RegPath"
    }

    New-ItemProperty -Path $RegPath -Name $ValueName -Value $Value -PropertyType DWord -Force | Out-Null

    $current = (Get-ItemProperty -Path $RegPath -Name $ValueName).$ValueName
    if ($current -ne $Value) { throw "Verification failed, value is '$current'" }

    Write-Log "OK: $ValueName = $current"
    exit 0
}
catch {
    Write-Log "FAILED: $($_.Exception.Message)"
    exit 1
}
