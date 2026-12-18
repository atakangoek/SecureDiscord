<#
    SecureDiscord-GUI.ps1
    =====================
    Portable GUI front-end for the zapret/winws DPI-bypass that unblocks Discord
    on networks using SNI/DPI filtering. NOT a VPN: it reshapes your own outgoing
    TLS packets locally. Scoped to Discord domains via discord-hostlist.txt so it
    doesn't touch other traffic.

    Features:
      - ON/OFF toggle (starts/stops winws now)
      - "Always on (start with Windows)" -> registers the Zapret-Discord boot task
      - Live status, and a one-click reachability check
      - Auto-detects a working strategy if the saved one fails

    Portable: run the whole folder from anywhere (incl. a USB stick). Requires
    administrator rights (to load the WinDivert driver) - it self-elevates.

    This file is both the app and a library: dot-source it (with
    $env:SECUREDISCORD_TEST=1) to test the functions without opening the window.
#>

#Requires -Version 5.1
Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

# --- Locate our own folder, working as .ps1 OR as a PS2EXE-compiled .exe -------
function Get-AppRoot {
    if ($PSScriptRoot) { return $PSScriptRoot }
    if ($MyInvocation.MyCommand.Path) { return (Split-Path $MyInvocation.MyCommand.Path) }
    return (Split-Path ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName))
}
$script:Root     = Get-AppRoot
$script:BinDir   = Join-Path $script:Root 'zapret\bin'
$script:Winws    = Join-Path $script:BinDir 'winws.exe'
$script:FakeTls  = Join-Path $script:Root 'zapret\fake\tls_clienthello_www_google_com.bin'
$script:Hostlist = Join-Path $script:Root 'discord-hostlist.txt'
$script:Config   = Join-Path $script:Root 'securediscord.config.json'
$script:TaskName = 'Zapret-Discord'   # reuse the existing name - do NOT invent a new/hidden one
# All hosts must work. gateway.discord.gg carries login/chat - a strategy that
# only passes discord.com is NOT good enough (seen in earlier testing).
$script:Hosts = @('discord.com','gateway.discord.gg','discord.gg','cdn.discordapp.com')

# --- Core helpers (pure logic - unit-testable) --------------------------------
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-Strategies {
    # Ordered best-first. 'Args' are the desync tokens only; paths are added by
    # Build-WinwsArgs. All verified against zapret v72.13 flag docs.
    @(
        @{ Name='fake,multidisorder (autottl badseq x6)'; UsesFake=$true;  Args=@('--dpi-desync=fake,multidisorder','--dpi-desync-split-pos=1,midsld','--dpi-desync-autottl=2','--dpi-desync-fooling=badseq,md5sig','--dpi-desync-repeats=6') }
        @{ Name='multisplit 1,midsld';                    UsesFake=$false; Args=@('--dpi-desync=multisplit','--dpi-desync-split-pos=1,midsld') }
        @{ Name='fake,multisplit midsld badseq';          UsesFake=$true;  Args=@('--dpi-desync=fake,multisplit','--dpi-desync-split-pos=midsld','--dpi-desync-fooling=badseq') }
        @{ Name='fake,multisplit 1 md5sig';               UsesFake=$true;  Args=@('--dpi-desync=fake,multisplit','--dpi-desync-split-pos=1','--dpi-desync-fooling=md5sig') }
        @{ Name='fake,multidisorder 1,midsld md5sig';     UsesFake=$true;  Args=@('--dpi-desync=fake,multidisorder','--dpi-desync-split-pos=1,midsld','--dpi-desync-fooling=md5sig') }
        @{ Name='fakedsplit 1 md5sig';                    UsesFake=$false; Args=@('--dpi-desync=fakedsplit','--dpi-desync-split-pos=1','--dpi-desync-fooling=md5sig') }
    )
}

