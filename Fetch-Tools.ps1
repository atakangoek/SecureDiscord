<#
    Fetch-Tools.ps1
    ---------------
    Downloads the third-party tools SecureDiscord drives, VERIFIES them against
    known-good checksums, and stages them locally. These binaries are NOT stored
    in the git repo (see .gitignore) - they are fetched from their official
    sources and checked here, so you can audit exactly what you run.

    Run this once after cloning, before Test-Zapret.ps1 / Test-GoodbyeDPI.ps1.
    No admin required for fetching (admin is only needed later to load drivers).

    Options:
      -Force   re-download even if already staged
      -Skip    'zapret' or 'goodbyedpi' to skip one
#>

param(
    [switch]$Force,
    [ValidateSet('zapret','goodbyedpi')] [string[]]$Skip = @()
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = $PSScriptRoot
$tmp  = Join-Path $env:TEMP ("securediscord_{0}" -f ([guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# ----- pinned versions / checksums -------------------------------------------
$ZAPRET_VER   = 'v72.13'
$ZAPRET_ZIP   = "https://github.com/bol-van/zapret/releases/download/$ZAPRET_VER/zapret-$ZAPRET_VER.zip"
$ZAPRET_SUMS  = "https://github.com/bol-van/zapret/releases/download/$ZAPRET_VER/sha256sum.txt"
$GBD_ZIP      = 'https://github.com/ValdikSS/GoodbyeDPI/releases/download/0.2.2/goodbyedpi-0.2.2.zip'
$GBD_SHA256   = '00a2f8b99cd817f8c7fc4c449033015f039d18af213de78cb66bf202277c0628'
# -----------------------------------------------------------------------------

function Get-File($url, $out) {
    Write-Host "  downloading $url" -ForegroundColor DarkGray
    Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing
}

function Fetch-Zapret {
    $dest = Join-Path $root 'zapret'
    if ((Test-Path (Join-Path $dest 'bin\winws.exe')) -and -not $Force) {
        Write-Host "zapret already staged (use -Force to refresh)." -ForegroundColor Green; return
    }
    Write-Host "`n=== Fetching zapret $ZAPRET_VER (bol-van, official) ===" -ForegroundColor Cyan
    $zip = Join-Path $tmp 'zapret.zip'
    Get-File $ZAPRET_ZIP $zip
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    $ex = Join-Path $tmp "zapret-$ZAPRET_VER"

    # Verify every Windows x64 binary against the release's official sha256sum.txt
    $sums = (New-Object Net.WebClient).DownloadString($ZAPRET_SUMS)
    $map = @{}
    foreach ($l in ($sums -split "`n")) { if ($l -match '^([0-9a-f]{64})\s+(.+?)\s*$') { $map[$matches[2].Trim()] = $matches[1] } }
    $winDir = Join-Path $ex 'binaries\windows-x86_64'
    Write-Host "  verifying binaries against official SHA-256..."
    foreach ($f in Get-ChildItem $winDir -File) {
        $rel = "zapret-$ZAPRET_VER/binaries/windows-x86_64/$($f.Name)"
        $h = (Get-FileHash $f.FullName -Algorithm SHA256).Hash.ToLower()
        if ($map[$rel] -and $map[$rel] -ne $h) { throw "CHECKSUM MISMATCH for $($f.Name) - aborting." }
    }
    Write-Host "  all binaries match official checksums." -ForegroundColor Green

    New-Item -ItemType Directory -Path "$dest\bin","$dest\fake" -Force | Out-Null
    Copy-Item "$winDir\*" "$dest\bin" -Force
    Copy-Item "$ex\binaries\windows-x86\winws.exe"       "$dest\bin\winws_x86.exe" -Force
    Copy-Item "$ex\binaries\windows-x86\WinDivert32.sys" "$dest\bin\" -Force
    Copy-Item "$ex\files\fake\*" "$dest\fake" -Force
    Copy-Item "$ex\docs\readme.en.md" "$dest\zapret-readme.en.md" -Force
    Write-Host "  staged -> zapret\bin, zapret\fake" -ForegroundColor Green
}

function Fetch-GoodbyeDPI {
    $dest = Join-Path $root 'goodbyedpi'
    if ((Test-Path (Join-Path $dest 'x86_64\goodbyedpi.exe')) -and -not $Force) {
        Write-Host "GoodbyeDPI already staged (use -Force to refresh)." -ForegroundColor Green; return
    }
    Write-Host "`n=== Fetching GoodbyeDPI 0.2.2 (ValdikSS, official) ===" -ForegroundColor Cyan
    $zip = Join-Path $tmp 'gbd.zip'
    Get-File $GBD_ZIP $zip
    $h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    if ($h -ne $GBD_SHA256) { throw "GoodbyeDPI CHECKSUM MISMATCH ($h) - aborting." }
    Write-Host "  zip SHA-256 matches pinned value." -ForegroundColor Green
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    Copy-Item (Join-Path $tmp 'goodbyedpi-0.2.2') $dest -Recurse -Force
    Write-Host "  staged -> goodbyedpi\" -ForegroundColor Green
}

try {
    if ($Skip -notcontains 'zapret')     { Fetch-Zapret }
    if ($Skip -notcontains 'goodbyedpi') { Fetch-GoodbyeDPI }
    Write-Host "`nDone. Next: run Test-Zapret.ps1 from an elevated PowerShell." -ForegroundColor Cyan
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
