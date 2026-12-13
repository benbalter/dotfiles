# PowerShell profile for Windows, loaded by the one-line stub setup.ps1 writes
# to $PROFILE. Documents (where $PROFILE lives) is usually redirected into
# OneDrive, which syncs a symlink badly, so the stub dot-sources this file
# instead of linking it. The PowerShell counterpart of .zshrc and lib/aliases:
# the same prompt, jump and git shorthand, not a port of every zsh function.

$env:DOTFILES_ROOT = Split-Path -Parent $PSScriptRoot

# Prompt and directory jumping, as in .zshrc. Each is skipped until winget
# has installed it, so a fresh machine's first shell still starts.
if (Get-Command starship -ErrorAction SilentlyContinue) {
	Invoke-Expression (& starship init powershell --print-full-init | Out-String)
}
if (Get-Command zoxide -ErrorAction SilentlyContinue) {
	Invoke-Expression (& zoxide init powershell | Out-String)
	Set-Alias -Name j -Value z
}

# History-based suggestions as you type, like zsh-autosuggestions.
# Windows PowerShell 5.1 ships PSReadLine 2.0, which predates suggestions,
# and a missing parameter is an error -ErrorAction can't silence.
if (Get-Module -ListAvailable PSReadLine) {
	if ((Get-Command Set-PSReadLineOption).Parameters.ContainsKey('PredictionViewStyle')) {
		Set-PSReadLineOption -PredictionSource History -PredictionViewStyle InlineView
	}
	Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
}

# Git shorthand from lib/aliases. PowerShell's built-in gc, gp, gl and gcm
# aliases outrank functions, so they go first.
foreach ($name in 'gc', 'gp', 'gl', 'gcm') { Remove-Item "Alias:$name" -Force -ErrorAction SilentlyContinue }
function gs { git status @args }
function ga { git add @args }
function gad { git add . }
function gco { git checkout @args }
function gc { git commit @args }
function gcm { git commit -m @args }
function gp { git push @args }
function gd { git diff @args }
function gl { git log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit --date=relative @args }
function gr { gh repo view @args }
function branches { git branch -v }
# Open the current repo in the browser (lib/aliases' gb).
function gb { gh browse @args }
function greset { git reset HEAD --hard; git clean -f -d }
# Delete local branches already merged into the default branch.
function gclean {
	$base = git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>$null
	$base = if ($base) { $base -replace '^origin/', '' } else { 'main' }
	git branch --merged $base | Where-Object { $_ -notmatch '^[*+]' -and $_.Trim() -notin @('main', 'master', $base) } |
		ForEach-Object { git branch -d $_.Trim() }
}
# Clone a repo and cd into it, or pull if it's already here.
function gccd([string]$repo) {
	$dir = [IO.Path]::GetFileNameWithoutExtension(($repo -split '/')[-1])
	if (Test-Path $dir -PathType Container) { Set-Location $dir; git pull }
	else { gh repo clone $repo; if ($?) { Set-Location $dir } }
}

# Modern replacements, as in lib/aliases. PowerShell's own ls and cat
# aliases go first; Get-ChildItem and Get-Content still work by name.
foreach ($name in 'ls', 'cat') { Remove-Item "Alias:$name" -Force -ErrorAction SilentlyContinue }
if (Get-Command eza -ErrorAction SilentlyContinue) {
	function ls { eza --group-directories-first @args }
	function ll { eza -l --git --group-directories-first @args }
	function la { eza -la --git --group-directories-first @args }
	function lt { eza --tree --level=2 @args }
} else { Set-Alias -Name ls -Value Get-ChildItem }
if (Get-Command bat -ErrorAction SilentlyContinue) { function cat { bat --paging=never @args } }
else { Set-Alias -Name cat -Value Get-Content }
function http { xh @args }
function https { xhs @args }

# The dotfiles' own scripts are POSIX sh, so they run through Git Bash.
$gitBash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
function up { & $gitBash "$env:DOTFILES_ROOT/script/update" @args }
function setup { & $gitBash "$env:DOTFILES_ROOT/script/setup" @args }
function apply { & $gitBash "$env:DOTFILES_ROOT/script/setup" @args }
function doctor { & $gitBash "$env:DOTFILES_ROOT/script/doctor" @args }
# A repo's own scripts, as on the Mac. sc is PowerShell's Set-Content alias.
Remove-Item Alias:sc -Force -ErrorAction SilentlyContinue
function sb { & $gitBash script/bootstrap @args }
function sc { & $gitBash script/lint @args }

function p { Set-Location (Join-Path $HOME 'projects') }
function c { claude @args }
function myip { (Invoke-RestMethod https://icanhazip.com).Trim() }
function server { python -m http.server @args }
# Flushing the DNS cache needs admin, like the Mac's sudo.
function flushdns { Start-Process ipconfig.exe -ArgumentList '/flushdns' -Verb RunAs -WindowStyle Hidden }
# The Mac's afk sleeps the display, which locks it; here, lock directly.
function afk { rundll32.exe user32.dll,LockWorkStation }

# Per-machine additions that shouldn't be in this public repo, like
# ~/.zshrc.local.
$local = Join-Path $HOME '.profile.local.ps1'
if (Test-Path $local) { . $local }
