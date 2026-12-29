# RODECaster Lights Out - emergency restart (Windows).
#
# Use when the desk came up dark after boot: the service did not reactivate
# it, or a shutdown zeroed the knobs and nothing brought them back. Stops the
# service (so two daemons do not fight over the HID handle), runs the
# daemon's --brighten-once restore from the Windows state file, then
# restarts the service. Safe to run repeatedly.
#
# Run from a PowerShell window in the install directory (the folder holding
# rodecaster-lights-out.mjs), or point it at that folder:
#   .\tools\emergency-restart-windows.ps1
#   .\tools\emergency-restart-windows.ps1 -InstallDir 'C:\path\to\rodecaster-lights-out'
#
# Note: this restores what the WINDOWS state file saved. If you shut down
# Linux and boot Windows before the Windows side has ever saved its own
# state, the screen and buttons come back but the knobs stay at whatever
# they were zeroed to - turn them up by hand once, and the next Windows
# shutdown saves them for good. See the README's dual-boot note.

param(
    [string]$InstallDir = (Split-Path $PSScriptRoot -Parent)
)

$ErrorActionPreference = 'Stop'
$Script = Join-Path $InstallDir 'rodecaster-lights-out.mjs'
$StateDir = Join-Path $env:ProgramData 'rodecaster-lights-out'
$Service = 'RodeCasterLightsOut'

if (-not (Test-Path $Script)) {
    Write-Error "emergency-restart: daemon not found at $Script"
    exit 1
}

$node = Get-Command node.exe -ErrorAction SilentlyContinue
if (-not $node) {
    $candidate = Join-Path ${env:ProgramFiles} 'nodejs\node.exe'
    if (Test-Path $candidate) { $node = $candidate } else {
        Write-Error 'emergency-restart: node.exe not found - install Node.js LTS first'
        exit 1
    }
}

$wasRunning = $false
$svc = Get-Service -Name $Service -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -eq 'Running') {
    Write-Host "emergency-restart: stopping $Service"
    Stop-Service -Name $Service
    $wasRunning = $true
    Start-Sleep -Seconds 1
}

Write-Host 'emergency-restart: restoring from Windows state file'
$env:RODECASTER_STATE_DIR = $StateDir
& $node $Script --brighten-once
if ($LASTEXITCODE -ne 0) {
    Write-Host "emergency-restart: brighten-once failed (exit $LASTEXITCODE) - desk off/unplugged? state file missing?" -ForegroundColor Red
} else {
    Write-Host 'emergency-restart: desk brightened'
}

if ($wasRunning -and $svc) {
    Write-Host "emergency-restart: restarting $Service"
    Start-Service -Name $Service
}
