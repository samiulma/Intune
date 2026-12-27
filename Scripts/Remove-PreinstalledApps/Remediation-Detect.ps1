<#
.SYNOPSIS
    Remediations (Proactive remediations) -pari, osa 1/2: tunnistus.
    Exit 0 = kunnossa (ei kohdesovelluksia), exit 1 = poikkeama -> ajetaan Remediation-Remediate.ps1.

    Intune: Devices > Scripts and remediations > Remediations
      Run this script using the logged-on credentials : No
      Run script in 64-bit PowerShell                 : Yes
    Vaatii lisenssin (esim. Windows Enterprise E3/E5 tai Microsoft 365 Business Premium).
#>

$AppsToRemove = @(
    'Microsoft.MicrosoftSolitaireCollection'
    'MicrosoftTeams'
    'Microsoft.GamingApp'
    'Microsoft.XboxApp'
    'Microsoft.XboxGamingOverlay'
    'Microsoft.XboxGameOverlay'
    'Microsoft.XboxSpeechToTextOverlay'
    'Microsoft.Xbox.TCUI'
    'Microsoft.XboxIdentityProvider'
)

$found = @()
$provisioned = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue
$installed   = Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue

foreach ($app in $AppsToRemove) {
    if ($provisioned | Where-Object { $_.DisplayName -eq $app }) { $found += "provisioned:$app" }
    if ($installed   | Where-Object { $_.Name        -eq $app }) { $found += "installed:$app" }
}

if ($found.Count -gt 0) {
    Write-Output ('Poikkeama: ' + ($found -join ', '))   # näkyy Intunen raportissa
    exit 1
}

Write-Output 'OK: kohdesovelluksia ei löydy'
exit 0
