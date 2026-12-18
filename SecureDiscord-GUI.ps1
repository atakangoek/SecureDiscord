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
      - Live status, and a one-click reachability check (all Discord hosts)
      - Auto-detects a working strategy if the saved one fails
      - Localized UI (English default; Turkish auto-selected on a Turkish Windows,
        or force with env SECUREDISCORD_LANG = en|tr). Strings live in
        lang\strings.json (UTF-8) so this script stays ASCII-only.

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

# --- Localization -------------------------------------------------------------
# English (ASCII) is embedded so the app works even without lang\strings.json.
# Other languages come from that UTF-8 file.
$script:EN = @{
    checking            = 'Checking...'
    protected           = 'Protected - bypass is ON'
    notProtected        = 'Not protected - bypass is OFF'
    turnOn              = 'Turn ON'
    turnOff             = 'Turn OFF'
    alwaysOn            = 'Always on (start with Windows)'
    check               = 'Check Discord'
    redetect            = 'Re-detect strategy'
    starting            = 'Starting...'
    stopping            = 'Stopping...'
    verifying           = 'Verifying all Discord hosts...'
    allReachable        = 'All Discord hosts reachable.'
    stillBlocked        = 'Still blocked: {0} - try Re-detect.'
    blocked             = 'Blocked: {0}'
    checkingAll         = 'Checking all Discord hosts...'
    detecting           = 'Detecting a working strategy (tests all hosts)...'
    using               = 'Using: {0}'
    noStrategy          = 'No working strategy found on this network.'
    stoppedBoot         = 'Stopped now (still set to start at boot).'
    alwaysEnabled       = 'Always-on enabled (starts at boot).'
    alwaysDisabled      = 'Always-on disabled.'
    needStrategyFirst   = 'Find a working strategy first (turn it on once).'
    winwsMissingFetch   = "winws.exe is missing. Run Fetch-Tools.ps1 to download + verify it now?"
    winwsMissingNoFetch = "winws.exe is missing and Fetch-Tools.ps1 isn't here. This copy isn't complete."
    oldLocation         = 'Always-on points at an old folder location.'
    repointPrompt       = "The 'always on' task points to:`n{0}`n`nbut this copy is at:`n{1}`n`nRe-point it here?"
    repointed           = 'Always-on re-pointed to this folder.'
}

