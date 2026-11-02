<#
    Remove-SecureDNS.ps1
    --------------------
    Fully reverts Setup-SecureDNS.ps1: stops and removes the scheduled task,
    resets the interface DNS back to automatic (DHCP), flushes the cache, and
    optionally deletes the cloudflared files.

    Run from an ELEVATED PowerShell (Run as administrator).
#>

#requires -RunAsAdministrator

$ErrorActionPreference = 'Continue'

$TaskName   = 'SecureDNS-DoH'
$InstallDir = Join-Path $env:ProgramData 'SecureDNS'

Write-Host "=== Removing Secure DNS (DoH) ===" -ForegroundColor Cyan

# 1. Stop + remove the scheduled task
Stop-ScheduledTask       -TaskName $TaskName -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

# 2. Kill any running cloudflared process
Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

# 3. Reset DNS on all interfaces back to automatic (DHCP)
Get-NetAdapter | Where-Object Status -eq 'Up' | ForEach-Object {
    try {
        Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ResetServerAddresses
        Write-Host "Reset DNS on $($_.Name) to automatic." -ForegroundColor Green
    } catch {}
}

# 4. Flush the cache
Clear-DnsClientCache
ipconfig /flushdns | Out-Null

# 5. Offer to delete the files
if (Test-Path $InstallDir) {
    $ans = Read-Host "Delete cloudflared files in $InstallDir ? (y/N)"
    if ($ans -match '^(y|yes)$') {
        Remove-Item -Path $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "Deleted." -ForegroundColor Green
    }
}

Write-Host "Done. DNS is back to normal." -ForegroundColor Cyan
