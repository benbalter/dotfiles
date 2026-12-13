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
if (Get-Module -ListAvailable PSReadLine) {
	Set-PSReadLineOption -PredictionSource History -PredictionViewStyle InlineView -ErrorAction SilentlyContinue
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

# The dotfiles' own scripts are POSIX sh, so they run through Git Bash.
$gitBash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
function up { & $gitBash "$env:DOTFILES_ROOT/script/update" @args }
function setup { & $gitBash "$env:DOTFILES_ROOT/script/setup" @args }
function apply { & $gitBash "$env:DOTFILES_ROOT/script/setup" @args }
function doctor { & $gitBash "$env:DOTFILES_ROOT/script/doctor" @args }

function p { Set-Location (Join-Path $HOME 'projects') }
function c { claude @args }
function myip { (Invoke-RestMethod https://icanhazip.com).Trim() }
function server { python -m http.server @args }

# Per-machine additions that shouldn't be in this public repo, like
# ~/.zshrc.local.
$local = Join-Path $HOME '.profile.local.ps1'
if (Test-Path $local) { . $local }