function Build-WinwsArgs {
    # Returns ONE command-line string with path values double-quoted, so folders
    # with spaces (e.g. a USB "My Tools") don't split the arguments.
    param([Parameter(Mandatory)]$Strategy, [string]$Root = $script:Root)
    $fake = Join-Path $Root 'zapret\fake\tls_clienthello_www_google_com.bin'
    $hl   = Join-Path $Root 'discord-hostlist.txt'
    $q = { param($p) '"' + $p + '"' }
    $parts = @('--wf-tcp=80,443') + $Strategy.Args
    if ($Strategy.UsesFake) { $parts += ('--dpi-desync-fake-tls=' + (& $q $fake)) }
    $parts += ('--hostlist=' + (& $q $hl))
    ($parts -join ' ')
}

function Get-BypassRunning { [bool](Get-Process winws -ErrorAction SilentlyContinue) }

function Get-AutoStartInfo {
    $t = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if (-not $t) { return @{ Exists=$false; ExecutePath=$null } }
    $exec = ($t.Actions | Select-Object -First 1).Execute
    @{ Exists=$true; ExecutePath=$exec; State=$t.State }
}

function Start-Bypass {
    param([Parameter(Mandatory)][string]$ArgString)
    if (Get-BypassRunning) { return $true }   # never start a 2nd instance
    Start-Process -FilePath $script:Winws -ArgumentList $ArgString -WorkingDirectory $script:BinDir -WindowStyle Hidden | Out-Null
    Start-Sleep -Milliseconds 1500
    Get-BypassRunning
}

function Stop-Bypass {
    # If the boot task owns the process, stop the task first or it restarts winws.
    $info = Get-AutoStartInfo
    if ($info.Exists -and $info.State -eq 'Running') {
        Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    }
    Get-Process winws -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    -not (Get-BypassRunning)
}

function Test-DiscordReachable {
    param([string]$HostName = 'discord.com', [int]$TimeoutSec = 8)
    try {
        Invoke-WebRequest -Uri "https://$HostName" -Method Head -TimeoutSec $TimeoutSec -UseBasicParsing -ErrorAction Stop | Out-Null
        return $true
    } catch { if ($_.Exception.Response) { return $true }; return $false }
}

function Install-AutoStart {
    param([Parameter(Mandatory)][string]$ArgString)
    Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue
    $action    = New-ScheduledTaskAction -Execute $script:Winws -Argument $ArgString -WorkingDirectory $script:BinDir
    $trigger   = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                    -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit 0
    Register-ScheduledTask -TaskName $script:TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null
}

function Remove-AutoStart {
    Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue
}

function Load-Config {
    # Returns an object only when it has a usable argString; otherwise $null,
    # so callers can simply test `if ($cfg)`.
    if (Test-Path $script:Config) {
        try {
            $c = Get-Content $script:Config -Raw | ConvertFrom-Json
            if ($c -and ($c.PSObject.Properties.Name -contains 'argString') -and $c.argString) { return $c }
        } catch { }
    }
    return $null
}
function Save-Config {
    param([string]$StrategyName, [string]$ArgString)
    [pscustomobject]@{ strategyName=$StrategyName; argString=$ArgString; saved=(Get-Date).ToString('o') } |
        ConvertTo-Json | Set-Content -Path $script:Config -Encoding UTF8
}

function Invoke-FirstRunUnblock {
    # Clear Mark-of-the-Web so hidden Start-Process of winws doesn't stall on a
    # security prompt. Runs once.
    $marker = Join-Path $script:Root '.unblocked'
    if (-not (Test-Path $marker)) {
        Get-ChildItem $script:Root -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue
        try { New-Item -ItemType File -Path $marker -Force | Out-Null } catch {}
    }
}

# --- Self-elevation (skipped when already admin, e.g. the requireAdmin .exe) ---
function Invoke-SelfElevate {
    if (Test-IsAdmin) { return }
    $host0 = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($host0 -match '(powershell|pwsh)(_ise)?\.exe$') {
        $scriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
        Start-Process $host0 -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', "`"$scriptPath`"")
    } else {
        Start-Process $host0 -Verb RunAs   # compiled exe relaunching itself
    }
    exit
}

