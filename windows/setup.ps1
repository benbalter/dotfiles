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

# Write-Utf8File PATH TEXT: UTF-8 without a BOM. Set-Content -Encoding utf8
# in 5.1 writes one, which jq and Windows Terminal both reject.
function Write-Utf8File([string]$Path, [string]$Text) {
	[IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

# A machine-wide AllSigned policy refused every unsigned script, the profile
# below included. RemoteSigned for this user is what Windows' "For
# developers" PowerShell toggle sets: local scripts run, and downloaded ones
# still need a signature. CurrentUser outranks LocalMachine, and needs no
# admin.
Invoke-Step 'Letting local PowerShell scripts run' {
	if ((Get-ExecutionPolicy -Scope CurrentUser) -ne 'RemoteSigned') {
		# When this script itself runs under -ExecutionPolicy Bypass, the
		# setting saves but Set-ExecutionPolicy still throws to say the
		# Process scope outranks it. So check what was saved instead.
		try { Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force } catch { Write-Verbose $_ }
		if ((Get-ExecutionPolicy -Scope CurrentUser) -ne 'RemoteSigned') { throw 'could not set the CurrentUser execution policy' }
		Write-Host '    CurrentUser execution policy set to RemoteSigned'
	}
}

# Documents, where $PROFILE lives, is redirected into OneDrive, which syncs a
# symlink as a copy. So each profile is a one-line stub that dot-sources
# windows/profile.ps1, for both Windows PowerShell 5.1 and PowerShell 7.
Invoke-Step 'Writing the PowerShell profile stubs' {
	$docs = [Environment]::GetFolderPath('MyDocuments')
	$stub = ". '$(Join-Path $Repo 'windows\profile.ps1')'`r`n"
	foreach ($dir in 'WindowsPowerShell', 'PowerShell') {
		$profilePath = Join-Path $docs "$dir\Microsoft.PowerShell_profile.ps1"
		if ((Test-Path $profilePath) -and ([IO.File]::ReadAllText($profilePath) -eq $stub)) { continue }
		New-Item -ItemType Directory -Force -Path (Split-Path -Parent $profilePath) | Out-Null
		if (Test-Path $profilePath) {
			$bak = "$profilePath.bak"
			if (Test-Path $bak) { $bak = "$bak.$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())" }
			Write-Host "    Backing up $profilePath to $bak"
			Move-Item -LiteralPath $profilePath -Destination $bak
		}
		Write-Utf8File $profilePath $stub
		Write-Host "    wrote $profilePath"
	}
}

# Installers and winget upgrades keep adding desktop shortcuts; everything
# they point to is in Start. script/update runs the same script nightly.
Invoke-Step 'Clearing desktop shortcuts' {
	& (Join-Path $PSScriptRoot 'clean-desktop.ps1')
}

# Ghostty's font. Not in winget, so it comes from the Nerd Fonts release and
# installs per-user (no admin): the files under LOCALAPPDATA, registered in
# HKCU. The whole Hack family, since VS Code's settings name "Hack Nerd
# Font" and the terminal "Hack Nerd Font Mono".
Invoke-Step 'Installing Hack Nerd Font' {
	$fontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
	if (Test-Path (Join-Path $fontDir 'HackNerdFontMono-Regular.ttf')) { Write-Host '    already installed'; return }
	$tmp = Join-Path $env:TEMP "hack-nerd-font-$([guid]::NewGuid())"
	New-Item -ItemType Directory -Force -Path $tmp, $fontDir | Out-Null
	try {
		$zip = Join-Path $tmp 'Hack.zip'
		[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
		Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/Hack.zip' -OutFile $zip
		Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'x') -Force
		$regKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
		if (-not (Test-Path $regKey)) { New-Item -Path $regKey -Force | Out-Null }
		foreach ($ttf in Get-ChildItem (Join-Path $tmp 'x') -Filter '*.ttf' -Recurse) {
			$dest = Join-Path $fontDir $ttf.Name
			Copy-Item -LiteralPath $ttf.FullName -Destination $dest -Force
			New-ItemProperty -Path $regKey -Name "$($ttf.BaseName) (TrueType)" -Value $dest -PropertyType String -Force | Out-Null
		}
		Write-Host '    installed; apps already open pick it up after a restart'
	} finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}

# windows/terminal.json over Windows Terminal's own settings.json, plus the
# Catppuccin schemes generated from the Ghostty theme files, so both
# terminals share one palette. Merged rather than linked because Terminal
# rewrites the file; jq's * keeps every key only set locally (its profile
# list). The jq filter lives in a file: 5.1 strips embedded double quotes
# from native arguments.
Invoke-Step 'Configuring Windows Terminal' {
	$settings = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
	if (-not (Test-Path (Split-Path -Parent $settings))) { Write-Warning 'Windows Terminal not installed; skipping.'; return }
	if (-not (Test-Path $settings)) { Write-Utf8File $settings '{}' }
	$names = 'black', 'red', 'green', 'yellow', 'blue', 'purple', 'cyan', 'white',
	'brightBlack', 'brightRed', 'brightGreen', 'brightYellow', 'brightBlue', 'brightPurple', 'brightCyan', 'brightWhite'
	$keys = @{ 'background' = 'background'; 'foreground' = 'foreground'; 'cursor-color' = 'cursorColor'; 'selection-background' = 'selectionBackground' }
	$themes = Join-Path $Repo 'Library\Application Support\com.mitchellh.ghostty\themes'
	$schemes = foreach ($file in Get-ChildItem $themes -Filter 'catppuccin-*.conf') {
		$scheme = [ordered]@{ name = (Get-Culture).TextInfo.ToTitleCase(($file.BaseName -replace '-', ' ')) }
		foreach ($line in Get-Content $file.FullName) {
			if ($line -match '^palette\s*=\s*(\d+)=#?([0-9a-fA-F]{6})') { $scheme[$names[[int]$Matches[1]]] = "#$($Matches[2])" }
			elseif ($line -match '^([a-z-]+)\s*=\s*#?([0-9a-fA-F]{6})\s*$' -and $keys.ContainsKey($Matches[1])) { $scheme[$keys[$Matches[1]]] = "#$($Matches[2])" }
		}
		[pscustomobject]$scheme
	}
	$tmp = Join-Path $env:TEMP "wt-$([guid]::NewGuid())"
	New-Item -ItemType Directory -Force -Path $tmp | Out-Null
	try {
		$schemesFile = Join-Path $tmp 'schemes.json'
		Write-Utf8File $schemesFile (ConvertTo-Json -InputObject @($schemes) -Depth 3)
		$filter = Join-Path $tmp 'merge.jq'
		Write-Utf8File $filter '(.[0] * (.[1] | del(.["$comment"]))) | .schemes = ([(.schemes // [])[] | select(.name as $n | ($new[0] | map(.name) | index($n)) == null)] + $new[0])'
		$merged = jq -s --slurpfile new $schemesFile -f $filter $settings (Join-Path $Repo 'windows\terminal.json')
		if ($LASTEXITCODE -ne 0) { throw 'jq failed to merge Windows Terminal settings (does settings.json have comments?)' }
		$text = ($merged -join "`n") + "`n"
		if ($text -ne [IO.File]::ReadAllText($settings)) {
			Copy-Item -LiteralPath $settings -Destination "$settings.bak" -Force
			Write-Utf8File $settings $text
			Write-Host '    merged windows/terminal.json and the Catppuccin schemes'
		}
	} finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}

# G-Helper (ASUS laptops, from winget.json) keeps its settings in a JSON
# file it rewrites, so windows/ghelper.json's keys are merged in, like
# terminal.json. It's stopped first so it can't write its in-memory copy
# over the merge, then restarted. The sign-in task is the one G-Helper's own
# "Run on startup" creates (Startup.cs: GHelper_<SID>, at logon, no admin),
# so its checkbox shows it as on.
Invoke-Step 'Configuring G-Helper' {
	$exe = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages') -Recurse -Filter 'ghelper.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
	if (-not $exe) { Write-Host '    not installed; skipping'; return }
	$dir = Join-Path $env:APPDATA 'GHelper'
	$config = Join-Path $dir 'config.json'
	New-Item -ItemType Directory -Force -Path $dir | Out-Null
	if (-not (Test-Path $config)) { Write-Utf8File $config '{}' }
	$tmp = Join-Path $env:TEMP "ghelper-$([guid]::NewGuid()).jq"
	try {
		Write-Utf8File $tmp '.[0] * (.[1] | del(.["$comment"]))'
		$merged = jq -s -f $tmp $config (Join-Path $Repo 'windows\ghelper.json')
		if ($LASTEXITCODE -ne 0) { throw 'jq failed to merge the G-Helper config' }
	} finally { Remove-Item -Force $tmp -ErrorAction SilentlyContinue }
	$text = ($merged -join "`n") + "`n"
	if ((jq -S . $config | Out-String) -ne ($text | jq -S . | Out-String)) {
		Get-Process ghelper -ErrorAction SilentlyContinue | Stop-Process -Force
		Start-Sleep -Seconds 1
		Write-Utf8File $config $text
		Write-Host '    merged windows/ghelper.json'
	}
	$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
	$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
	if (-not (Get-ScheduledTask -TaskName "GHelper_$sid" -ErrorAction SilentlyContinue)) {
		$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
		$trigger.Delay = 'PT1S'
		$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
		$taskSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
		Register-ScheduledTask -TaskName "GHelper_$sid" -Action (New-ScheduledTaskAction -Execute $exe.FullName) -Trigger $trigger -Principal $principal -Settings $taskSettings -Force | Out-Null
		Write-Host '    starts at sign-in'
	}
	if (-not (Get-Process ghelper -ErrorAction SilentlyContinue)) { Start-Process $exe.FullName }
}

# The Brewfile's vscode lines, through the same helper script/update uses, so
# one list (and one installer) serves both.
Invoke-Step 'Installing VS Code extensions' {
	$bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
	if (-not (Test-Command 'code')) { Write-Warning 'VS Code not on PATH; skipping.'; return }
	& $bash -c '. "$1/lib/profile" && dotfiles_vscode_extensions "$1"' bash ($Repo -replace '\\', '/')
	if ($LASTEXITCODE -ne 0) { throw "installing extensions exited $LASTEXITCODE" }
}

# The nightly `up`, like the Mac's launch agent: Git Bash runs script/update,
# appending to a log. Only on AC power and after ten idle minutes, so it
# never starts winget upgrades mid-game or drains the battery, and it runs
# at the next chance when the laptop was asleep at 3 a.m. conhost --headless
# keeps a console window from flashing up. Per-user, so no admin.
Invoke-Step 'Scheduling the nightly update' {
	$bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
	$command = 'mkdir -p "$HOME/.local/state/dotfiles" && exec "$HOME/.files/script/update" >>"$HOME/.local/state/dotfiles/update.log" 2>&1'
	$action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless `"$bash`" -lc '$command'"
	$trigger = New-ScheduledTaskTrigger -Daily -At 3am
	$taskSettings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfIdle -IdleDuration (New-TimeSpan -Minutes 10) -IdleWaitTimeout (New-TimeSpan -Hours 4) -ExecutionTimeLimit (New-TimeSpan -Hours 2)
	Register-ScheduledTask -TaskName 'dotfiles update' -Description 'Nightly script/update from ~/.files (windows/setup.ps1)' -Action $action -Trigger $trigger -Settings $taskSettings -Force | Out-Null
	Write-Host '    daily at 3 a.m., on AC power and idle'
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
