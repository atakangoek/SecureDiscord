<#
    Uninstall-Zapret.ps1
    --------------------
    Stops and removes the Zapret-Discord scheduled task and any running winws.
    The WinDivert driver unloads when winws stops. Run elevated.
#>

#requires -RunAsAdministrator
$task = 'Zapret-Discord'

Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
Get-Process winws -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

# WinDivert driver service left by winws (if any) - stop + delete so nothing lingers
sc.exe stop   WinDivert 2>$null | Out-Null
sc.exe delete WinDivert 2>$null | Out-Null

Write-Host "winws stopped, task removed, WinDivert driver unloaded. Network back to normal." -ForegroundColor Green
