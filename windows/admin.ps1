<#
.SYNOPSIS
  The machine-wide settings that need admin. Run once from an elevated
  PowerShell, then reboot:
  powershell -ExecutionPolicy Bypass -File $HOME\.files\windows\admin.ps1

.DESCRIPTION
  setup.ps1 never runs this: it runs unelevated, and a user-writable repo
  shouldn't run as admin on its own. It's idempotent, so rerunning it is
  harmless. windows/baseline.ps1 (from script/doctor) warns while HAGS is
  off. Windows PowerShell 5.1, like setup.ps1.

  - Hardware-accelerated GPU scheduling (HAGS) lets the GPU manage its own
    memory queue instead of Windows doing it on the CPU. DLSS frame
    generation requires it, and unset it's left to the driver's default.
  - Controlled Folder Access, Defender's ransomware protection, blocks every
    app it doesn't trust from writing to Documents and Desktop, PowerShell
    included, and does it silently: New-Item returned nothing and created
    nothing. Allowing the two PowerShells (and nothing else) lets setup.ps1
    write the profile stubs and tidy.ps1 recycle shortcuts, while
    the protection stays on for every other app.
  - Installers put shortcuts on the Public desktop, which only admins can
    change, so tidy.ps1 couldn't remove them from the nightly run.
    Granting the signed-in user Modify on that one folder fixes that.
  - config.yml's windows_services_disabled: ASUS services left after
    Armoury Crate, stopped and disabled. Missing ones are skipped.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
	throw 'Run this from an elevated PowerShell (Run as administrator).'
}

# 2 is on, 1 is off. The key always exists on a machine with a WDDM driver.
New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -Value 2 -PropertyType DWord -Force | Out-Null
Write-Output 'Hardware-accelerated GPU scheduling on (applies after a reboot).'

$shells = @(
	(Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'),
	(Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'),
	(Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe')
) | Where-Object { Test-Path $_ }
foreach ($shell in $shells) {
	Add-MpPreference -ControlledFolderAccessAllowedApplications $shell
}
Write-Output "Controlled Folder Access allows: $($shells -join ', ')"

# The elevated user is the signed-in user here (UAC elevates the same
# account), so this grants the account that runs the nightly update.
$public = [Environment]::GetFolderPath('CommonDesktopDirectory')
$acl = Get-Acl $public
$rule = New-Object Security.AccessControl.FileSystemAccessRule($identity.Name, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
$acl.AddAccessRule($rule)
Set-Acl -Path $public -AclObject $acl
Write-Output "$($identity.Name) can now manage $public"

$repo = Split-Path -Parent $PSScriptRoot
$links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
if ($env:Path -notlike "*$links*") { $env:Path = "$links;$env:Path" }
foreach ($name in (yq -r '.windows_services_disabled[]' (Join-Path $repo 'config.yml'))) {
	$service = Get-Service -Name $name -ErrorAction SilentlyContinue
	if (-not $service) { continue }
	if ($service.Status -ne 'Stopped') { Stop-Service -Name $name -Force -ErrorAction SilentlyContinue }
	Set-Service -Name $name -StartupType Disabled
	Write-Output "Disabled $name"
}
