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
      3. rescans so Windows enumerates it again and re-reads the properties
      4. restarts the agent's scheduled task and reads the new log lines

    It elevates itself. From WSL the repo is reachable at
        \\wsl$\<distro>\home\<you>\.local\share\chezmoi\scripts\jetkvm-os-services-fix.ps1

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
    # Set by the self-elevation below so the elevated window stays open.
    [switch]$Pause
)

$ErrorActionPreference = 'Stop'

function Step($name, $fact) { Write-Host "${name}: $fact" }
function Fail($name, $fact) { Write-Host "${name}: $fact" -ForegroundColor Red }

# ---- elevate ----
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
# -WhatIf only reads, so it runs without elevating.
if (-not $WhatIfPreference -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Pause')
    if ($Force) { $argList += '-Force' }
    if ($DisableUsbSelectiveSuspend) { $argList += '-DisableUsbSelectiveSuspend' }
    Step 'elevate' 'relaunching as administrator'
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    return
}

$agentDir  = Join-Path $env:LOCALAPPDATA 'IP-KVM OS Services'
$agentExe  = Join-Path $agentDir 'ipkvm-os-services.exe'
$logPath   = Join-Path $agentDir 'logs\service.log'
$interfaceClass = 'Class_ff&SubClass_4a&Prot_01'

function Get-OsServicesInterface {
    Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like 'USB\VID_1D6B&PID_0104&MI_*' } |
        Where-Object {
            $ids = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_CompatibleIds -ErrorAction SilentlyContinue -WhatIf:$false).Data
            $ids -and ($ids -match [regex]::Escape($interfaceClass))
        }
}

function Get-InterfaceGuids($instanceId) {
    $key = "HKLM:\SYSTEM\CurrentControlSet\Enum\$instanceId\Device Parameters"
    $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
    if (-not $props) { return $null }
    if ($props.DeviceInterfaceGUIDs) { return $props.DeviceInterfaceGUIDs }
    if ($props.DeviceInterfaceGUID)  { return $props.DeviceInterfaceGUID }
    return $null
}

function Get-LogLength {
    if (Test-Path $logPath) { (Get-Item $logPath).Length } else { 0 }
}

function Read-LogSince($offset) {
    if (-not (Test-Path $logPath)) { return @() }
    # The agent keeps the log open, so share read/write.
    $fs = [IO.File]::Open($logPath, 'Open', 'Read', 'ReadWrite')
    try {
        if ($fs.Length -lt $offset) { $offset = 0 }   # rotated
        [void]$fs.Seek($offset, 'Begin')
        $text = (New-Object IO.StreamReader($fs)).ReadToEnd()
    } finally { $fs.Dispose() }
    return ($text -split "`r?`n") | Where-Object { $_ -and $_ -notlike 'stage window=*' }
}

function Stop-Agent {
    $procs = Get-Process -Name 'ipkvm-os-services' -ErrorAction SilentlyContinue
    if ($procs) {
        if ($PSCmdlet.ShouldProcess('ipkvm-os-services.exe', 'Stop')) {
            $procs | Stop-Process -Force
            Step 'agent' "stopped $($procs.Count) process(es)"
        }
    } else {
        Step 'agent' 'not running'
    }
}

function Start-Agent {
    $task = Get-ScheduledTask -TaskName 'IP-KVM OS Services*' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $PSCmdlet.ShouldProcess('IP-KVM OS Services', 'Start')) { return }
    if ($task) {
        Start-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName
        Step 'agent' "started scheduled task '$($task.TaskName)'"
    } elseif (Test-Path $agentExe) {
        Fail 'agent' 'scheduled task missing; reinstall from https://github.com/jetkvm/os-services/releases'
    } else {
        Fail 'agent' "not installed at $agentExe"
    }
}

