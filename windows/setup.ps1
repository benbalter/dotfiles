<#
.SYNOPSIS
  Set up git and Claude Code on Windows from these dotfiles.

.DESCRIPTION
  The Windows counterpart of script/setup (macOS) and install.sh (Linux), and
  like them idempotent, so rerun it after changing config.yml. It installs
  winget.json's packages, symlinks config.yml's dotfiles_files_windows and
  dotfile_links_windows into %USERPROFILE%, merges claude/settings.json into
  ~/.claude/settings.json, and links the private writing-style skill.
  Written for Windows PowerShell 5.1, which every Windows install has.

.PARAMETER SkipPackages
  Don't run winget import (CI, or a machine where winget isn't wanted).
#>
[CmdletBinding()]
param(
	[switch]$SkipPackages
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Repo = Split-Path -Parent $PSScriptRoot
$HomeDir = $env:USERPROFILE
$Failed = New-Object System.Collections.Generic.List[string]

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }

# A failed step is recorded and the rest still run, like script/update's step.
function Invoke-Step([string]$Name, [scriptblock]$Block) {
	Write-Step $Name
	try { & $Block } catch {
		Write-Warning "$Name failed: $_"
		$Failed.Add($Name)
	}
}

# Pick up tools winget installed (now or in an earlier run) without opening a
# new terminal. Prepends rather than replaces, so entries this process was
# started with (a CI runner's, Git Bash's) survive.
function Update-Path {
	$env:Path = @(
		"$HomeDir\AppData\Local\Microsoft\WinGet\Links",
		[Environment]::GetEnvironmentVariable('Path', 'User'),
		[Environment]::GetEnvironmentVariable('Path', 'Machine'),
		$env:Path
	) -join ';'
}

# Test-NativeSuccess CMD ARGS...: whether a native command exits 0, with its
# output discarded. Under $ErrorActionPreference = 'Stop', Windows PowerShell
# 5.1 turns redirected stderr into a terminating NativeCommandError, so a
# plain `gh auth status *> $null` threw even when signed in.
function Test-NativeSuccess {
	$ErrorActionPreference = 'Continue'
	$cmd, $rest = $args
	& $cmd @rest 2>&1 | Out-Null
	return ($LASTEXITCODE -eq 0)
}