function Resolve-Lang {
    if ($env:SECUREDISCORD_LANG) { return $env:SECUREDISCORD_LANG.ToLower() }
    try { return [System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName.ToLower() } catch { return 'en' }
}
$script:Lang  = Resolve-Lang
$script:L10n  = $null
function Import-Strings {
    $p = Join-Path $script:Root 'lang\strings.json'
    if (Test-Path $p) { try { $script:L10n = (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { $script:L10n = $null } }
}
function T {
    param([string]$Key)
    if ($script:Lang -ne 'en' -and $script:L10n -and ($script:L10n.PSObject.Properties.Name -contains $Key)) {
        $entry = $script:L10n.$Key
        if ($entry.PSObject.Properties.Name -contains $script:Lang -and $entry.$($script:Lang)) { return [string]$entry.$($script:Lang) }
    }
    if ($script:EN.ContainsKey($Key)) { return $script:EN[$Key] }
    return $Key
}
function Tf { param([string]$Key, [object[]]$Values) [string]::Format((T $Key), $Values) }

# --- Core helpers (pure logic - unit-testable) --------------------------------
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-Strategies {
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
    if (-not $t) { return @{ Exists=$false; ExecutePath=$null; State=$null } }
    $exec = ($t.Actions | Select-Object -First 1).Execute
    @{ Exists=$true; ExecutePath=$exec; State=$t.State }
}

function Start-Bypass {
    param([Parameter(Mandatory)][string]$ArgString)
    if (Get-BypassRunning) { return $true }
    Start-Process -FilePath $script:Winws -ArgumentList $ArgString -WorkingDirectory $script:BinDir -WindowStyle Hidden | Out-Null
    Start-Sleep -Milliseconds 1500
    Get-BypassRunning
}

function Stop-Bypass {
    $info = Get-AutoStartInfo
    if ($info.Exists -and $info.State -eq 'Running') { Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue }
    Get-Process winws -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    -not (Get-BypassRunning)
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

function Remove-AutoStart { Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue }

function Load-Config {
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
    $marker = Join-Path $script:Root '.unblocked'
    if (-not (Test-Path $marker)) {
        Get-ChildItem $script:Root -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue
        try { New-Item -ItemType File -Path $marker -Force | Out-Null } catch {}
    }
}

function Invoke-SelfElevate {
    if (Test-IsAdmin) { return }
    $host0 = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($host0 -match '(powershell|pwsh)(_ise)?\.exe$') {
        $scriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
        Start-Process $host0 -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', "`"$scriptPath`"")
    } else {
        Start-Process $host0 -Verb RunAs
    }
    exit
}

# ============================= GUI ============================================
function Show-MainForm {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    Import-Strings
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
    $statusText.Text = (T 'checking')
    $statusText.Font = New-Object System.Drawing.Font('Segoe UI',11)
    $statusText.ForeColor = [System.Drawing.Color]::Gainsboro
    $statusText.Location = New-Object System.Drawing.Point(48,62)
    $statusText.AutoSize = $true
    $form.Controls.Add($statusText)

    $toggle = New-Object System.Windows.Forms.Button
    $toggle.Text = (T 'turnOn')
    $toggle.Font = New-Object System.Drawing.Font('Segoe UI',12,[System.Drawing.FontStyle]::Bold)
    $toggle.Size = New-Object System.Drawing.Size(320,52)
    $toggle.Location = New-Object System.Drawing.Point(20,100)
    $toggle.FlatStyle = 'Flat'
    $toggle.ForeColor = [System.Drawing.Color]::White
    $toggle.BackColor = [System.Drawing.Color]::FromArgb(88,101,242)
    $form.Controls.Add($toggle)

    $always = New-Object System.Windows.Forms.CheckBox
    $always.Text = (T 'alwaysOn')
    $always.Font = New-Object System.Drawing.Font('Segoe UI',10)
    $always.ForeColor = [System.Drawing.Color]::Gainsboro
    $always.Location = New-Object System.Drawing.Point(22,165)
    $always.AutoSize = $true
    $form.Controls.Add($always)

    $check = New-Object System.Windows.Forms.Button
    $check.Text = (T 'check')
    $check.Font = New-Object System.Drawing.Font('Segoe UI',9)
    $check.Size = New-Object System.Drawing.Size(150,30)
    $check.Location = New-Object System.Drawing.Point(20,200)
    $check.FlatStyle = 'Flat'
    $check.ForeColor = [System.Drawing.Color]::Gainsboro
    $form.Controls.Add($check)

    $redetect = New-Object System.Windows.Forms.Button
    $redetect.Text = (T 'redetect')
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

    $updateStatus = {
        if (Get-BypassRunning) {
            $statusDot.ForeColor = [System.Drawing.Color]::LimeGreen
            $statusText.Text = (T 'protected')
            $toggle.Text = (T 'turnOff')
            $toggle.BackColor = [System.Drawing.Color]::FromArgb(180,60,60)
        } else {
            $statusDot.ForeColor = [System.Drawing.Color]::Gray
            $statusText.Text = (T 'notProtected')
            $toggle.Text = (T 'turnOn')
            $toggle.BackColor = [System.Drawing.Color]::FromArgb(88,101,242)
        }
    }
    $setBusy = { param($busy,$msg)
        $toggle.Enabled = -not $busy; $always.Enabled = -not $busy
        $check.Enabled = -not $busy; $redetect.Enabled = -not $busy
        if ($null -ne $msg) { $hint.Text = $msg }
    }

    # ---- background runner keeps UI responsive ----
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

    $stopTaskForDetect = {
        $i = Get-AutoStartInfo
        if ($i.Exists -and $i.State -eq 'Running') { Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 400 }
    }

    $onDetected = {
        param($winner)
        if ($winner) {
            Save-Config -StrategyName $winner.Name -ArgString $winner.ArgString
            if ($always.Checked) { Install-AutoStart -ArgString $winner.ArgString }
            Start-Bypass -ArgString $winner.ArgString | Out-Null
            & $setBusy $false (Tf 'using' @($winner.Name))
        } else {
            & $setBusy $false (T 'noStrategy')
        }
        & $updateStatus
    }

    $turnOn = {
        $cfg = Load-Config
        if ($cfg) {
            & $setBusy $true (T 'starting')
            Start-Bypass -ArgString $cfg.argString | Out-Null
            & $updateStatus
            & $setBusy $true (T 'verifying')
            & $runBg $reachSB @(,$script:Hosts) {
                param($r)
                & $setBusy $false ''
                & $updateStatus
                if ($r -and $r.AllOk) { $hint.Text = (T 'allReachable') }
                else { $hint.Text = (Tf 'stillBlocked' @(($r.Failed) -join ', ')) }
            }
        } else {
            & $stopTaskForDetect
            & $setBusy $true (T 'detecting')
            & $runBg $detectSB @($script:Winws,$script:BinDir,$candidates,$script:Hosts) $onDetected
        }
    }

    $applyAutoStart = {
        $cfg = Load-Config
        if (-not $cfg) {
            [System.Windows.Forms.MessageBox]::Show((T 'needStrategyFirst'),'SecureDiscord') | Out-Null
            $always.Checked = $false; return
        }
        if ($always.Checked) { Install-AutoStart -ArgString $cfg.argString; $hint.Text = (T 'alwaysEnabled') }
        else { Remove-AutoStart; $hint.Text = (T 'alwaysDisabled') }
    }

    $toggle.Add_Click({
        if (Get-BypassRunning) { & $setBusy $true (T 'stopping'); Stop-Bypass | Out-Null; & $setBusy $false ''; & $updateStatus; if ($always.Checked) { $hint.Text = (T 'stoppedBoot') } }
        else { & $turnOn }
    })
    $always.Add_Click($applyAutoStart)
    $check.Add_Click({
        & $setBusy $true (T 'checkingAll')
        & $runBg $reachSB @(,$script:Hosts) {
            param($r)
            & $setBusy $false ($(if ($r -and $r.AllOk) { (T 'allReachable') } else { (Tf 'blocked' @(($r.Failed) -join ', ')) }))
        }
    })
    $redetect.Add_Click({
        & $stopTaskForDetect
        & $setBusy $true (T 'detecting')
        & $runBg $detectSB @($script:Winws,$script:BinDir,$candidates,$script:Hosts) $onDetected
    })

    # ---- startup checks ----
    if (-not (Test-Path $script:Winws)) {
        $fetch = Join-Path $script:Root 'Fetch-Tools.ps1'
        $msg = if (Test-Path $fetch) { (T 'winwsMissingFetch') } else { (T 'winwsMissingNoFetch') }
        if ((Test-Path $fetch) -and ([System.Windows.Forms.MessageBox]::Show($msg,'SecureDiscord',[System.Windows.Forms.MessageBoxButtons]::YesNo) -eq 'Yes')) {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $fetch | Out-Null
        }
    }
    $as = Get-AutoStartInfo
    if ($as.Exists) {
        $always.Checked = $true
        if ($as.ExecutePath -and ($as.ExecutePath -ne $script:Winws)) {
            $hint.Text = (T 'oldLocation')
            if ([System.Windows.Forms.MessageBox]::Show((Tf 'repointPrompt' @($as.ExecutePath,$script:Winws)),'SecureDiscord',[System.Windows.Forms.MessageBoxButtons]::YesNo) -eq 'Yes') {
                $cfg = Load-Config; if ($cfg) { Install-AutoStart -ArgString $cfg.argString; $hint.Text = (T 'repointed') }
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
