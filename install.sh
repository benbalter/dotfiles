#!/bin/sh
# Codespaces-compatible dotfiles installer
# On macOS, delegates to the full Ansible-based setup via script/setup. On
# Linux (Codespaces, devcontainers), symlinks dotfiles to $HOME and sets up
# the shell; the playbook is macOS-only.

set -eu
# shellcheck disable=SC3040
(set -o pipefail) 2>/dev/null && set -o pipefail || true

DOTFILES_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ "$(uname)" = "Darwin" ]; then
	exec "$DOTFILES_DIR/script/setup"
fi

# Git Bash on Windows: script/setup hands off to windows/setup.ps1. The Linux
# path below would link zsh config and run chsh, neither of which applies.
case $(uname) in
	MINGW* | MSYS* | CYGWIN*) exec "$DOTFILES_DIR/script/setup" ;;
esac

# --- Linux / Codespaces setup ---

# link <repo path> [<path under $HOME>]: symlink a repo file into $HOME,
# creating its parent directory and first moving any real file there aside (to
# .bak, or .bak.<epoch> if a .bak already exists) so a plain `ln -sf` never
# silently destroys it.
link() {
	src="$DOTFILES_DIR/$1"
	dest="$HOME/${2:-$1}"
	[ -e "$src" ] || return 0
	mkdir -p "$(dirname "$dest")"
	if [ -e "$dest" ] && [ ! -L "$dest" ]; then
		bak="$dest.bak"
		[ ! -e "$bak" ] || bak="$bak.$(date +%s)"
		echo "Backing up $dest to $bak"
		mv "$dest" "$bak"
	fi
	ln -sfn "$src" "$dest"
}

# Symlink dotfiles
for file in \
	.default-gems .digrc .gemrc .gitconfig .hushlogin \
	.npmrc .remarkrc .ripgreprc .yamllint .zprofile .zshenv .zshrc; do
	link "$file"
done

# link() creates parent directories. ~/.gnupg is made here so it can be
# locked down before anything is linked into it.
mkdir -p "$HOME/.gnupg"
# gpg warns "unsafe permissions on homedir" unless ~/.gnupg is private
# (config.yml's private_directories does the same for the playbook).
chmod 700 "$HOME/.gnupg"
for file in \
	.bundle/config .gnupg/gpg.conf .config/mise/config.toml .config/starship.toml \
	.config/git/attributes .config/git/ignore .config/git/allowed_signers \
	.config/bat/config \
	.config/opencode/opencode.json \
	.config/opencode/plugins/claude-code.ts; do
	link "$file"
done
link claude/CLAUDE.md .claude/CLAUDE.md
link claude/preferences.md .claude/rules/preferences.md
link claude/commands .claude/commands
link claude/CLAUDE.md .config/opencode/AGENTS.md
# OpenCode's plan agent writes to ~/.opencode/plan; share Claude Code's plans
# folder instead (the playbook does the same on macOS).
mkdir -p "$HOME/.claude/plans"
if [ -e "$HOME/.opencode/plan" ] && [ ! -L "$HOME/.opencode/plan" ]; then
	mv "$HOME/.opencode/plan" "$HOME/.opencode/plan.bak.$(date +%s)"
fi
mkdir -p "$HOME/.opencode"
ln -sfn "$HOME/.claude/plans" "$HOME/.opencode/plan"
link claude/skills/credit-contributors .claude/skills/credit-contributors
link claude/skills/draft-for-paste .claude/skills/draft-for-paste
link claude/skills/product-management .claude/skills/product-management
link claude/skills/media-privacy-pass .claude/skills/media-privacy-pass
link claude/skills/roll-for-initiative .claude/skills/roll-for-initiative
link claude/skills/repo-and-ci-setup .claude/skills/repo-and-ci-setup
link claude/skills/cloudflare-customer .claude/skills/cloudflare-customer
link claude/skills/instruction-review .claude/skills/instruction-review
link claude/bin/voice-check .local/bin/voice-check
link claude/bin/paste-draft .local/bin/paste-draft
link "Library/Application Support/com.mitchellh.ghostty/themes/catppuccin-latte.conf" \
	.config/ghostty/themes/catppuccin-latte.conf
