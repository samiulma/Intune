$ErrorActionPreference = 'Stop'
$VersionFile = Join-Path $PSScriptRoot 'Source\version.txt'
$DetectionFile = Join-Path $PSScriptRoot 'Detect.ps1'
$Version = (Get-Content -LiteralPath $VersionFile -Raw).Trim()
try { $null = [version]$Version } catch { throw "Invalid version in $VersionFile : $Version" }
$Content = Get-Content -LiteralPath $DetectionFile -Raw
$Pattern = '(?m)^\$RequiredVersion\s*=\s*''[^'']*'''
if ([regex]::Matches($Content, $Pattern).Count -ne 1) { throw 'Expected exactly one $RequiredVersion assignment in Detect.ps1.' }
$Content = [regex]::Replace($Content, $Pattern, ('$RequiredVersion = ''{0}''' -f $Version), 1)
Set-Content -LiteralPath $DetectionFile -Value $Content -Encoding UTF8
Write-Output "Detection version set to $Version"
