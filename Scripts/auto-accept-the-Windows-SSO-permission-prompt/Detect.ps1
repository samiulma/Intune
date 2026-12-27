<#
    Detect.ps1
    Intune custom detection: detected = exit code 0 AND output on STDOUT.
#>
$RegPath   = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AAD'
$ValueName = 'AutoAcceptSsoPermission'
$Expected  = 1

$current = (Get-ItemProperty -Path $RegPath -Name $ValueName -ErrorAction SilentlyContinue).$ValueName

if ($current -eq $Expected) {
    Write-Output "Detected: $ValueName = $current"
    exit 0
}

exit 1
