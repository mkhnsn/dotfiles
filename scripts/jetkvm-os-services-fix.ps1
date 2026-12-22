#Requires -Version 5.1
<#
.SYNOPSIS
    Repairs the Windows side of JetKVM OS Services when the agent can't connect.

.DESCRIPTION
    Fixes the case where service.log repeats "Could not find DeviceInterfaceGUIDs in
    registry" (jetkvm/os-services#14). Windows reads a USB interface's Microsoft OS
    extended properties once per device instance, marks the instance with
    ExtPropDescSemaphore and never reads them again. If that first read missed the
    interface GUID (typically after a JetKVM firmware update renumbers the
    interfaces), the agent can never open the interface.

    The script:
      1. finds the OS Services interface (vendor class ff/4a/01 on the JetKVM's
         1d6b:0104 composite device), whatever its MI_xx number
      2. removes that device instance if its DeviceInterfaceGUIDs is missing
      3. rescans so Windows enumerates it again and re-reads the properties; if the
         GUID is still missing, removes the whole JetKVM composite device and its
         cached usbflags entry and rescans again (HID and virtual media reconnect)
      4. restarts the agent's scheduled task and reads the new log lines

    With nothing to fix it reports the agent's last logged state and exits.
    It elevates itself; -WhatIf runs unelevated. The script must be on a local path
    for elevation to find it, so copy it out of \\wsl$ first, for example:
        Copy-Item \\wsl$\<distro>\home\<you>\.local\share\chezmoi\scripts\jetkvm-os-services-fix.ps1 $env:TEMP

.PARAMETER Force
    Remove and re-enumerate the interface even when its GUID is present.

.PARAMETER DisableUsbSelectiveSuspend
    Also turn off USB selective suspend in the active power plan (AC and DC).
    Costs some battery; use it if sessions still drop with "endpoint stalled".

.EXAMPLE
    .\jetkvm-os-services-fix.ps1
