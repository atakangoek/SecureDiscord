<#
    Test-GoodbyeDPI.ps1  (v2 - diagnostic)
    --------------------------------------
    For each bypass mode this:
      1. starts goodbyedpi.exe with its console output captured,
      2. checks the process is still alive and prints whether the WinDivert
         driver actually activated ("Filter activated!"),
      3. tests whether the TLS handshake to each blocked Discord host completes.

    This distinguishes "GoodbyeDPI didn't even load" from "it loaded but this
    DPI is too tough for that mode".

    Run from an ELEVATED PowerShell (Run as administrator).
#>

#requires -RunAsAdministrator

$ErrorActionPreference = 'Stop'
$base = Join-Path $PSScriptRoot 'goodbyedpi'
$arch = if ([Environment]::Is64BitOperatingSystem) { 'x86_64' } else { 'x86' }
$exe  = Join-Path $base "$arch\goodbyedpi.exe"
if (-not (Test-Path $exe)) { throw "goodbyedpi.exe not found at $exe" }
$exedir = Split-Path $exe

$blocked = 'discord.com','gateway.discord.gg','discord.gg','cdn.discordapp.com'

function Test-Https($h) {
    try { Invoke-WebRequest -Uri "https://$h" -Method Head -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop | Out-Null; return $true }
    catch { if ($_.Exception.Response) { return $true }; return $false }
}

# Clean up any stuck instance / driver handle from a previous run
Get-Process goodbyedpi -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

# Mildest -> most aggressive. Later ones use native (real TCP) fragmentation,
# reversed/out-of-order segments, and fake packets, which beat stateful DPI
# that reassembles simple in-stream fragments.
$modes = @(
    @{ Name = '-5';                               Args = @('-5') }
    @{ Name = '-6';                               Args = @('-6') }
    @{ Name = 'native-frag reverse -f2 -e2';      Args = @('-q','-Y','--native-frag','--reverse-frag','-f','2','-e','2','-k','2') }
    @{ Name = 'native-frag -f1 -e1';              Args = @('-q','-Y','--native-frag','-f','1','-e','1') }
    @{ Name = '-5 --native-frag --reverse-frag';  Args = @('-5','--native-frag','--reverse-frag') }
    @{ Name = '-5 fake ttl (-t 3)';               Args = @('-5','-t','3') }
)

Write-Host "=== Baseline (no bypass) ===" -ForegroundColor Cyan
foreach ($h in $blocked) { "{0,-22} {1}" -f $h, $(if (Test-Https $h) {'reachable'} else {'BLOCKED'}) }

$winner = $null
foreach ($m in $modes) {
    Write-Host "`n=== GoodbyeDPI $($m.Name) ===" -ForegroundColor Cyan
    $log = Join-Path $env:TEMP ("gbd_{0}.log" -f ([guid]::NewGuid().ToString('N')))
    $p = Start-Process -FilePath $exe -ArgumentList $m.Args -WorkingDirectory $exedir `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    Start-Sleep -Seconds 4

    $alive = -not $p.HasExited
    $output = ((Get-Content $log,"$log.err" -ErrorAction SilentlyContinue) -join ' ')
    $activated = $output -match 'Filter activated'
    Write-Host ("  process alive: {0} | driver activated: {1}" -f $alive, [bool]$activated) -ForegroundColor DarkGray
    if (-not $alive) { Write-Host "  GoodbyeDPI exited early. Its output:" -ForegroundColor Yellow; Write-Host "  $output" }

    $results = @{}
    foreach ($h in $blocked) { $results[$h] = Test-Https $h }
    foreach ($h in $blocked) { "  {0,-22} {1}" -f $h, $(if ($results[$h]) {'PASS'} else {'fail'}) }

    if (-not $p.HasExited) { $p | Stop-Process -Force -ErrorAction SilentlyContinue }
    Remove-Item $log,"$log.err" -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500

    if (($results.Values | Where-Object { $_ }).Count -eq $blocked.Count) { $winner = $m; break }
}

Write-Host ""
if ($winner) {
    Write-Host "RESULT: '$($winner.Name)' unblocked all tested hosts." -ForegroundColor Green
    Write-Host ("Make it permanent:  .\Install-GoodbyeDPI.ps1 -Mode `"{0}`"" -f ($winner.Args -join ' ')) -ForegroundColor Green
} else {
    Write-Host "RESULT: No mode unblocked everything." -ForegroundColor Yellow
    Write-Host "Copy this whole output back to Claude - the 'driver activated' lines tell us the next move." -ForegroundColor Yellow
}
Write-Host "(GoodbyeDPI stopped; nothing left running.)"
