<#
    Install-GoodbyeDPI.ps1
    ----------------------
    Installs GoodbyeDPI as an auto-start Windows service so the Discord DPI
    bypass survives reboots. Use the -Mode that Test-GoodbyeDPI.ps1 reported
    as working (default: -5).

    Run elevated. Undo with:  .\Uninstall-GoodbyeDPI.ps1

    Examples:
      .\Install-GoodbyeDPI.ps1                 # uses -5
      .\Install-GoodbyeDPI.ps1 -Mode "-6"
      .\Install-GoodbyeDPI.ps1 -Mode "-f 2 -e 2 -k 2 --reverse-frag"
#>

#requires -RunAsAdministrator
param([string]$Mode = '-5')

$ErrorActionPreference = 'Stop'
$base = Join-Path $PSScriptRoot 'goodbyedpi'
$arch = if ([Environment]::Is64BitOperatingSystem) { 'x86_64' } else { 'x86' }
$exe  = Join-Path $base "$arch\goodbyedpi.exe"
if (-not (Test-Path $exe)) { throw "goodbyedpi.exe not found at $exe" }

$svc = 'GoodbyeDPI'

# Remove any previous install first
sc.exe stop   $svc  2>$null | Out-Null
sc.exe delete $svc  2>$null | Out-Null
Start-Sleep -Seconds 1

# GoodbyeDPI runs as its own service when started by SCM. binPath must be one
# quoted string: "<exe>" <mode args>
$binPath = '"{0}" {1}' -f $exe, $Mode
Write-Host "Creating service '$svc' -> $binPath" -ForegroundColor Yellow
sc.exe create $svc binPath= $binPath start= auto | Out-Null
sc.exe description $svc "Local TLS DPI-bypass for Discord (GoodbyeDPI, no VPN)" | Out-Null
sc.exe start $svc | Out-Null
Start-Sleep -Seconds 3

$state = (Get-Service $svc -ErrorAction SilentlyContinue).Status
Write-Host "Service state: $state" -ForegroundColor $(if ($state -eq 'Running') {'Green'} else {'Yellow'})

Write-Host "`nVerifying discord.com handshake..." -ForegroundColor Cyan
try {
    Invoke-WebRequest -Uri "https://discord.com" -Method Head -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop | Out-Null
    Write-Host "PASS - discord.com handshake completes. Open Discord." -ForegroundColor Green
} catch {
    if ($_.Exception.Response) { Write-Host "PASS - discord.com handshake completes. Open Discord." -ForegroundColor Green }
    else { Write-Host "Still blocked. Try a different -Mode (run Test-GoodbyeDPI.ps1 again)." -ForegroundColor Yellow }
}
