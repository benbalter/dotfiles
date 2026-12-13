<#
.SYNOPSIS
  Check, or with -Apply set, Windows' privacy and security baseline.

.DESCRIPTION
  The Windows counterpart of the playbook's macOS defaults and
  macos_security_settings. config.yml's windows_registry lists per-user
  (HKCU) DWORDs, which -Apply writes without admin. The security checks
  (Defender, firewall, UAC, BitLocker, Secure Boot) are machine-wide and
  need admin to change, so they're only ever checked: a FAIL names the
  Settings page to fix it in.

  Prints script/doctor's "  ok/warn/FAIL  ..." lines and exits with the
  number of FAILs, so doctor can count them. setup.ps1 runs -Apply.
  Windows PowerShell 5.1, like setup.ps1.
#>
[CmdletBinding()]
param([switch]$Apply)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$script:Fails = 0

function Write-Ok([string]$m) { Write-Output "  ok    $m" }
function Write-Warn([string]$m) { Write-Output "  warn  $m" }
function Write-Fail([string]$m) { Write-Output "  FAIL  $m"; $script:Fails++ }

# Get-RegValue KEY NAME: a registry value, or $null when the key or value is
# missing. Under strict mode, reading a value that isn't there throws, and
# "not there yet" is the normal state of most of the baseline.
function Get-RegValue([string]$Key, [string]$Name) {
	$item = Get-ItemProperty -Path $Key -ErrorAction SilentlyContinue
	if ($item -and $item.PSObject.Properties[$Name]) { return $item.$Name }
	return $null
}

# winget's yq alias may not be on PATH in a shell started before setup.
$links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
if ($env:Path -notlike "*$links*") { $env:Path = "$links;$env:Path" }

# --- Per-user registry baseline (config.yml windows_registry) -----------
$entries = yq -o=json '.windows_registry' (Join-Path $Repo 'config.yml') | Out-String | ConvertFrom-Json
foreach ($e in $entries) {
	$key = "HKCU:\$($e.path)"
	# DWORD unless the entry says `type: string` (the mouse settings are
	# REG_SZ, and a DWORD there is ignored).
	$isString = $e.PSObject.Properties['type'] -and $e.type -eq 'string'
	$want = if ($isString) { [string]$e.value } else { [int]$e.value }
	$have = Get-RegValue $key $e.name
	if ($null -ne $have -and "$have" -eq "$want") {
		if (-not $Apply) { Write-Ok "$($e.path)\$($e.name) = $want" }
		continue
	}
	if ($Apply) {
		# Only when missing: New-Item -Force on an existing key recreates it
		# empty, which wiped every value set before it in the same key.
		if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
		$type = if ($isString) { 'String' } else { 'DWord' }
		New-ItemProperty -Path $key -Name $e.name -Value $want -PropertyType $type -Force | Out-Null
		Write-Output "Set $($e.path)\$($e.name) = $want"
	} else {
		Write-Fail "$($e.path)\$($e.name) is $(if ($null -eq $have) { 'unset' } else { $have }), want $want (script/setup)"
	}
}