link "Library/Application Support/com.mitchellh.ghostty/themes/catppuccin-mocha.conf" \
	.config/ghostty/themes/catppuccin-mocha.conf

# Skip .gitconfig.macos on Linux: it turns on commit signing through
# 1Password's SSH agent, which a container doesn't have, and would override
# the signing Codespaces configures itself.

# Skip .gnupg/gpg-agent.conf on Linux: it points pinentry-program at
# /opt/homebrew/bin/pinentry-mac, so gpg fails the moment it needs a passphrase.

# Skip .ssh/config on Linux — it contains macOS-specific directives
# (UseKeychain, 1Password IdentityAgent) that break SSH on Linux.
# Codespaces manages its own SSH and credential configuration.

# Codespaces images ship zsh; WSL's Ubuntu doesn't, and without it the chsh
# below is skipped and none of this config ever loads. sudo may prompt here,
# which is fine: WSL runs this from a terminal.
if ! command -v zsh >/dev/null && command -v apt-get >/dev/null; then
	# Update first: a freshly installed distro's package lists can be stale.
	{ sudo apt-get update -q && sudo apt-get install -y -q zsh; } ||
		echo "Warning: could not install zsh" >&2
fi

# On WSL, use Git for Windows' credential manager (Microsoft's documented
# setup), since unlike Codespaces nothing else supplies git credentials. It
# goes in the untracked ~/.gitconfig.local, and never over a helper already set.
if [ -n "${WSL_DISTRO_NAME:-}" ]; then
	gcm="${DOTFILES_WSL_GCM:-/mnt/c/Program Files/Git/mingw64/bin/git-credential-manager.exe}"
	if [ -x "$gcm" ] && ! git config --global --includes --get credential.helper >/dev/null; then
		# Git runs the helper through the shell, so escape the space in "Program Files".
		git config --file "$HOME/.gitconfig.local" credential.helper "$(printf '%s' "$gcm" | sed 's/ /\\ /g')"
	fi
fi

# Install oh-my-zsh if not present
if [ ! -d "$HOME/.oh-my-zsh" ]; then
	git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$HOME/.oh-my-zsh"
fi

# Install essential CLI tools (delta, zoxide, fzf, yq, jq)
if [ "${DOTFILES_SKIP_TOOLS:-}" != "1" ]; then
	"$DOTFILES_DIR/script/install-tools"
fi

# On WSL, merge claude/settings.json into Claude Code's settings, as the
# playbook and windows/setup.ps1 do, so the hooks (guard-bash, the voice
# gate) and status line run there too. Merged, not linked, because Claude
# Code replaces the file when it saves; jq's * keeps keys only set locally.
# Codespaces is left out: its clone isn't at ~/.files, where every hook
# command points, so each hook would fail.
if [ -n "${WSL_DISTRO_NAME:-}" ] && [ "$DOTFILES_DIR" = "$HOME/.files" ]; then
	PATH="$HOME/.local/share/mise/shims:$PATH"
	if command -v jq >/dev/null; then
		settings="$HOME/.claude/settings.json"
		mkdir -p "$HOME/.claude"
		[ -s "$settings" ] || echo '{}' >"$settings"
		merged=$(jq -s '.[0] * .[1]' "$settings" "$DOTFILES_DIR/claude/settings.json")
		printf '%s\n' "$merged" >"$settings"
	else
		echo "Warning: jq not found; Claude Code hooks not set up" >&2
	fi
fi

# Set zsh as default shell if available
if command -v zsh >/dev/null && [ "${SHELL:-}" != "$(command -v zsh)" ]; then
	if ! sudo chsh -s "$(command -v zsh)" "$(whoami)" 2>/dev/null; then
		echo "Warning: could not set zsh as default shell"
	fi
fi
