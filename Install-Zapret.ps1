<#
    Install-Zapret.ps1
    ------------------
    Installs winws as an auto-start scheduled task (runs at boot as SYSTEM) using
    the strategy that Test-Zapret.ps1 reported as working. Survives reboots and
    covers the Discord desktop app + browsers.

    Run elevated. Undo with:  .\Uninstall-Zapret.ps1

    Example (use the full path to this folder's fake-TLS file):
      .\Install-Zapret.ps1 -WinwsArgs "--wf-tcp=80,443 --dpi-desync=fake,multidisorder --dpi-desync-split-pos=1,midsld --dpi-desync-fooling=md5sig --dpi-desync-fake-tls=<SecureDiscord folder>\zapret\fake\tls_clienthello_www_google_com.bin"
#>

#requires -RunAsAdministrator
param([Parameter(Mandatory=$true)][string]$WinwsArgs)

$ErrorActionPreference = 'Stop'
$bin  = Join-Path $PSScriptRoot 'zapret\bin'
$exe  = Join-Path $bin 'winws.exe'
if (-not (Test-Path $exe)) { throw "winws.exe not found at $exe" }
$task = 'Zapret-Discord'

# Remove any previous task/instance
Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
Get-Process winws -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

$action    = New-ScheduledTaskAction -Execute $exe -Argument $WinwsArgs -WorkingDirectory $bin
$trigger   = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit 0

Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null
Start-ScheduledTask -TaskName $task
Start-Sleep -Seconds 4

Write-Host "Task '$task' installed and started." -ForegroundColor Green
Write-Host "Verifying discord.com..." -ForegroundColor Cyan
try {
    Invoke-WebRequest -Uri "https://discord.com" -Method Head -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop | Out-Null
    Write-Host "PASS - discord.com handshake completes. Open Discord." -ForegroundColor Green
} catch {
    if ($_.Exception.Response) { Write-Host "PASS - discord.com handshake completes. Open Discord." -ForegroundColor Green }
    else { Write-Host "Not working yet - re-run Test-Zapret.ps1 to pick another strategy." -ForegroundColor Yellow }
}
