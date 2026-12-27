<#
.SYNOPSIS
    Win32-sovelluksen custom detection script.
    "Asennettu" = yksikään kohdesovelluksista ei ole läsnä (ei provisioituna eikä asennettuna).

    Intune-säännön asetukset:
      Run script as 32-bit process on 64-bit clients : No
      Enforce script signature check and run silently : No
    Detected-ehto Intunelle: exit code 0 JA jotain STDOUT:iin.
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

if ($found.Count -eq 0) {
    Write-Output 'Kohdesovelluksia ei löydy - detected'
    exit 0
}

# Ei tulostetta STDOUT:iin = ei havaittu -> Intune ajaa Installin
Write-Host ('Löytyi: ' + ($found -join ', '))   # Host-kanava ei lasketa STDOUT-tunnistukseksi
exit 1
