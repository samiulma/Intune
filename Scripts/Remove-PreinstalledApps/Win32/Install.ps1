<#
.SYNOPSIS
    Win32-paketin asennusskripti: poistaa esiasennetut Windows 11 -sovellukset.
    Tarkoitettu ajettavaksi Autopilotin ESP-vaiheessa (device phase, SYSTEM).

    Install command:
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1
#>

# --- Varmistetaan 64-bittinen PowerShell (IME käynnistää helposti 32-bittisen) ---
if ($env:PROCESSOR_ARCHITEW6432) {
    $sysnative = "$env:windir\SysNative\WindowsPowerShell\v1.0\powershell.exe"
    & $sysnative -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    exit $LASTEXITCODE
}

$ErrorActionPreference = 'Continue'

# --- Poistettavat sovellukset (pidä synkassa Detection.ps1:n kanssa) ---
$AppsToRemove = @(
    'Microsoft.MicrosoftSolitaireCollection'   # Solitaire & Casual Games
    'MicrosoftTeams'                           # Teams (personal) / Chat. EI 'MSTeams'
    'Microsoft.GamingApp'                      # Xbox-sovellus
    'Microsoft.XboxApp'                        # Xbox Console Companion
    'Microsoft.XboxGamingOverlay'              # Xbox Game Bar
    'Microsoft.XboxGameOverlay'
    'Microsoft.XboxSpeechToTextOverlay'
    'Microsoft.Xbox.TCUI'
    'Microsoft.XboxIdentityProvider'           # Xbox Live -kirjautuminen
)

# --- Lokitus (Intunen oma lokikansio, kerääntyy diagnostiikkaan) ---
$LogDir  = Join-Path $env:ProgramData 'Microsoft\IntuneManagementExtension\Logs'
$LogFile = Join-Path $LogDir 'Remove-PreinstalledApps.log'
if (-not (Test-Path $LogDir)) { New-Item -Path $LogDir -ItemType Directory -Force | Out-Null }

function Write-Log {
    param([string]$Message)
    Add-Content -Path $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message)
}

Write-Log "=== Install alkaa (käyttäjä: $env:USERNAME) ==="

foreach ($app in $AppsToRemove) {

    # 1) Provisioitu paketti ensin: estää sovelluksen tulon uusille profiileille
    Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -eq $app } | ForEach-Object {
        try {
            Write-Log "Poistetaan provisioitu: $($_.PackageName)"
            Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop | Out-Null
        }
        catch { Write-Log "VIRHE (provisioitu) $app : $($_.Exception.Message)" }
    }

    # 2) Asennetut paketit kaikilta käyttäjiltä
    Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            Write-Log "Poistetaan asennettu: $($_.PackageFullName)"
            Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction Stop
        }
        catch { Write-Log "VIRHE (asennettu) $app : $($_.Exception.Message)" }
    }
}

Write-Log "=== Install valmis ==="
exit 0
