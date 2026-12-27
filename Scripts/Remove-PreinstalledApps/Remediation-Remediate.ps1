<#
.SYNOPSIS
    Remediations-pari, osa 2/2: korjaus. Ajetaan vain jos Remediation-Detect.ps1 palautti 1.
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

$errors = 0

foreach ($app in $AppsToRemove) {

    Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -eq $app } | ForEach-Object {
        try { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop | Out-Null }
        catch { $errors++; Write-Output "VIRHE (provisioitu) $app : $($_.Exception.Message)" }
    }

    Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction Stop }
        catch { $errors++; Write-Output "VIRHE (asennettu) $app : $($_.Exception.Message)" }
    }
}

if ($errors -gt 0) {
    Write-Output "Valmis, virheitä: $errors"
    exit 1
}

Write-Output 'Kohdesovellukset poistettu'
exit 0
