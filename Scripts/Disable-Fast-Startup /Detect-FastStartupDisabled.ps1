# Intune Win32 custom detection script.
# The app is detected only when Fast Startup is disabled.

$registryPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$valueName = 'HiberbootEnabled'

try {
    $value = (Get-ItemProperty -LiteralPath $registryPath -Name $valueName -ErrorAction Stop).$valueName
    if ($value -eq 0) {
        Write-Output 'Fast Startup is disabled.'
    }
}
catch {
    # Missing key/value or an unreadable value means the desired state is not detected.
}

# Intune custom detection requires exit code 0 and non-empty STDOUT for a match.
exit 0
