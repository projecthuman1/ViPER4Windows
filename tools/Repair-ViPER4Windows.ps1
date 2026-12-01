<#
.SYNOPSIS
  Repairs ViPER4Windows APO loading on Windows 11 for any output device (speakers, headset, HDMI...).

.DESCRIPTION
  For each selected render endpoint it:
    - backs up FxProperties to a .reg file
    - removes effect CLSIDs that point to unregistered COM classes (they make the
      audio engine drop the whole effect chain)
    - writes ViPER as SFX/MFX (+ composite SFX/MFX)
    - writes the missing "supported processing modes" keys
    - clears the "audio enhancements disabled" flag
  Then it (re)registers the APO with the audio engine, disables protected audiodg
  and restarts the Windows audio services.

.EXAMPLE
  .\Repair-ViPER4Windows.ps1                 # interactive menu
  .\Repair-ViPER4Windows.ps1 -All            # every active output device
  .\Repair-ViPER4Windows.ps1 -Default        # current default output device
  .\Repair-ViPER4Windows.ps1 -EndpointId '{d619baeb-e73d-4257-8d3d-0e7f95d145b2}'
#>
[CmdletBinding()]
param(
  [string[]]$EndpointId,
  [switch]$All,
  [switch]$Default,
  [switch]$NoRestart,
  [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$Viper    = '{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}'
$RawMode  = '{C18E2F7E-933D-4965-B7D1-1EEF228D2AF3}'
$RenderRel = 'SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
$FX   = '{d04e05a6-594b-4fb6-a80d-01af5eed7d1d}'
$MODE = '{d3993a3f-99c2-4402-b5ec-a92a0367664b}'
$LogDir = Join-Path $env:ProgramData 'ViPER4Windows\repair'

# ---- self-elevate -----------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  $argList = @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`"")
  if ($EndpointId) { $argList += '-EndpointId'; $argList += ($EndpointId -join ',') }
  if ($All)       { $argList += '-All' }
  if ($Default)   { $argList += '-Default' }
  if ($NoRestart) { $argList += '-NoRestart' }
  if ($Quiet)     { $argList += '-Quiet' }
  $p = Start-Process powershell.exe -Verb RunAs -ArgumentList $argList -Wait -PassThru
  exit $p.ExitCode
}

New-Item -ItemType Directory -Force $LogDir | Out-Null
Start-Transcript -Path (Join-Path $LogDir 'last-run.log') -Force | Out-Null

function Get-Endpoints {
  foreach ($k in Get-ChildItem "HKLM:\$RenderRel") {
    $state = (Get-ItemProperty $k.PSPath).DeviceState
    $props = Get-ItemProperty "$($k.PSPath)\Properties" -ErrorAction SilentlyContinue
    $form  = $props.'{a45c254e-df1c-4efd-8020-67d146a850e0},2'
    $dev   = $props.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'
    [pscustomobject]@{
      Id     = $k.PSChildName
      Name   = if ($dev) { "$form ($dev)" } else { "$form" }
      Active = ($state -band 0xF) -eq 1
    }
  }
}

function Get-DefaultEndpointId {
  # Ask Core Audio for the default console render device.
  if (-not ('V4W.DefaultDev' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
namespace V4W {
  [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDeviceEnumerator {
    int EnumAudioEndpoints(int flow, int mask, out IntPtr devs);
    int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice dev);
  }
  [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IMMDevice {
    int Activate(ref Guid iid, int ctx, IntPtr p, out IntPtr o);
    int OpenPropertyStore(int access, out IntPtr store);
    int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
  }
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator {}
  public static class DefaultDev {
    public static string Get() {
      var e = (IMMDeviceEnumerator)new MMDeviceEnumerator();
      IMMDevice d; Marshal.ThrowExceptionForHR(e.GetDefaultAudioEndpoint(0, 0, out d));
      string id; d.GetId(out id); return id;
    }
  }
}
'@
  }
  $full = [V4W.DefaultDev]::Get()          # e.g. {0.0.0.00000000}.{guid}
  if ($full -match '\.(\{[0-9a-fA-F-]{36}\})$') { $Matches[1] } else { $full }
}

function Test-ClsidRegistered([string]$clsid) {
  if (-not $clsid) { return $false }
  Test-Path "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\$clsid\InprocServer32"
}

function Grant-FxAccess([string]$fxRel) {
  try {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($fxRel,
      [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
      [System.Security.AccessControl.RegistryRights]::TakeOwnership)
    if ($key) {
      $acl = $key.GetAccessControl()
      $acl.SetOwner([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
      $key.SetAccessControl($acl); $key.Close()
    }
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($fxRel,
      [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
      [System.Security.AccessControl.RegistryRights]::ChangePermissions)
    if ($key) {
      $acl = $key.GetAccessControl()
      foreach ($sid in 'S-1-5-18','S-1-5-32-544') {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule(
          [Security.Principal.SecurityIdentifier]$sid, 'FullControl',
          'ContainerInherit,ObjectInherit', 'None', 'Allow')))
      }
      $key.SetAccessControl($acl); $key.Close()
    }
  } catch { Write-Warning "Could not adjust ACL on $fxRel : $($_.Exception.Message)" }
}

function Repair-Endpoint($ep) {
  $fxRel = "$RenderRel\$($ep.Id)\FxProperties"
  $fx    = "HKLM:\$fxRel"
  Write-Host "`n== $($ep.Name)  $($ep.Id)"
  if (-not (Test-Path $fx)) { New-Item -Path $fx -Force | Out-Null }
  Grant-FxAccess $fxRel

  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $safe  = $ep.Id.Trim('{}')
  reg.exe export "HKLM\$fxRel" (Join-Path $LogDir "backup-$safe-$stamp.reg") /y | Out-Null

  $cur = Get-ItemProperty $fx
  # Drop effect slots that point at CLSIDs which are not installed.
  foreach ($slot in 0,1,2,7,15) {
    $name = "$FX,$slot"
    $val  = $cur.$name
    if ($null -eq $val) { continue }
    $first = @($val)[0]
    if ($slot -eq 0 -and $first -eq '{00000000-0000-0000-0000-000000000000}') { continue }
    if ($first -match '^\{[0-9A-Fa-f-]{36}\}$' -and -not (Test-ClsidRegistered $first)) {
      Remove-ItemProperty -Path $fx -Name $name
      Write-Host "  removed broken effect slot ,$slot -> $first"
    }
  }

  Set-ItemProperty -Path $fx -Name "$FX,5"  -Value $Viper -Type String
  Set-ItemProperty -Path $fx -Name "$FX,6"  -Value $Viper -Type String
  Set-ItemProperty -Path $fx -Name "$FX,13" -Value @($Viper) -Type MultiString
  Set-ItemProperty -Path $fx -Name "$FX,14" -Value @($Viper) -Type MultiString

  foreach ($slot in 5,6) {
    $name = "$MODE,$slot"
    $m = @($cur.$name)
    if (-not $m -or -not $m[0] -or $m[0] -eq $Viper) {
      Set-ItemProperty -Path $fx -Name $name -Value @($RawMode) -Type MultiString
      Write-Host "  wrote processing modes ,$slot"
    }
  }
  # PKEY_AudioEndpoint_Disable_SysFx: 1 = enhancements off
  Remove-ItemProperty -Path $fx -Name '{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5' -ErrorAction SilentlyContinue
  Write-Host "  OK"
}

# ---- pick endpoints ---------------------------------------------------------
$endpoints = @(Get-Endpoints)
$targets = @()
if ($EndpointId) {
  $ids = $EndpointId | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  foreach ($id in $ids) {
    $m = $endpoints | Where-Object { $_.Id -ieq $id -or $id -ilike "*$($_.Id)" }
    if ($m) { $targets += $m } else { Write-Warning "Endpoint $id not found" }
  }
} elseif ($All) {
  $targets = $endpoints | Where-Object Active
} elseif ($Default) {
  $d = Get-DefaultEndpointId
  $targets = $endpoints | Where-Object { $_.Id -eq $d }
} else {
  $active = @($endpoints | Where-Object Active)
  Write-Host "Active output devices:"
  for ($i = 0; $i -lt $active.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $active[$i].Name) }
  Write-Host "  [A] All of them"
  $ans = Read-Host "Repair which device"
  if ($ans -match '^[Aa]') { $targets = $active }
  elseif ($ans -match '^\d+$' -and [int]$ans -ge 1 -and [int]$ans -le $active.Count) { $targets = @($active[[int]$ans - 1]) }
}
if (-not $targets) { Write-Host "Nothing selected."; Stop-Transcript | Out-Null; exit 2 }

foreach ($t in $targets) { Repair-Endpoint $t }

# ---- global APO registration -----------------------------------------------
$apoKey = "HKLM:\SOFTWARE\Classes\AudioEngine\AudioProcessingObjects\$Viper"
New-Item -Path $apoKey -Force | Out-Null
Set-ItemProperty $apoKey FriendlyName 'ViPER4Windows MFX' -Type String
Set-ItemProperty $apoKey Copyright 'Copyright ViPER520' -Type String
Set-ItemProperty $apoKey APOInterface0 '{FD7F2B29-24D0-4B5C-B177-592C39F9CA10}' -Type String
$dw = [ordered]@{ MajorVersion=1; MinorVersion=0; Flags=15; MinInputConnections=1; MaxInputConnections=1;
                  MinOutputConnections=1; MaxOutputConnections=1; MaxInstances=-1; NumAPOInterfaces=1 }
foreach ($k in $dw.Keys) { New-ItemProperty $apoKey $k -Value ([int32]$dw[$k]) -PropertyType DWord -Force | Out-Null }
$apoKey2 = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Audio\AudioProcessingObjects\$Viper"
New-Item -Path $apoKey2 -Force | Out-Null
New-ItemProperty $apoKey2 Flags -Value 15 -PropertyType DWord -Force | Out-Null

New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Audio' DisableProtectedAudioDG -Value 1 -PropertyType DWord -Force | Out-Null
icacls $LogDir\.. /grant '*S-1-5-19:(OI)(CI)M' | Out-Null   # lets audiodg write viper_apo.log
Write-Host "`nAPO registered with the audio engine."

if (-not $NoRestart) {
  Restart-Service -Name AudioEndpointBuilder -Force
  Start-Service -Name Audiosrv
  Write-Host "Audio services restarted."
}
Write-Host "Done. Log + backups: $LogDir"
Stop-Transcript | Out-Null
if (-not $Quiet -and -not $EndpointId -and -not $All -and -not $Default) { Read-Host "Press Enter to close" | Out-Null }
exit 0
