[CmdletBinding()]
param(
    [ValidateSet("ci", "release")]
    [string]$Action = "ci",

    [string]$Tag,

    [switch]$AllowDirty,

    [switch]$NoPush,

    [switch]$Force
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $repoRoot

function Require-Command([string]$Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command '$Name' was not found in PATH."
    }
}

function Invoke-Checked([string]$Description, [scriptblock]$Command) {
    Write-Host "`n==> $Description" -ForegroundColor Cyan
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "$Description failed with exit code $LASTEXITCODE."
    }
}

Require-Command git
Require-Command pio
Require-Command py

Write-Host "Repository: $repoRoot"
Write-Host "Action: $Action"

$dirty = git status --porcelain
if ($dirty -and -not $AllowDirty) {
    Write-Host "`nWorking tree has uncommitted changes:" -ForegroundColor Yellow
    $dirty | Write-Host
    throw "Commit or stash changes, or use -AllowDirty."
}
if ($dirty -and $AllowDirty -and $Action -eq "release") {
    Write-Host "`nWorking tree has uncommitted changes:" -ForegroundColor Yellow
    $dirty | Write-Host
    throw "Release requires a clean working tree. Commit or stash changes; -AllowDirty is only for CI."
}

Invoke-Checked "PlatformIO firmware build" { pio run }

Require-Command flutter
Push-Location (Join-Path $repoRoot "mobile_app")
try {
    Invoke-Checked "Flutter dependency restore" { flutter pub get }
    Invoke-Checked "Flutter analysis" { flutter analyze --no-fatal-infos }
    Invoke-Checked "Flutter tests" { flutter test }
} finally {
    Pop-Location
}

py -3 -c "import pytest" *> $null
$pytestExitCode = $LASTEXITCODE
if ($pytestExitCode -ne 0) {
    Write-Host "`nInstalling missing pytest..." -ForegroundColor Yellow
    Invoke-Checked "Install monitor test dependencies" {
        py -3 -m pip install --user -r (Join-Path $repoRoot "tools/monitor/requirements.txt")
        py -3 -m pip install --user pytest
    }
}
Invoke-Checked "Monitor tests" { py -3 -m pytest tools/monitor/tests -q }

if ($Action -eq "ci") {
    Write-Host "`nLocal CI completed successfully." -ForegroundColor Green
    exit 0
}

if (-not $Tag) {
    throw "Release action requires -Tag (for example -Tag v1.0.0)."
}
if ($Tag -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$') {
    throw "Tag '$Tag' is invalid. Use format vMAJOR.MINOR.PATCH."
}

$localTag = git tag --list $Tag
$remoteTagOutput = git ls-remote --tags origin "refs/tags/$Tag" "refs/tags/$Tag^{}"
$remoteTag = [bool]($remoteTagOutput -and $remoteTagOutput.Trim())

if ($remoteTag) {
    Write-Host "`nTag '$Tag' already exists on origin:" -ForegroundColor Yellow
    $remoteTagOutput | Write-Host
    Write-Host "No tag was created or pushed. Check the GitHub repository and tag page shown for origin." -ForegroundColor Yellow
    exit 0
}

if ($localTag) {
    Write-Host "`nTag '$Tag' exists locally but is not visible on origin." -ForegroundColor Yellow
    if (-not $NoPush) {
        if (-not $Force) {
            $answer = Read-Host "Push existing local tag '$Tag' to origin? (y/N)"
            if ($answer -notmatch '^(y|yes)$') {
                Write-Host "Release cancelled." -ForegroundColor Yellow
                exit 0
            }
        }
        Invoke-Checked "Push local tag $Tag" { git push origin $Tag }
        Write-Host "`nTag '$Tag' pushed. GitHub Release workflow will build and publish the release." -ForegroundColor Green
    } else {
        Write-Host "Local tag '$Tag' is ready; push it when ready:"
        Write-Host "git push origin $Tag"
    }
    exit 0
}

if (-not $Force) {
    $answer = Read-Host "Create and push tag '$Tag'? (y/N)"
    if ($answer -notmatch '^(y|yes)$') {
        Write-Host "Release cancelled." -ForegroundColor Yellow
        exit 0
    }
}

Invoke-Checked "Create tag $Tag" { git tag -a $Tag -m "Release $Tag" }

if (-not $NoPush) {
    Invoke-Checked "Push tag $Tag" { git push origin $Tag }
    Write-Host "`nTag '$Tag' pushed. GitHub Release workflow will build and publish the release." -ForegroundColor Green
} else {
    Write-Host "`nTag '$Tag' created locally. Push it when ready:" -ForegroundColor Yellow
    Write-Host "git push origin $Tag"
}
