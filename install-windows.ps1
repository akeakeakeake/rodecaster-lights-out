# RODECaster Lights Out - Windows installer
# STATUS: best-effort. Installs the login-brighten half properly; the
# shutdown-darken half is NOT possible without a Windows service (see notes
# printed at the end and the README's Windows section).
#
# Usage (PowerShell 5.1+):
#   Review first, then:  powershell -ExecutionPolicy Bypass -File install-windows.ps1
#   Or one-liner:        irm https://github.com/akeakeakeake/rodecaster-lights-out/releases/latest/download/install-windows.ps1 | iex
#
# Safe to re-run: updates an existing install and refreshes the task.
# No admin rights required (current-user scheduled task).

$ErrorActionPreference = 'Stop'

$Repo       = 'akeakeakeake/rodecaster-lights-out'
$Branch     = if ($env:RLTS_BRANCH) { $env:RLTS_BRANCH } else { 'main' }
$InstallDir = Join-Path $env:USERPROFILE '.local\share\rodecaster-lights-out'
$TaskName   = 'RODECaster Lights Out'
$Daemon     = Join-Path $InstallDir 'rodecaster-lights-out.mjs'

function Log($m)  { Write-Host "==> $m" -ForegroundColor Cyan }
function Fail($m) { Write-Host "xx $m" -ForegroundColor Red; exit 1 }

# ---------------------------------------------------------------- sanity checks
$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) { Fail 'node not found - install Node.js LTS (>= 20): winget install OpenJS.NodeJS.LTS' }
$major = [int]((& node -p 'process.versions.node') -split '\.')[0]
if ($major -lt 20) { Fail "Node.js >= 20 required (found $(& node -v))" }
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { Fail 'npm not found - reinstall Node.js with npm included' }

# ---------------------------------------------------------------- fetch source
function Fetch-Source {
    if (Get-Command git -ErrorAction SilentlyContinue) {
        Log "cloning https://github.com/$Repo"
        git clone --depth 1 --branch $Branch "https://github.com/$Repo" $InstallDir
        if ($LASTEXITCODE -ne 0) { Fail "git clone failed (exit $LASTEXITCODE)" }
    } else {
        Log 'downloading source zip (git not found)'
        $zip = Join-Path $env:TEMP 'rodecaster-lights-out.zip'
        Invoke-WebRequest -UseBasicParsing -Uri "https://codeload.github.com/$Repo/zip/refs/heads/$Branch" -OutFile $zip
        $tmp = Join-Path $env:TEMP ("rlt-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        Expand-Archive -Path $zip -DestinationPath $tmp
        $root = Get-ChildItem $tmp | Select-Object -First 1
        Move-Item -Path $root.FullName -Destination $InstallDir
        Remove-Item $tmp, $zip -Force -ErrorAction SilentlyContinue
    }
}

if (Test-Path (Join-Path $InstallDir '.git')) {
    Log "updating existing install in $InstallDir"
    git -C $InstallDir pull --ff-only
} elseif (Test-Path $Daemon) {
    Log 'install directory already present - refreshing it'
    $backup = "$InstallDir.bak.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Write-Warning "$InstallDir will be moved aside to $backup"
    Move-Item $InstallDir $backup
    Fetch-Source
} elseif (Test-Path $InstallDir) {
    $backup = "$InstallDir.bak.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Write-Warning "$InstallDir exists but doesn't look like this project - moving it aside to $backup"
    Move-Item $InstallDir $backup
    Fetch-Source
} else {
    Fetch-Source
}

if (-not (Test-Path $Daemon)) { Fail "daemon script missing after fetch: $Daemon" }

# ---------------------------------------------------------------- dependencies
Log 'installing npm dependencies (node-hid)'
Push-Location $InstallDir
try {
    & npm install --omit=dev --no-audit --no-fund --loglevel=error
    if ($LASTEXITCODE -ne 0) { Fail "npm install failed (exit $LASTEXITCODE)" }
} finally { Pop-Location }

# ---------------------------------------------------------------- logon task
Log 'registering the logon scheduled task'
$wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'
$vbs     = Join-Path $InstallDir 'windows\run-lights-out.vbs'
if (-not (Test-Path $vbs)) { Fail "launcher missing: $vbs" }

$action    = New-ScheduledTaskAction -Execute $wscript -Argument "//B //nologo `"$vbs`""
$trigger   = New-ScheduledTaskTrigger -AtLogOn
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName
Log 'task registered and started (the daemon also starts it at every logon)'

# ---------------------------------------------------------------- done
Write-Host ''
Write-Host '==> RODECaster Lights Out installed on Windows (best-effort).' -ForegroundColor Green
Write-Host ''
Write-Host '  INSTALLED:   brighten + restore preferences at every logon.'
Write-Host '               The daemon reconnects automatically if you replug the desk USB.'
Write-Host '               Log: %TEMP%\rodecaster-lights-out.log'
Write-Host ''
Write-Host '  NOT INSTALLED: darkening at shutdown. Windows terminates user-session'
Write-Host '               processes at power-off without any signal, so the daemon'
Write-Host '               cannot run its save-and-darken step. Your options:'
Write-Host '                 * Put the desk power brick on a switched/smart outlet and'
Write-Host '                   cut its power at shutdown (works 100%, rings included)'
Write-Host '                 * For shutdown-darkening, install the service (needs an admin'
Write-Host '                   shell; it catches the shutdown signal and runs --darken-once):'
Write-Host "                     irm https://github.com/$Repo/releases/latest/download/install-service.ps1 | iex"
Write-Host ''
Write-Host '  UNINSTALL:'
Write-Host "     Unregister-ScheduledTask -TaskName '$TaskName' -Confirm:`$false"
Write-Host "     Remove-Item '$InstallDir' -Recurse -Force"
Write-Host ''
