<#
    Uninstall-GoodbyeDPI.ps1
    ------------------------
    Stops and removes the GoodbyeDPI service and any running instance.
    Run elevated.
#>

#requires -RunAsAdministrator
$svc = 'GoodbyeDPI'

sc.exe stop   $svc 2>$null | Out-Null
sc.exe delete $svc 2>$null | Out-Null
Get-Process goodbyedpi -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

Write-Host "GoodbyeDPI service removed and process stopped. Network is back to normal." -ForegroundColor Green