# --- Startup apps (config.yml windows_startup_disabled) -----------------
# A Run entry is disabled by a StartupApproved value starting with 03 (the
# rest is when it was disabled; zeros are fine); 02 or no value means
# enabled. A Store app's startup task is disabled by State 1 (2 is
# enabled). These are what Task Manager's Disable button writes.
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$approvedKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
$taskRoot = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
$runItem = Get-Item $runKey -ErrorAction SilentlyContinue
$runNames = if ($runItem) { @($runItem.GetValueNames()) } else { @() }
$startup = yq -o=json '.windows_startup_disabled' (Join-Path $Repo 'config.yml') | Out-String | ConvertFrom-Json
foreach ($s in $startup) {
	if ($s.PSObject.Properties['run']) {
		# Not installed, or it never registered to start: nothing to do.
		foreach ($name in @($runNames | Where-Object { $_.StartsWith($s.run) })) {
			$bytes = Get-RegValue $approvedKey $name
			if ($bytes -and $bytes[0] -eq 3) {
				if (-not $Apply) { Write-Ok "$name doesn't start at sign-in" }
			} elseif ($Apply) {
				if (-not (Test-Path $approvedKey)) { New-Item -Path $approvedKey -Force | Out-Null }
				New-ItemProperty -Path $approvedKey -Name $name -Value ([byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) -PropertyType Binary -Force | Out-Null
				Write-Output "Kept $name from starting at sign-in"
			} else { Write-Fail "$name starts at sign-in (script/setup)" }
		}
	} elseif ($s.PSObject.Properties['folder']) {
		# Same 03 marker, in StartupApproved\StartupFolder.
		$folderKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
		if (-not (Test-Path (Join-Path ([Environment]::GetFolderPath('Startup')) $s.folder))) { continue }
		$bytes = Get-RegValue $folderKey $s.folder
		if ($bytes -and $bytes[0] -eq 3) {
			if (-not $Apply) { Write-Ok "$($s.folder) doesn't start at sign-in" }
		} elseif ($Apply) {
			if (-not (Test-Path $folderKey)) { New-Item -Path $folderKey -Force | Out-Null }
			New-ItemProperty -Path $folderKey -Name $s.folder -Value ([byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) -PropertyType Binary -Force | Out-Null
			Write-Output "Kept $($s.folder) from starting at sign-in"
		} else { Write-Fail "$($s.folder) starts at sign-in (script/setup)" }
	} else {
		$taskKey = Join-Path $taskRoot $s.task
		if (-not (Test-Path $taskKey)) { continue }
		if ((Get-RegValue $taskKey State) -eq 1) {
			if (-not $Apply) { Write-Ok "$($s.task) doesn't start at sign-in" }
		} elseif ($Apply) {
			New-ItemProperty -Path $taskKey -Name State -Value 1 -PropertyType DWord -Force | Out-Null
			Write-Output "Kept $($s.task) from starting at sign-in"
		} else { Write-Fail "$($s.task) starts at sign-in (script/setup)" }
	}
}
if ($Apply) { exit 0 }

# --- Machine-wide security: checked only --------------------------------
# Defender real-time protection. Get-MpComputerStatus errors when another
# antivirus has taken over, which is a choice, not a fault.
try {
	$mp = Get-MpComputerStatus
	if ($mp.RealTimeProtectionEnabled -and $mp.AntivirusEnabled) { Write-Ok 'Defender real-time protection on' }
	else { Write-Fail 'Defender real-time protection off (Windows Security > Virus & threat protection)' }
} catch { Write-Warn "Defender status unavailable ($($_.Exception.Message.Trim()))" }

$off = @(Get-NetFirewallProfile | Where-Object { -not $_.Enabled } | ForEach-Object Name)
if ($off.Count -eq 0) { Write-Ok 'firewall on for every profile' }
else { Write-Fail "firewall off for: $($off -join ', ') (Windows Security > Firewall & network protection)" }

# UAC: EnableLUA=0 turns it off entirely; ConsentPromptBehaviorAdmin=0
# elevates admins without asking, which is off in all but name.
$uacKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
if ((Get-RegValue $uacKey EnableLUA) -eq 1 -and (Get-RegValue $uacKey ConsentPromptBehaviorAdmin) -ne 0) { Write-Ok 'UAC prompts for elevation' }
else { Write-Fail 'UAC is off or never prompts (Control Panel > User Account Control settings)' }

# BitLocker (or device encryption) on C:. The shell's volume property is
# readable without admin, unlike manage-bde and Get-BitLockerVolume.
# 1 on, 3 encrypting, 2 off, 4 decrypting, 5 suspended, 6 locked.
$bl = (New-Object -ComObject Shell.Application).NameSpace('C:').Self.ExtendedProperty('System.Volume.BitLockerProtection')
switch ($bl) {
	1 { Write-Ok 'C: encrypted with BitLocker' }
	3 { Write-Ok 'C: encrypting with BitLocker' }
	5 { Write-Fail 'BitLocker on C: is suspended (run: manage-bde -protectors -enable C: as admin)' }
	default { Write-Fail 'C: is not encrypted (Settings > Privacy & security > Device encryption, or BitLocker)' }
}

$sb = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' UEFISecureBootEnabled
if ($sb -eq 1) { Write-Ok 'Secure Boot on' } else { Write-Fail 'Secure Boot off (turn it on in the UEFI setup)' }

# config.yml's windows_services_disabled: admin.ps1 disables them, since
# services need admin; here they're only checked. A warning, not a FAIL:
# a running ASUS service costs memory, not security.
$services = yq -r '.windows_services_disabled[]' (Join-Path $Repo 'config.yml')
$enabled = @(Get-Service -Name $services -ErrorAction SilentlyContinue | Where-Object { $_.StartType -ne 'Disabled' } | ForEach-Object Name)
if ($enabled.Count -eq 0) { Write-Ok 'ASUS background services disabled (or absent)' }
else { Write-Warn "services still enabled: $($enabled -join ', ') (run windows/admin.ps1 as admin)" }

# Gaming, machine-wide: windows/admin.ps1 sets HAGS (admin), and
# G-Helper sets the plugged-in power mode. Warnings, not FAILs: neither is
# a security problem.
if ((Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' HwSchMode) -eq 2) { Write-Ok 'hardware-accelerated GPU scheduling on' }
else { Write-Warn 'hardware-accelerated GPU scheduling not on (run windows/admin.ps1 from an admin PowerShell with -ExecutionPolicy Bypass, then reboot)' }
# Windows' power mode when plugged in. "Best performance" is this overlay;
# "Best power efficiency" throttled games even on AC.
$bestPerformance = 'ded574b5-45a0-4f42-8737-46345c09c238'
if ((Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' ActiveOverlayAcPowerScheme) -eq $bestPerformance) { Write-Ok 'power mode on AC is Best performance' }
else { Write-Warn 'power mode on AC is not Best performance (G-Helper: Turbo on AC, or Settings > System > Power & battery while plugged in)' }

# Optional diagnostic data can only be turned off machine-wide (admin), so
# this warns rather than fails: AllowTelemetry 1 is "required data only".
$tel = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' AllowTelemetry
if ($null -ne $tel -and $tel -le 1) { Write-Ok 'diagnostic data limited to required' }
else { Write-Warn 'optional diagnostic data may be on (Settings > Privacy & security > Diagnostics & feedback)' }

exit $script:Fails