.EXAMPLE
    .\jetkvm-os-services-fix.ps1 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Force,
    [switch]$DisableUsbSelectiveSuspend,
    # The three below are set by the self-elevation so the elevated copy acts for
    # the signed-in user, even when a different admin account approves UAC.
    [switch]$Pause,
    [string]$UserLocalAppData = $env:LOCALAPPDATA,
    [string]$UserSid = ([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
)

$ErrorActionPreference = 'Stop'

function Step($name, $fact) { Write-Host "${name}: $fact" }
function Fail($name, $fact) { Write-Host "${name}: $fact" -ForegroundColor Red }

# ---- elevate ----
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $WhatIfPreference -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Pause',
                 '-UserLocalAppData', "`"$UserLocalAppData`"", '-UserSid', $UserSid)
    if ($Force) { $argList += '-Force' }
    if ($DisableUsbSelectiveSuspend) { $argList += '-DisableUsbSelectiveSuspend' }
    Step 'elevate' 'relaunching as administrator'
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList $argList }
    catch { Fail 'elevate' 'cancelled; the fix needs administrator rights' }
    return
}

$agentDir  = Join-Path $UserLocalAppData 'IP-KVM OS Services'
$agentExe  = Join-Path $agentDir 'ipkvm-os-services.exe'
$logPath   = Join-Path $agentDir 'logs\service.log'
$taskName  = "IP-KVM OS Services $UserSid"
$interfaceClass = 'Class_ff&SubClass_4a&Prot_01'
$okExit = @(0, 3010)   # 3010 = success, reboot recommended

# ---------- helpers ----------
function Get-OsServicesInterface {
    @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like 'USB\VID_1D6B&PID_0104&MI_*' } |
        Where-Object {
            $ids = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_CompatibleIds -ErrorAction SilentlyContinue -WhatIf:$false).Data
            $ids -and ($ids -match [regex]::Escape($interfaceClass))
        })
}

function Get-InterfaceGuids($instanceId) {
    $key = "HKLM:\SYSTEM\CurrentControlSet\Enum\$instanceId\Device Parameters"
    $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
    if (-not $props) { return $null }
    if ($props.DeviceInterfaceGUIDs) { return $props.DeviceInterfaceGUIDs }
    if ($props.DeviceInterfaceGUID)  { return $props.DeviceInterfaceGUID }
    return $null
}

function Test-AllHealthy([int]$expected) {
    $now = Get-OsServicesInterface
    ($now.Count -ge $expected) -and -not ($now | Where-Object { -not (Get-InterfaceGuids $_.InstanceId) })
}

function Wait-Healthy([int]$expected, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        Start-Sleep -Seconds 2
        if (Test-AllHealthy $expected) { return $true }
    } until ((Get-Date) -gt $deadline)
    return $false
}

function Invoke-Pnputil([string[]]$pnpArgs) {
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & pnputil.exe @pnpArgs 2>&1 } finally { $ErrorActionPreference = $eap }
    [pscustomobject]@{ Ok = ($okExit -contains $LASTEXITCODE); Code = $LASTEXITCODE; Text = ($out -join ' ') }
}

function Get-LogState {
    try { $i = Get-Item $logPath -ErrorAction Stop; [pscustomobject]@{ Length = $i.Length; Created = $i.CreationTimeUtc } }
    catch { [pscustomobject]@{ Length = 0; Created = $null } }
}

# Lines written since $since (a Get-LogState result); the whole new file if it rotated.
function Read-LogSince($since) {
    try {
        $now = Get-LogState
        $offset = $since.Length
        if ($now.Created -ne $since.Created -or $now.Length -lt $offset) { $offset = 0 }
        $fs = [IO.File]::Open($logPath, 'Open', 'Read', 'ReadWrite, Delete')
        try {
            [void]$fs.Seek($offset, 'Begin')
            $text = (New-Object IO.StreamReader($fs)).ReadToEnd()
        } finally { $fs.Dispose() }
        @(($text -split "`r?`n") | Where-Object { $_ -and $_ -notlike 'stage window=*' })
    } catch { @() }
}

function Read-LogTail([int]$bytes = 65536) {
    $st = Get-LogState
    $from = [pscustomobject]@{ Length = [Math]::Max(0, $st.Length - $bytes); Created = $st.Created }
    Read-LogSince $from
}

# Last decisive event in a set of log lines.
function Get-SessionState($lines) {
    $patterns = [ordered]@{
        connected = 'phase=usb_ready'
        guid      = 'DeviceInterfaceGUIDs|incompatible driver'
        approve   = 'is not approved'
        inuse     = 'already in use'
        kvmstuck  = 'could not cancel its USB requests'
        stalled   = 'endpoint stalled|USB writer did not answer'
        notfound  = 'no OS Services USB interface found'
    }
    $lines = @($lines)
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        foreach ($k in $patterns.Keys) { if ($lines[$i] -match $patterns[$k]) { return $k } }
    }
    return $null
}

function Show-SessionState($state, $context) {
    switch ($state) {
        'connected' { Step 'session' "connected (${context}: phase=usb_ready)" }
        'guid'      { Fail 'session' 'agent still reports the missing interface GUID; unplug and replug the JetKVM, then run this again' }
        'approve'   { Fail 'session' "KVM not approved; select Allow in the dialog, or run: `"$agentExe`" --approve-kvm <fingerprint from the KVM's OS Services page>" }
        'inuse'     { Fail 'session' 'another copy holds the session; sign out and back in' }
        'kvmstuck'  { Fail 'session' "the KVM's USB function is stuck; restart the JetKVM" }
        'stalled'   { Fail 'session' 'last session ended on a USB stall; run with -Force, plug the JetKVM straight into the laptop, or add -DisableUsbSelectiveSuspend' }
        'notfound'  { Fail 'session' 'agent finds no OS Services interface; check Settings > OS Services is on and the cable is in this computer' }
        default     { Fail 'session' "no connect logged; read $logPath" }
    }
}