# ============================= GUI ============================================
function Show-MainForm {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    Invoke-FirstRunUnblock

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'SecureDiscord'
    $form.Size = New-Object System.Drawing.Size(380, 300)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.BackColor = [System.Drawing.Color]::FromArgb(30,33,36)

    $title = New-Object System.Windows.Forms.Label
    $title.Text = 'SecureDiscord'
    $title.Font = New-Object System.Drawing.Font('Segoe UI',15,[System.Drawing.FontStyle]::Bold)
    $title.ForeColor = [System.Drawing.Color]::White
    $title.Location = New-Object System.Drawing.Point(20,15)
    $title.AutoSize = $true
    $form.Controls.Add($title)

    $statusDot = New-Object System.Windows.Forms.Label
    $statusDot.Text = [char]0x25CF
    $statusDot.Font = New-Object System.Drawing.Font('Segoe UI',16)
    $statusDot.ForeColor = [System.Drawing.Color]::Gray
    $statusDot.Location = New-Object System.Drawing.Point(22,58)
    $statusDot.AutoSize = $true
    $form.Controls.Add($statusDot)

    $statusText = New-Object System.Windows.Forms.Label
    $statusText.Text = 'Checking...'
    $statusText.Font = New-Object System.Drawing.Font('Segoe UI',11)
    $statusText.ForeColor = [System.Drawing.Color]::Gainsboro
    $statusText.Location = New-Object System.Drawing.Point(48,62)
    $statusText.AutoSize = $true
    $form.Controls.Add($statusText)

    $toggle = New-Object System.Windows.Forms.Button
    $toggle.Text = 'Turn ON'
    $toggle.Font = New-Object System.Drawing.Font('Segoe UI',12,[System.Drawing.FontStyle]::Bold)
    $toggle.Size = New-Object System.Drawing.Size(320,52)
    $toggle.Location = New-Object System.Drawing.Point(20,100)
    $toggle.FlatStyle = 'Flat'
    $toggle.ForeColor = [System.Drawing.Color]::White
    $toggle.BackColor = [System.Drawing.Color]::FromArgb(88,101,242)
    $form.Controls.Add($toggle)

    $always = New-Object System.Windows.Forms.CheckBox
    $always.Text = 'Always on (start with Windows)'
    $always.Font = New-Object System.Drawing.Font('Segoe UI',10)
    $always.ForeColor = [System.Drawing.Color]::Gainsboro
    $always.Location = New-Object System.Drawing.Point(22,165)
    $always.AutoSize = $true
    $form.Controls.Add($always)

    $check = New-Object System.Windows.Forms.Button
    $check.Text = 'Check Discord'
    $check.Font = New-Object System.Drawing.Font('Segoe UI',9)
    $check.Size = New-Object System.Drawing.Size(150,30)
    $check.Location = New-Object System.Drawing.Point(20,200)
    $check.FlatStyle = 'Flat'
    $check.ForeColor = [System.Drawing.Color]::Gainsboro
    $form.Controls.Add($check)

    $redetect = New-Object System.Windows.Forms.Button
    $redetect.Text = 'Re-detect strategy'
    $redetect.Font = New-Object System.Drawing.Font('Segoe UI',9)
    $redetect.Size = New-Object System.Drawing.Size(150,30)
    $redetect.Location = New-Object System.Drawing.Point(190,200)
    $redetect.FlatStyle = 'Flat'
    $redetect.ForeColor = [System.Drawing.Color]::Gainsboro
    $form.Controls.Add($redetect)

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = ''
    $hint.Font = New-Object System.Drawing.Font('Segoe UI',8)
    $hint.ForeColor = [System.Drawing.Color]::DarkGray
    $hint.Location = New-Object System.Drawing.Point(20,240)
    $hint.Size = New-Object System.Drawing.Size(340,30)
    $form.Controls.Add($hint)

    # ---- shared UI state updater ----
    $updateStatus = {
        if (Get-BypassRunning) {
            $statusDot.ForeColor = [System.Drawing.Color]::LimeGreen
            $statusText.Text = 'Protected - bypass is ON'
            $toggle.Text = 'Turn OFF'
            $toggle.BackColor = [System.Drawing.Color]::FromArgb(180,60,60)
        } else {
            $statusDot.ForeColor = [System.Drawing.Color]::Gray
            $statusText.Text = 'Not protected - bypass is OFF'
            $toggle.Text = 'Turn ON'
            $toggle.BackColor = [System.Drawing.Color]::FromArgb(88,101,242)
        }
    }

    $setBusy = { param($busy,$msg)
        $toggle.Enabled = -not $busy; $always.Enabled = -not $busy
        $check.Enabled = -not $busy; $redetect.Enabled = -not $busy
        if ($msg) { $hint.Text = $msg }
    }

    # ---- background runner (keeps UI responsive): runs a scriptblock in a
    #      runspace and calls $onDone with the result via a Forms timer ----
    $script:bgPS = $null; $script:bgHandle = $null; $script:bgOnDone = $null
    $bgTimer = New-Object System.Windows.Forms.Timer
    $bgTimer.Interval = 300
    $bgTimer.Add_Tick({
        if ($script:bgHandle -and $script:bgHandle.IsCompleted) {
            $bgTimer.Stop()
            $result = $null
            try { $result = $script:bgPS.EndInvoke($script:bgHandle) } catch {}
            try { $script:bgPS.Runspace.Close() } catch {}
            try { $script:bgPS.Dispose() } catch {}
            $script:bgPS = $null; $script:bgHandle = $null
            if ($script:bgOnDone) { & $script:bgOnDone ($result | Select-Object -Last 1) }
        }
    })
    $runBg = { param($scriptblock, $argList, $onDone)
        $script:bgOnDone = $onDone
        $script:bgPS = [powershell]::Create()
        $null = $script:bgPS.AddScript($scriptblock)
        foreach ($a in $argList) { $null = $script:bgPS.AddArgument($a) }
        $script:bgHandle = $script:bgPS.BeginInvoke()
        $bgTimer.Start()
    }

    # ---- detection scriptblock (self-contained: starts/stops winws itself).
    #      A strategy wins only if EVERY host handshakes. ----
    $detectSB = {
        param($winws, $binDir, $candidates, $hosts)
        Get-Process winws -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 400
        foreach ($c in $candidates) {
            Start-Process -FilePath $winws -ArgumentList $c.ArgString -WorkingDirectory $binDir -WindowStyle Hidden | Out-Null
            Start-Sleep -Seconds 4
            $allOk = $true
            foreach ($h in $hosts) {
                $ok = $false
                try { Invoke-WebRequest -Uri "https://$h" -Method Head -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop | Out-Null; $ok = $true }
                catch { if ($_.Exception.Response) { $ok = $true } }
                if (-not $ok) { $allOk = $false; break }
            }
            Get-Process winws -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 600
            if ($allOk) { return $c }
        }
        return $null
    }
    # Reachability check over ALL hosts; returns an object with a summary.
    $reachSB = {
        param($hosts)
        $failed = @()
        foreach ($h in $hosts) {
            $ok = $false
            try { Invoke-WebRequest -Uri "https://$h" -Method Head -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop | Out-Null; $ok = $true }
            catch { if ($_.Exception.Response) { $ok = $true } }
            if (-not $ok) { $failed += $h }
        }
        [pscustomobject]@{ AllOk = ($failed.Count -eq 0); Failed = $failed }
    }
    $candidates = Get-Strategies | ForEach-Object { @{ Name=$_.Name; ArgString=(Build-WinwsArgs -Strategy $_) } }

    # Stop an active boot task before detection so its restart policy can't
    # relaunch winws mid-test.
    $stopTaskForDetect = {
        $i = Get-AutoStartInfo
        if ($i.Exists -and $i.State -eq 'Running') { Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 400 }
    }

    # ---- actions ----
    $applyAutoStart = {
        $cfg = Load-Config
        if (-not ($cfg -and $cfg.argString)) {
            [System.Windows.Forms.MessageBox]::Show('Find a working strategy first (turn it on once).','SecureDiscord') | Out-Null
            $always.Checked = $false; return
        }
        if ($always.Checked) { Install-AutoStart -ArgString $cfg.argString; $hint.Text = 'Always-on enabled (starts at boot).' }
        else { Remove-AutoStart; $hint.Text = 'Always-on disabled.' }
    }

    $onDetected = {
        param($winner)
        if ($winner) {
            Save-Config -StrategyName $winner.Name -ArgString $winner.ArgString
            if ($always.Checked) { Install-AutoStart -ArgString $winner.ArgString }  # keep boot task in sync
            Start-Bypass -ArgString $winner.ArgString | Out-Null
            & $setBusy $false ("Using: " + $winner.Name)
        } else {
            & $setBusy $false 'No working strategy found on this network.'
        }
        & $updateStatus
    }

    $turnOn = {
        $cfg = Load-Config
        if ($cfg) {
            & $setBusy $true 'Starting...'
            Start-Bypass -ArgString $cfg.argString | Out-Null
            & $updateStatus
            & $setBusy $true 'Verifying all Discord hosts...'
            & $runBg $reachSB @(,$script:Hosts) {
                param($r)
                & $setBusy $false ''
                & $updateStatus
                if ($r -and $r.AllOk) { $hint.Text = 'All Discord hosts reachable.' }
                else { $hint.Text = ('Still blocked: ' + (($r.Failed) -join ', ') + ' - try Re-detect.') }
            }
        } else {
            & $stopTaskForDetect
            & $setBusy $true 'Detecting a working strategy (tests all hosts)...'
            & $runBg $detectSB @($script:Winws,$script:BinDir,$candidates,$script:Hosts) $onDetected
        }
    }

    $toggle.Add_Click({
        if (Get-BypassRunning) { & $setBusy $true 'Stopping...'; Stop-Bypass | Out-Null; & $setBusy $false ''; & $updateStatus; if ($always.Checked) { $hint.Text = 'Stopped now (still set to start at boot).' } }
        else { & $turnOn }
    })
    $always.Add_Click($applyAutoStart)
    $check.Add_Click({
        & $setBusy $true 'Checking all Discord hosts...'
        & $runBg $reachSB @(,$script:Hosts) {
            param($r)
            & $setBusy $false ($(if ($r -and $r.AllOk) { 'All Discord hosts reachable.' } else { 'Blocked: ' + (($r.Failed) -join ', ') }))
        }
    })
    $redetect.Add_Click({
        & $stopTaskForDetect
        & $setBusy $true 'Detecting a working strategy (tests all hosts)...'
        & $runBg $detectSB @($script:Winws,$script:BinDir,$candidates,$script:Hosts) $onDetected
    })

    # ---- startup checks ----
    if (-not (Test-Path $script:Winws)) {
        $fetch = Join-Path $script:Root 'Fetch-Tools.ps1'
        $msg = if (Test-Path $fetch) { "winws.exe is missing. Run Fetch-Tools.ps1 to download + verify it now?" } else { "winws.exe is missing and Fetch-Tools.ps1 isn't here. This copy isn't complete." }
        if ((Test-Path $fetch) -and ([System.Windows.Forms.MessageBox]::Show($msg,'SecureDiscord',[System.Windows.Forms.MessageBoxButtons]::YesNo) -eq 'Yes')) {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $fetch | Out-Null
        }
    }
    # Warn if an existing boot task points at a different (moved) folder
    $as = Get-AutoStartInfo
    if ($as.Exists) {
        $always.Checked = $true
        if ($as.ExecutePath -and ($as.ExecutePath -ne $script:Winws)) {
            $hint.Text = 'Always-on points at an old folder location.'
            if ([System.Windows.Forms.MessageBox]::Show("The 'always on' task points to:`n$($as.ExecutePath)`n`nbut this copy is at:`n$($script:Winws)`n`nRe-point it here?",'SecureDiscord',[System.Windows.Forms.MessageBoxButtons]::YesNo) -eq 'Yes') {
                $cfg = Load-Config; if ($cfg -and $cfg.argString) { Install-AutoStart -ArgString $cfg.argString; $hint.Text = 'Always-on re-pointed to this folder.' }
            }
        }
    }
    & $updateStatus

    [void]$form.ShowDialog()
    $bgTimer.Dispose()
}

# --- Entry point (suppressed when dot-sourced for testing) --------------------
if (-not $env:SECUREDISCORD_TEST) {
    Invoke-SelfElevate
    Show-MainForm
}
