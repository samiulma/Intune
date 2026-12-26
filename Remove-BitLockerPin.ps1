<#
  Remove-BitLockerPin.ps1 - Intune Win32 app UNINSTALL script (runs as SYSTEM, no user interaction)
  Returns the OS drive to the TPM-only state: the TPM+PIN protector is replaced with a TPM protector,
  so the device boots without asking for the startup PIN. No reboot is required; the drive is not
  locked while Windows is running. The old PIN is not needed.

  Uninstall command: powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Remove-BitLockerPin.ps1"
  Package this file in the same .intunewin as the install scripts.

  Note: a recovery password protector must exist, otherwise the script aborts (nothing is changed).
#>
$ErrorActionPreference = 'Stop'

# The Intune agent may start us as a 32-bit process; BitLocker cmdlets need 64-bit PowerShell
if (-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
    $ps64 = Join-Path $env:windir 'sysnative\WindowsPowerShell\v1.0\powershell.exe'
    & $ps64 -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    exit $LASTEXITCODE
}

try {
    $mp  = $env:SystemDrive
    $vol = Get-BitLockerVolume -MountPoint $mp

    if ($vol.VolumeStatus -eq 'FullyDecrypted') { Write-Output 'OS drive not encrypted - nothing to do'; exit 0 }

    $pinProtectors = @($vol.KeyProtector | Where-Object KeyProtectorType -eq 'TpmPin')
    if ($pinProtectors.Count -eq 0) { Write-Output 'No TPM+PIN protector - nothing to do'; exit 0 }

    # Safety: never leave the drive without a recovery path
    if (-not ($vol.KeyProtector.KeyProtectorType -contains 'RecoveryPassword')) {
        Write-Output 'No recovery password protector - aborting'; exit 1
    }

    # 1. Add the TPM protector first (so the drive always has a TPM-based protector)
    $hasTpm = [bool]($vol.KeyProtector.KeyProtectorType -contains 'Tpm')
    if (-not $hasTpm) {
        try { Add-BitLockerKeyProtector -MountPoint $mp -TpmProtector -ErrorAction Stop | Out-Null; $hasTpm = $true }
        catch { Write-Output "Could not add TPM protector while PIN exists: $($_.Exception.Message)" }
    }

    # 2. Remove the PIN protector(s)
    foreach ($k in $pinProtectors) {
        Remove-BitLockerKeyProtector -MountPoint $mp -KeyProtectorId $k.KeyProtectorId | Out-Null
    }

    # 3. If the TPM protector could not be added before, add it now
    if (-not $hasTpm) {
        Add-BitLockerKeyProtector -MountPoint $mp -TpmProtector -ErrorAction Stop | Out-Null
    }

    # 4. Resume protection and verify (it may take a moment to show On)
    Resume-BitLocker -MountPoint $mp -ErrorAction SilentlyContinue | Out-Null
    for ($i = 0; $i -lt 10; $i++) {
        $after = Get-BitLockerVolume -MountPoint $mp
        if ($after.ProtectionStatus -eq 'On') { break }
        Start-Sleep -Seconds 1
    }
    $types = $after.KeyProtector.KeyProtectorType
    if (($types -contains 'Tpm') -and -not ($types -contains 'TpmPin') -and $after.ProtectionStatus -eq 'On') {
        Write-Output "PIN removed. Protectors: $($types -join ', '); protection: $($after.ProtectionStatus)"
        exit 0
    }
    Write-Output "Unexpected state. Protectors: $($types -join ', '); protection: $($after.ProtectionStatus)"
    exit 1
}
catch {
    Write-Output "Error: $($_.Exception.Message)"
    exit 1
}
