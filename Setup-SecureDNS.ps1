<#
    Setup-SecureDNS.ps1
    -------------------
    Sets up a LOCAL DNS-over-HTTPS (DoH) resolver on this machine so that DNS
    lookups bypass DNS-level censorship (e.g. a government block of discord.com).

    How it works:
      * Downloads cloudflared (Cloudflare's official, signed DoH client).
      * Runs it as a background service listening on 127.0.0.1:53.
      * cloudflared forwards every DNS query over HTTPS to a public resolver,
        so the network can neither see nor tamper with your lookups.
      * Points this PC's DNS at 127.0.0.1.

    This is NOT a VPN. Your actual traffic (to Discord's servers, websites, etc.)
    still goes out over the normal network. Only the *name resolution* is encrypted
    and sent to a public resolver instead of the (censoring) one.

    Run from an ELEVATED PowerShell (Run as administrator).
#>

#requires -RunAsAdministrator

$ErrorActionPreference = 'Stop'

# ---- Configuration -------------------------------------------------------
# Public DoH resolvers. Cloudflare first, Google as backup. All are "no VPN" -
# they only answer DNS queries. Swap these if one is also blocked.
$Upstreams = @(
    'https://1.1.1.1/dns-query',
    'https://1.0.0.1/dns-query',
    'https://8.8.8.8/dns-query'
)
$ListenAddress = '127.0.0.1'
$ListenPort    = 53
$InstallDir    = Join-Path $env:ProgramData 'SecureDNS'
$ExePath       = Join-Path $InstallDir 'cloudflared.exe'
$TaskName      = 'SecureDNS-DoH'
# -------------------------------------------------------------------------

Write-Host "=== Secure DNS (DoH) setup ===" -ForegroundColor Cyan

# 1. Create install directory
if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}

# 2. Download cloudflared (official GitHub release) if not already present
if (-not (Test-Path $ExePath)) {
    $arch = if ([Environment]::Is64BitOperatingSystem) { 'amd64' } else { '386' }
    $url  = "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-$arch.exe"
    Write-Host "Downloading cloudflared ($arch) from GitHub..." -ForegroundColor Yellow
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $url -OutFile $ExePath -UseBasicParsing
} else {
    Write-Host "cloudflared already present, reusing it." -ForegroundColor Green
}

# Show the file's signature so you can confirm it's really Cloudflare's binary
$sig = Get-AuthenticodeSignature $ExePath
Write-Host ("Signature status: {0}  Signer: {1}" -f $sig.Status, $sig.SignerCertificate.Subject)

# 3. Build the cloudflared command line
$upstreamArgs = ($Upstreams | ForEach-Object { "--upstream $_" }) -join ' '
$cfArgs = "proxy-dns --address $ListenAddress --port $ListenPort $upstreamArgs"

# 4. Register (or refresh) a scheduled task that runs it at startup as SYSTEM
Write-Host "Registering scheduled task '$TaskName' (starts at boot)..." -ForegroundColor Yellow
$action    = New-ScheduledTaskAction -Execute $ExePath -Argument $cfArgs
$trigger   = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
                -DontStopIfGoingOnBatteries -StartWhenAvailable `
                -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)

Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Principal $principal -Settings $settings | Out-Null

# 5. Start it now
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 3

# 6. Point the active network interface(s) at the local resolver
$routeIf = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric | Select-Object -First 1).InterfaceIndex
if ($routeIf) {
    Write-Host "Setting DNS on the active interface (index $routeIf) to $ListenAddress..." -ForegroundColor Yellow
    Set-DnsClientServerAddress -InterfaceIndex $routeIf -ServerAddresses $ListenAddress
} else {
    Write-Warning "Could not detect the default-route interface. Set DNS to $ListenAddress manually."
}

# 7. Flush the DNS cache
Clear-DnsClientCache
ipconfig /flushdns | Out-Null

# 8. Test
Write-Host "`nTesting resolution of discord.com through the local resolver..." -ForegroundColor Cyan
try {
    $r = Resolve-DnsName -Name 'discord.com' -Server $ListenAddress -ErrorAction Stop
    $r | Where-Object QueryType -eq 'A' | Select-Object Name, IPAddress | Format-Table -AutoSize
    Write-Host "Success. Try opening Discord now." -ForegroundColor Green
} catch {
    Write-Warning "Lookup failed: $($_.Exception.Message)"
    Write-Warning "If all three upstreams are blocked at the IP level, DoH alone won't be enough - tell me and we'll switch resolvers or add DoH-over-port-443 tricks."
}

Write-Host "`nDone. This survives reboots. To undo everything, run Remove-SecureDNS.ps1." -ForegroundColor Cyan
