$ErrorActionPreference = 'Stop'

$candidates = @()
$platformIoPython = Join-Path $env:USERPROFILE '.platformio\penv\Scripts\python.exe'
if (Test-Path -LiteralPath $platformIoPython) {
    $candidates += $platformIoPython
}
$pythonCommand = Get-Command python.exe -ErrorAction SilentlyContinue
if ($pythonCommand -and $pythonCommand.Source -notlike '*\WindowsApps\*') {
    $candidates += $pythonCommand.Source
}

$python = $null
foreach ($candidate in $candidates) {
    & $candidate -c 'import http.server' 2>$null
    if ($LASTEXITCODE -eq 0) {
        $python = $candidate
        break
    }
}

if (-not $python) {
    throw 'Python 3 was not found. Install Python or PlatformIO Core, then run this script again.'
}

Write-Host 'ESP32 Gate Web Controller: http://localhost:8766'
Write-Host 'Press Ctrl+C to stop the local server.'
& $python -m http.server 8766 --bind 127.0.0.1 --directory $PSScriptRoot
