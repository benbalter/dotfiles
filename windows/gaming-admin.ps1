<#
.SYNOPSIS
  Turn on the machine-wide gaming settings that need admin. Run once from an
  elevated PowerShell, then reboot.

.DESCRIPTION
  Hardware-accelerated GPU scheduling (HAGS) lets the GPU manage its own
  memory queue instead of Windows doing it on the CPU. It's what DLSS frame
  generation requires, and it's left to the driver's default when unset.

  setup.ps1 never runs this: it runs unelevated, and a user-writable repo
  shouldn't run as admin on its own. windows/baseline.ps1 (from
  script/doctor) warns while it's off. Windows PowerShell 5.1, like setup.ps1.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Run this from an elevated PowerShell (Run as administrator).' }

# 2 is on, 1 is off. The key always exists on a machine with a WDDM driver.
$key = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
New-ItemProperty -Path $key -Name HwSchMode -Value 2 -PropertyType DWord -Force | Out-Null
Write-Output 'Hardware-accelerated GPU scheduling on. Reboot to apply.'