function Get-UserAgentProcess {
    # Read-only, but the CIM cmdlets honor -WhatIf; keep them live for a dry run.
    $WhatIfPreference = $false
    @(Get-CimInstance Win32_Process -Filter "Name='ipkvm-os-services.exe'" -ErrorAction SilentlyContinue |
        Where-Object { (Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid -ErrorAction SilentlyContinue).Sid -eq $UserSid })
}

function Get-AgentTask {
    $t = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($t) { return $t }
    $all = @(Get-ScheduledTask -TaskName 'IP-KVM OS Services*' -ErrorAction SilentlyContinue)
    if ($all.Count -eq 1) { return $all[0] }
    return $null
}

# ---------- main ----------
$agentStopped = $false
$agentStarted = $false
$removed = 0
$rescanned = $false

try {
    if ([Environment]::OSVersion.Version.Build -lt 19041) {
        Fail 'windows' 'pnputil /remove-device needs Windows 10 2004 or later'
        return
    }

    $ifaces = Get-OsServicesInterface
    if ($ifaces.Count -eq 0) {
        $kvm = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USB\VID_1D6B&PID_0104\*' }
        if ($kvm) { Fail 'interface' 'JetKVM connected but no OS Services interface; turn on Settings > OS Services on the KVM (firmware 0.5.11 or later)' }
        else      { Fail 'interface' 'no JetKVM on USB; check the USB cable goes to this computer' }
        return
    }

    $toRemove = @()
    foreach ($iface in $ifaces) {
        $id = $iface.InstanceId
        $guids = Get-InterfaceGuids $id
        $driver = (Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Service -ErrorAction SilentlyContinue -WhatIf:$false).Data
        Step 'interface' "$id driver=$driver status=$($iface.Status)"
        if ($guids) { Step 'interface GUID' "$guids" } else { Step 'interface GUID' 'missing (os-services#14)' }
        if (-not $guids -or $Force) { $toRemove += $id }
    }

    # ---- nothing to fix: report and exit ----
    if ($toRemove.Count -eq 0) {
        Step 'interface' 'healthy, nothing to remove (use -Force to re-enumerate anyway)'
        if ((Get-UserAgentProcess).Count -gt 0) {
            Step 'agent' 'running'
            Show-SessionState (Get-SessionState (Read-LogTail)) 'last log entry'
            return
        }
        Step 'agent' 'not running'
    }

    # ---- stop, remove, rescan ----
    if ($toRemove.Count -gt 0) {
        $procs = Get-UserAgentProcess
        if ($procs.Count -gt 0 -and $PSCmdlet.ShouldProcess('ipkvm-os-services.exe', 'Stop')) {
            $procs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            $agentStopped = $true
            Step 'agent' "stopped $($procs.Count) process(es)"
        }

        foreach ($id in $toRemove) {
            if (-not $PSCmdlet.ShouldProcess($id, 'pnputil /remove-device')) { continue }
            $r = Invoke-Pnputil @('/remove-device', $id)
            if (-not $r.Ok) { Fail 'remove' "exit $($r.Code): $($r.Text)"; break }
            $removed++
            Step 'remove' $id
        }

        if ($removed -gt 0) {
            $r = Invoke-Pnputil @('/scan-devices')
            $rescanned = $true
            if (-not $r.Ok) { Fail 'rescan' "exit $($r.Code): $($r.Text)" } else { Step 'rescan' 'done' }

            if (-not (Wait-Healthy $ifaces.Count 30)) {
                # Tier 2: re-enumerate the whole composite device and drop its cached
                # MS OS descriptor flags so Windows queries the descriptors again.
                Step 'rescan' 'GUID still missing; re-enumerating the whole JetKVM'
                if ($PSCmdlet.ShouldProcess('JetKVM composite device and usbflags cache', 'Remove')) {
                    Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
                        Where-Object { $_.InstanceId -like 'USB\VID_1D6B&PID_0104\*' } |
                        ForEach-Object {
                            $r = Invoke-Pnputil @('/remove-device', $_.InstanceId, '/subtree')
                            if ($r.Ok) { Step 'remove' "$($_.InstanceId) /subtree" } else { Fail 'remove' "exit $($r.Code): $($r.Text)" }
                        }
                    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\usbflags' -ErrorAction SilentlyContinue |
                        Where-Object { $_.PSChildName -like '1D6B0104*' } |
                        ForEach-Object { Remove-Item $_.PSPath -Recurse -Force; Step 'usbflags' "removed $($_.PSChildName)" }
                    [void](Invoke-Pnputil @('/scan-devices'))
                    Step 'rescan' 'done'
                    if (-not (Wait-Healthy $ifaces.Count 45)) {
                        if ((Get-OsServicesInterface).Count -eq 0) {
                            Fail 'rescan' 'interface did not come back; unplug the JetKVM USB cable, plug it back in, then run this again'
                        } else {
                            Fail 'rescan' 'GUID still missing; unplug and replug the JetKVM, or install the 0.4.8 dev agent (os-services PR #35)'
                        }
                    }
                }
            }
            foreach ($b in Get-OsServicesInterface) {
                $g = Get-InterfaceGuids $b.InstanceId
                if ($g) { Step 'interface GUID' "$($b.InstanceId) $g" }
            }
        }
    }

    # ---- power ----
    if ($DisableUsbSelectiveSuspend -and $PSCmdlet.ShouldProcess('active power plan', 'disable USB selective suspend')) {
        $usbSub = '2a737441-1930-4402-8d77-b2bebba308a3'
        $suspend = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
        & powercfg.exe /setacvalueindex SCHEME_CURRENT $usbSub $suspend 0; $ac = $LASTEXITCODE
        & powercfg.exe /setdcvalueindex SCHEME_CURRENT $usbSub $suspend 0; $dc = $LASTEXITCODE
        & powercfg.exe /setactive SCHEME_CURRENT
        if ($ac -eq 0 -and $dc -eq 0 -and $LASTEXITCODE -eq 0) { Step 'power' 'USB selective suspend off (AC and DC)' }
        else { Fail 'power' "powercfg exit ac=$ac dc=$dc" }
    }

    # ---- start and verify ----
    $task = Get-AgentTask
    if (-not $task) {
        if (Test-Path $agentExe) { Fail 'agent' "scheduled task '$taskName' missing; reinstall from https://github.com/jetkvm/os-services/releases" }
        else { Fail 'agent' "not installed at $agentExe" }
        return
    }
    if (-not $PSCmdlet.ShouldProcess($task.TaskName, 'Start scheduled task')) { return }
    $logStart = Get-LogState
    Start-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName
    $agentStarted = $true
    Step 'agent' "started scheduled task '$($task.TaskName)'"

    # Wait for a connect; the agent retries on its own, so only judge at the deadline.
    $deadline = (Get-Date).AddSeconds(45)
    do {
        Start-Sleep -Seconds 3
        $lines = Read-LogSince $logStart
        $state = Get-SessionState $lines
    } until ($state -eq 'connected' -or (Get-Date) -gt $deadline)
    Show-SessionState $state 'log'

    $tail = $lines | Select-Object -Last 8
    if ($tail) { Write-Host ''; Write-Host 'log since restart:'; $tail | ForEach-Object { Write-Host "  $_" } }
}
catch {
    Fail 'error' $_.Exception.Message
}
finally {
    # Never leave the agent stopped or a removed interface un-rescanned.
    if ($removed -gt 0 -and -not $rescanned) { [void](Invoke-Pnputil @('/scan-devices')); Step 'rescan' 'done (cleanup)' }
    if ($agentStopped -and -not $agentStarted) {
        $t = Get-AgentTask
        if ($t) {
            try { Start-ScheduledTask -TaskPath $t.TaskPath -TaskName $t.TaskName; Step 'agent' 'restarted (cleanup)' }
            catch { Fail 'agent' "restart failed: $($_.Exception.Message); sign out and back in" }
        } else { Fail 'agent' 'stopped and no task to restart it; sign out and back in' }
    }
    if ($Pause) { Write-Host ''; Read-Host 'Press Enter to close' | Out-Null }
}