function Test-Command([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

# Symlinks need Developer Mode (or an elevated shell). Copies would go stale
# on the next repo change, so fail rather than fall back to them.
function Assert-CanSymlink {
	$key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
	$dev = (Get-ItemProperty $key -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense
	$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
		[Security.Principal.WindowsBuiltInRole]::Administrator)
	if ($dev -ne 1 -and -not $admin) {
		throw 'Symlinks need Developer Mode: turn on Settings > System > For developers > Developer Mode, then rerun.'
	}
}

# New-Symlink LINK TARGET: through cmd's mklink, because Windows PowerShell
# 5.1's New-Item -ItemType SymbolicLink doesn't pass the flag that lets
# Developer Mode create links unelevated, and fails asking for admin.
function New-Symlink([string]$Link, [string]$Target) {
	$mklinkArgs = @('/c', 'mklink')
	if (Test-Path -LiteralPath $Target -PathType Container) { $mklinkArgs += '/D' }
	$out = & cmd @mklinkArgs $Link $Target 2>&1
	if ($LASTEXITCODE -ne 0) { throw "mklink $Link failed: $out" }
}

# Link-Dotfile SRC DEST: symlink a repo path into $HOME. Like install.sh's
# link(), a real file or folder already there moves to .bak (or .bak.<epoch>)
# first, so nothing is silently destroyed.
function Link-Dotfile([string]$Src, [string]$Dest) {
	# config.yml uses /, which would otherwise land in the link's target and
	# break the already-linked comparison below on every rerun.
	$source = (Join-Path $Repo $Src) -replace '/', '\'
	$target = (Join-Path $HomeDir $Dest) -replace '/', '\'
	if (-not (Test-Path -LiteralPath $source)) { Write-Warning "missing in repo: $Src"; return }
	New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null

	$existing = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
	if ($existing) {
		if ($existing.LinkType -eq 'SymbolicLink') {
			if ((@($existing.Target)[0] -replace '/', '\') -eq $source) { return }
			# A link elsewhere is ours to replace. Delete() removes a directory
			# link without touching what it points to.
			if ($existing.PSIsContainer) { $existing.Delete() } else { Remove-Item -LiteralPath $target -Force }
		} else {
			$bak = "$target.bak"
			if (Test-Path -LiteralPath $bak) { $bak = "$bak.$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())" }
			Write-Host "Backing up $target to $bak"
			Move-Item -LiteralPath $target -Destination $bak
		}
	}
	New-Symlink $target $source
	Write-Host "Linked $Dest"
}

Assert-CanSymlink

if (-not $SkipPackages) {
	Invoke-Step 'Installing winget.json packages' {
		# Exit codes from import are unreliable when some packages are already
		# present, so check the tools this script needs afterward instead.
		winget import --import-file (Join-Path $Repo 'winget.json') --accept-package-agreements --accept-source-agreements --no-upgrade --disable-interactivity
	}
}
Update-Path

foreach ($tool in 'git', 'jq', 'yq') {
	if (-not (Test-Command $tool)) { throw "$tool isn't on PATH; run without -SkipPackages, or install it." }
}

Invoke-Step 'Linking dotfiles' {
	$config = Join-Path $Repo 'config.yml'
	foreach ($file in (yq -r '.dotfiles_files_windows[]' $config)) {
		Link-Dotfile $file $file
	}
	foreach ($line in (yq -r '.dotfile_links_windows[] | [.src, .dest] | @tsv' $config)) {
		$src, $dest = $line -split "`t", 2
		Link-Dotfile $src $dest
	}
}

# gpg.ssh.program names a path under the profile, so it goes in the untracked
# ~/.gitconfig.local rather than .gitconfig.windows.
Invoke-Step 'Pointing git at 1Password''s signer' {
	# The direct installer puts it under app\8; the Microsoft Store (MSIX)
	# install keeps it in a versioned WindowsApps folder that moves on every
	# update, but exposes a stable app execution alias.
	$signer = @(
		(Join-Path $env:LOCALAPPDATA '1Password\app\8\op-ssh-sign.exe'),
		(Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\op-ssh-sign.exe')
	) | Where-Object { Test-Path $_ } | Select-Object -First 1
	if ($signer) {
		git config --file (Join-Path $HomeDir '.gitconfig.local') gpg.ssh.program ($signer -replace '\\', '/')
	} else {
		Write-Warning "op-ssh-sign.exe not found; commits won't sign until 1Password is installed."
	}
}

# Claude Code replaces settings.json when it saves, so a symlink wouldn't
# survive. Merge the repo's keys over the local file instead, as the playbook
# does: jq's * merges objects recursively and replaces arrays, the same as
# Ansible's combine(recursive=true), and keys only set locally stay.
Invoke-Step 'Merging Claude Code settings' {
	$claudeDir = Join-Path $HomeDir '.claude'
	$settings = Join-Path $claudeDir 'settings.json'
	New-Item -ItemType Directory -Force -Path $claudeDir | Out-Null
	if (-not (Test-Path $settings)) { [IO.File]::WriteAllText($settings, '{}') }
	$merged = jq -s '.[0] * .[1]' $settings (Join-Path $Repo 'claude\settings.json')
	if ($LASTEXITCODE -ne 0) { throw 'jq failed to merge settings.json' }
	# UTF-8 without a BOM: Set-Content -Encoding utf8 in 5.1 writes one.
	[IO.File]::WriteAllText($settings, (($merged -join "`n") + "`n"), (New-Object Text.UTF8Encoding $false))

	if (Test-Command 'claude') {
		$marketplaces = jq -r '.extraKnownMarketplaces | to_entries[] | [.key, .value.source.repo] | @tsv' (Join-Path $Repo 'claude\settings.json')
		foreach ($line in $marketplaces) {
			$name, $repoName = $line -split "`t", 2
			if (-not (Test-Path (Join-Path $claudeDir "plugins\marketplaces\$name"))) {
				claude plugin marketplace add $repoName
				if ($LASTEXITCODE -ne 0) { throw "claude plugin marketplace add $repoName exited $LASTEXITCODE" }
			}
		}
	}
}

# writing-style is private, so it needs gh's login; skip quietly without it.
Invoke-Step 'Linking the writing-style skill' {
	if (-not (Test-Command 'gh')) { Write-Warning 'gh not installed; skipping writing-style.'; return }
	if (-not (Test-NativeSuccess gh auth status)) { Write-Warning 'gh not signed in (gh auth login); skipping writing-style.'; return }
	$clone = Join-Path $HomeDir 'projects\writing-style'
	if (Test-Path (Join-Path $clone '.git')) {
		git -C $clone pull --ff-only --quiet
	} else {
		New-Item -ItemType Directory -Force -Path (Split-Path -Parent $clone) | Out-Null
		gh repo clone benbalter/writing-style $clone -- --quiet
	}
	$link = Join-Path $HomeDir '.claude\skills\writing-style'
	if (-not (Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue)) {
		New-Symlink $link $clone
	}
}

# config.yml's windows_registry: per-user privacy settings, no admin needed.
# script/doctor runs the same script without -Apply to check them.
Invoke-Step 'Applying the privacy baseline' {
	& (Join-Path $PSScriptRoot 'baseline.ps1') -Apply
}

# mise's shims are how its Python, Node and Ruby reach a new terminal, and
# winget doesn't put them on PATH. They go first in the user PATH: Windows'
# own WindowsApps folder holds python.exe and python3.exe stubs that open the
# Microsoft Store, and with it ahead, `python` never reached mise's 3.15.
# Written to the registry as REG_EXPAND_SZ (.NET's SetEnvironmentVariable
# would flatten any %VAR% entries to REG_SZ), then broadcast so Explorer and
# the terminals it starts see the change without a sign-out.
function Set-MiseShimsFirst {
	$shims = Join-Path $env:LOCALAPPDATA 'mise\shims'
	$key = Get-Item 'HKCU:\Environment'
	$raw = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
	$rest = @($raw -split ';' | Where-Object { $_ -and ([Environment]::ExpandEnvironmentVariables($_) -ne $shims) })
	$new = (@($shims) + $rest) -join ';'
	if ($new -eq $raw) { Write-Host '    mise shims already first in PATH'; return }
	Set-ItemProperty -Path 'HKCU:\Environment' -Name Path -Value $new -Type ExpandString
	if (-not ('Dotfiles.Env' -as [type])) {
		Add-Type -Namespace Dotfiles -Name Env -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern System.IntPtr SendMessageTimeout(System.IntPtr hWnd, uint Msg, System.UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out System.UIntPtr lpdwResult);
'@
	}
	$result = [UIntPtr]::Zero
	# HWND_BROADCAST, WM_SETTINGCHANGE, SMTO_ABORTIFHUNG, 5 seconds.
	[Dotfiles.Env]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result) | Out-Null
	$env:Path = "$shims;$env:Path"
	Write-Host "    put $shims first in the user PATH"
}

# Some of config.toml's tools may not build on Windows; report, don't stop.
if (Test-Command 'mise') {
	Invoke-Step 'Putting mise shims on PATH' { Set-MiseShimsFirst }
	Invoke-Step 'Installing mise tools' {
		mise install
		if ($LASTEXITCODE -ne 0) { throw "mise install exited $LASTEXITCODE" }
	}
}

if ($Failed.Count) {
	Write-Host "==> Failed: $($Failed -join ', ')" -ForegroundColor Red
	exit 1
}
Write-Step 'Done'
