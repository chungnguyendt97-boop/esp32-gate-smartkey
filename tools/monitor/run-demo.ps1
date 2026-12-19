$ErrorActionPreference = 'Stop'

$platformIoPython = Join-Path $env:USERPROFILE '.platformio\penv\Scripts\python.exe'
$python = $null
$pythonArgs = @()

if (Test-Path -LiteralPath $platformIoPython) {
    & $platformIoPython -c 'import http.server' 2>$null
    if ($LASTEXITCODE -eq 0) {
        $python = $platformIoPython
    }
}

if (-not $python) {
    $pythonCommand = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($pythonCommand -and $pythonCommand.Source -notlike '*\WindowsApps*') {
        & $pythonCommand.Source -c 'import http.server' 2>$null
        if ($LASTEXITCODE -eq 0) {
            $python = $pythonCommand.Source
        }
    }
}

if (-not $python) {
    $pyCommand = Get-Command py.exe -ErrorAction SilentlyContinue
    if ($pyCommand) {
        & $pyCommand.Source -3 -c 'import http.server' 2>$null
        if ($LASTEXITCODE -eq 0) {
            $python = $pyCommand.Source
            $pythonArgs = @('-3')
        }
    }
}

if (-not $python) {
    throw 'Python 3 was not found. Install Python or PlatformIO Core, then run this script again.'
}

$monitorUrl = 'http://127.0.0.1:8765'
$monitorScript = Join-Path $PSScriptRoot 'serial_monitor.py'
Write-Host "ESP32 GPIO Demo Monitor: $monitorUrl"
Write-Host 'Press Ctrl+C to stop the local server.'

Start-Process $monitorUrl
& $python @pythonArgs $monitorScript --demo
