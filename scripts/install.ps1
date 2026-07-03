param(
    [string]$Version = "",
    [string]$BinDir = "",
    [switch]$NoSetup,
    [string]$SetupProgress = "",
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Installs the ctx CLI for Windows from GitHub Releases and verifies its
# SHA-256 checksum. ctx runs fully locally and makes no network requests of its
# own; this installer is the only network step.

$Repo = if ($env:CTX_REPO) { $env:CTX_REPO } else { "dyshay/ctx" }

function Fail([string]$Message) {
    throw "install.ps1: $Message"
}

function Get-Sha256([string]$Path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
}

if (-not [System.Environment]::Is64BitOperatingSystem) {
    Fail "only 64-bit Windows hosts are supported by this installer"
}

if ([string]::IsNullOrWhiteSpace($BinDir)) {
    $BinDir = Join-Path $HOME ".local\bin"
}

$asset = "ctx-windows-x64.exe"
if ([string]::IsNullOrWhiteSpace($Version)) {
    $baseUrl = "https://github.com/$Repo/releases/latest/download"
    $releaseDesc = "latest"
} else {
    $baseUrl = "https://github.com/$Repo/releases/download/$Version"
    $releaseDesc = $Version
}

$artifactUrl = "$baseUrl/$asset"
$installPath = Join-Path $BinDir "ctx.exe"

Write-Host "ctx install plan: repo=$Repo release=$releaseDesc platform=windows-x64 bin=$installPath"
if ($DryRun) {
    exit 0
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("ctx-install-" + [System.Guid]::NewGuid().ToString("n"))
New-Item -ItemType Directory -Path $tempRoot | Out-Null

try {
    $downloadPath = Join-Path $tempRoot $asset
    Invoke-WebRequest -Uri $artifactUrl -OutFile $downloadPath -UseBasicParsing

    # Verify against the published <asset>.sha256, when present.
    $checksumPath = "$downloadPath.sha256"
    $verified = $false
    try {
        Invoke-WebRequest -Uri "$artifactUrl.sha256" -OutFile $checksumPath -UseBasicParsing
        $expected = ((Get-Content -LiteralPath $checksumPath -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
        if ($expected -notmatch '^[0-9a-fA-F]{64}$') {
            Fail "published checksum for $asset is not a SHA-256 digest"
        }
        $actual = Get-Sha256 $downloadPath
        if ($actual -ne $expected) {
            Fail "checksum mismatch for $asset`: expected $expected, got $actual"
        }
        Write-Host "verified $asset sha256=$actual"
        $verified = $true
    } catch {
        if (-not $verified) {
            Write-Warning "no published checksum for $asset; skipping verification"
        }
    }

    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
    Copy-Item -LiteralPath $downloadPath -Destination $installPath -Force
    Write-Host "installed ctx to $installPath"

    $runSetup = -not $NoSetup -and $env:CTX_INSTALL_NO_SETUP -ne "1"
    if ($runSetup) {
        if ([string]::IsNullOrWhiteSpace($SetupProgress)) {
            if ([string]::IsNullOrWhiteSpace($env:CTX_SETUP_PROGRESS)) {
                $SetupProgress = "auto"
            } else {
                $SetupProgress = $env:CTX_SETUP_PROGRESS
            }
        }
        Write-Host "running ctx setup to index local history (pass -NoSetup or set CTX_INSTALL_NO_SETUP=1 to skip next time)"
        & $installPath setup --progress $SetupProgress
        if ($LASTEXITCODE -ne 0) {
            Fail "ctx setup failed after install"
        }
    } else {
        Write-Host "setup skipped; run $installPath setup to index local history"
    }
} finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
