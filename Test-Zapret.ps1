<#
    Test-Zapret.ps1
    ---------------
    Tries several documented zapret/winws DPI-bypass strategies for Discord and
    reports, per strategy, whether the TLS handshake to each blocked Discord
    host now completes. Uses ONLY the hash-verified, Defender-clean binaries
    staged in .\zapret\bin (official bol-van release v72.13).

    winws is NOT a VPN: it reshapes/ fakes your own outgoing TLS packets locally
    so the school's DPI can't match the hostname. Traffic still goes out directly.

    Run from an ELEVATED PowerShell (Run as administrator) - winws needs admin to
    load the WinDivert packet-filter driver.
#>

#requires -RunAsAdministrator

$ErrorActionPreference = 'Stop'
$bin  = Join-Path $PSScriptRoot 'zapret\bin'
$exe  = Join-Path $bin 'winws.exe'
$fake = Join-Path $PSScriptRoot 'zapret\fake\tls_clienthello_www_google_com.bin'
if (-not (Test-Path $exe))  { throw "winws.exe not found at $exe" }
if (-not (Test-Path $fake)) { throw "fake TLS payload not found at $fake" }

$blocked = 'discord.com','gateway.discord.gg','discord.gg','cdn.discordapp.com'

function Test-Https($h) {
    try { Invoke-WebRequest -Uri "https://$h" -Method Head -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop | Out-Null; return $true }
    catch { if ($_.Exception.Response) { return $true }; return $false }
}

# Common filter: intercept TLS (443) and HTTP (80).
$wf = @('--wf-tcp=80,443')

# Strategies, mild -> aggressive. All flags verified against readme.en.md (v72.13).
# "fake" poisons DPI state with a decoy ClientHello; md5sig/badseq make the real
# server ignore the decoy. multisplit/multidisorder split the real ClientHello
# so the SNI can't be matched.
$strategies = @(
    @{ Name='fake,multisplit split=1 md5sig';        Args=@('--dpi-desync=fake,multisplit','--dpi-desync-split-pos=1','--dpi-desync-fooling=md5sig',"--dpi-desync-fake-tls=$fake") }
    @{ Name='fake,multidisorder 1,midsld md5sig';     Args=@('--dpi-desync=fake,multidisorder','--dpi-desync-split-pos=1,midsld','--dpi-desync-fooling=md5sig',"--dpi-desync-fake-tls=$fake") }
    @{ Name='fake,multisplit midsld badseq';          Args=@('--dpi-desync=fake,multisplit','--dpi-desync-split-pos=midsld','--dpi-desync-fooling=badseq',"--dpi-desync-fake-tls=$fake") }
    @{ Name='multisplit 1,midsld (no fake)';          Args=@('--dpi-desync=multisplit','--dpi-desync-split-pos=1,midsld') }
    @{ Name='fake,multidisorder autottl badseq rep6'; Args=@('--dpi-desync=fake,multidisorder','--dpi-desync-split-pos=1,midsld','--dpi-desync-autottl=2','--dpi-desync-fooling=badseq,md5sig',"--dpi-desync-fake-tls=$fake",'--dpi-desync-repeats=6') }
    @{ Name='fakedsplit split=1 md5sig';              Args=@('--dpi-desync=fakedsplit','--dpi-desync-split-pos=1','--dpi-desync-fooling=md5sig') }
)

Get-Process winws -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

Write-Host "=== Baseline (no bypass) ===" -ForegroundColor Cyan
foreach ($h in $blocked) { "{0,-22} {1}" -f $h, $(if (Test-Https $h) {'reachable'} else {'BLOCKED'}) }

$winner = $null
foreach ($s in $strategies) {
    Write-Host "`n=== winws: $($s.Name) ===" -ForegroundColor Cyan
    $log = Join-Path $env:TEMP ("winws_{0}.log" -f ([guid]::NewGuid().ToString('N')))
    $p = Start-Process -FilePath $exe -ArgumentList ($wf + $s.Args) -WorkingDirectory $bin `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    Start-Sleep -Seconds 4

    if ($p.HasExited) {
        $out = ((Get-Content $log,"$log.err" -ErrorAction SilentlyContinue) -join ' ')
        Write-Host "  winws exited early (bad flag or driver problem). Output:" -ForegroundColor Yellow
        Write-Host "  $out"
    }

    $results = @{}
    foreach ($h in $blocked) { $results[$h] = Test-Https $h }
    foreach ($h in $blocked) { "  {0,-22} {1}" -f $h, $(if ($results[$h]) {'PASS'} else {'fail'}) }

    if (-not $p.HasExited) { $p | Stop-Process -Force -ErrorAction SilentlyContinue }
    Remove-Item $log,"$log.err" -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 800

    if (($results.Values | Where-Object { $_ }).Count -eq $blocked.Count) { $winner = $s; break }
}

Write-Host ""
if ($winner) {
    Write-Host "RESULT: strategy '$($winner.Name)' unblocked all tested hosts." -ForegroundColor Green
    Write-Host "Winning winws arguments:" -ForegroundColor Green
    Write-Host ("  " + (($wf + $winner.Args) -join ' '))
    Write-Host "Make it permanent:  .\Install-Zapret.ps1 -WinwsArgs `"$(($wf + $winner.Args) -join ' ')`"" -ForegroundColor Green
} else {
    Write-Host "RESULT: no strategy unblocked everything." -ForegroundColor Yellow
    Write-Host "Copy the whole output back to Claude - the per-strategy PASS/fail pattern tells us what to tune." -ForegroundColor Yellow
}
Write-Host "(winws stopped; nothing left running.)"
