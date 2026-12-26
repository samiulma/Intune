<#
  BitLocker TPM+PIN detection script - works as
    (a) Intune Win32 app custom detection rule, or
    (b) Intune Remediations detection script.
  Run as SYSTEM, 64-bit PowerShell.

  Set $Win32Detection below:
    $true  = Win32 app detection rule
             Detected (= installed)  : exit 0 AND something written to STDOUT
             Not detected            : exit 1, nothing written to STDOUT
    $false = Remediations detection
             Compliant               : exit 0
             Non-compliant           : exit 1 (triggers the remediation script)
#>
$Win32Detection = $true

try {
    $vol = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop

    # OS drive not encrypted yet
    if ($vol.VolumeStatus -eq 'FullyDecrypted') {
        if ($Win32Detection) { exit 1 }                  # not detected, no output
        Write-Output 'OS drive is not encrypted yet'; exit 0   # nothing to remediate yet
    }

    # Compliant only when TPM+PIN exists AND no TPM-only protector remains (TPM-only would unlock without the PIN)
    $types = $vol.KeyProtector.KeyProtectorType
    if (($types -contains 'TpmPin') -and -not ($types -contains 'Tpm')) {
        Write-Output 'Compliant: TPM+PIN protector present'
        exit 0
    }

    # TPM+PIN protector missing
    if (-not $Win32Detection) { Write-Output 'Non-compliant: no TPM+PIN protector' }
    exit 1
}
catch {
    if ($Win32Detection) { exit 1 }                      # not detected, no output
    Write-Output "Detection error: $($_.Exception.Message)"
    exit 0                                               # do not trigger remediation on errors
}