try {
    # ---- find the interface ----
    $ifaces = @(Get-OsServicesInterface)
    if ($ifaces.Count -eq 0) {
        $kvm = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USB\VID_1D6B&PID_0104\*' }
        if ($kvm) {
            Fail 'interface' 'JetKVM connected but no OS Services interface; turn on Settings > OS Services on the KVM (firmware 0.5.11 or later)'
        } else {
            Fail 'interface' 'no JetKVM on USB; check the USB cable goes to this computer'
        }
        return
    }

    $needsRescan = $false
    foreach ($iface in $ifaces) {
        $id = $iface.InstanceId
        $guids = Get-InterfaceGuids $id
        $driver = (Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Service -ErrorAction SilentlyContinue -WhatIf:$false).Data
        Step 'interface' "$id driver=$driver status=$($iface.Status)"
        if ($guids) {
            Step 'interface GUID' "$guids"
            if (-not $Force) { continue }
        } else {
            Step 'interface GUID' 'missing (os-services#14)'
        }

        if (-not $needsRescan) { Stop-Agent }
        if ($PSCmdlet.ShouldProcess($id, 'pnputil /remove-device')) {
            $out = & pnputil.exe /remove-device "$id" 2>&1
            if ($LASTEXITCODE -ne 0) { Fail 'remove' ($out -join ' '); return }
            Step 'remove' 'done'
        }
        $needsRescan = $true
    }

    if ($needsRescan) {
        if ($PSCmdlet.ShouldProcess('PnP tree', 'pnputil /scan-devices')) {
            & pnputil.exe /scan-devices | Out-Null
            Step 'rescan' 'done'

            # wait for the interface to come back with its GUID
            $deadline = (Get-Date).AddSeconds(30)
            $fixed = $false
            do {
                Start-Sleep -Seconds 2
                $back = @(Get-OsServicesInterface)
                $fixed = $back.Count -gt 0 -and -not ($back | Where-Object { -not (Get-InterfaceGuids $_.InstanceId) })
            } until ($fixed -or (Get-Date) -gt $deadline)

            if ($fixed) {
                foreach ($b in $back) { Step 'interface GUID' "$($b.InstanceId) $(Get-InterfaceGuids $b.InstanceId)" }
            } elseif ($back.Count -eq 0) {
                Fail 'rescan' 'interface did not come back in 30 s; unplug the JetKVM USB cable, plug it back in, then run this again'
                return
            } else {
                Fail 'rescan' 'GUID still missing; unplug and replug the JetKVM, or install the 0.4.8 dev agent (os-services PR #35)'
                return
            }
        }
    } else {
        Step 'interface' 'healthy, nothing to remove (use -Force to re-enumerate anyway)'
    }

    # ---- power ----
    if ($DisableUsbSelectiveSuspend -and $PSCmdlet.ShouldProcess('active power plan', 'disable USB selective suspend')) {
        $usbSub = '2a737441-1930-4402-8d77-b2bebba308a3'
        $suspend = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
        & powercfg.exe /setacvalueindex SCHEME_CURRENT $usbSub $suspend 0
        & powercfg.exe /setdcvalueindex SCHEME_CURRENT $usbSub $suspend 0
        & powercfg.exe /setactive SCHEME_CURRENT
        Step 'power' 'USB selective suspend off (AC and DC)'
    }

    # ---- restart and verify ----
    $logStart = Get-LogLength
    if ($needsRescan -or -not (Get-Process -Name 'ipkvm-os-services' -ErrorAction SilentlyContinue)) {
        Start-Agent
    } else {
        Step 'agent' 'running'
    }
    if ($WhatIfPreference) { return }

    $deadline = (Get-Date).AddSeconds(45)
    $result = $null
    do {
        Start-Sleep -Seconds 3
        $lines = @(Read-LogSince $logStart)
        if ($lines -match 'phase=usb_ready')                          { $result = 'connected' }
        elseif ($lines -match 'DeviceInterfaceGUIDs|incompatible driver') { $result = 'guid' }
        elseif ($lines -match 'is not approved')                      { $result = 'approve' }
        elseif ($lines -match 'already in use')                       { $result = 'inuse' }
        elseif ($lines -match 'could not cancel its USB requests')    { $result = 'kvmstuck' }
    } until ($result -or (Get-Date) -gt $deadline)

    switch ($result) {
        'connected' { Step 'session' 'connected (log: phase=usb_ready)' }
        'guid'      { Fail 'session' 'agent still reports the missing interface GUID; unplug and replug the JetKVM, then run this again' }
        'approve'   { Fail 'session' "KVM not approved; select Allow in the dialog, or run: `"$agentExe`" --approve-kvm <fingerprint from the KVM's OS Services page>" }
        'inuse'     { Fail 'session' 'another copy holds the session; sign out and back in' }
        'kvmstuck'  { Fail 'session' "the KVM's USB function is stuck; restart the JetKVM" }
        default     { Fail 'session' "no connect within 45 s; read $logPath" }
    }
    $tail = @(Read-LogSince $logStart) | Select-Object -Last 8
    if ($tail) { Write-Host ''; Write-Host 'log since restart:'; $tail | ForEach-Object { Write-Host "  $_" } }
}
finally {
    if ($Pause) { Write-Host ''; Read-Host 'Press Enter to close' | Out-Null }
}
