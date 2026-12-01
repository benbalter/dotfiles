#!/usr/bin/env bats
# Test script/update headless (nightly launchd) and from a terminal, with every
# external command stubbed out, so nothing is actually upgraded.
# shellcheck disable=SC2016 # stub bodies expand when they run, not here
# shellcheck disable=SC2030,SC2031 # each test extends STUBS for itself alone

load test_helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

setup() {
	FAKE_ROOT="$(mktemp -d)"
	STUB_BIN="$FAKE_ROOT/stub-bin"
	LOG="$FAKE_ROOT/calls.log"
	mkdir -p "$STUB_BIN" "$FAKE_ROOT/env/bin" "$FAKE_ROOT/script"
	: >"$LOG"

	# script/update prepends /opt/homebrew/bin, /opt/workbrew/bin and the mise
	# shims to PATH whenever they exist, which would put the host's real brew
	# ahead of any PATH stub. So stub those commands as shell functions (which
	# win over PATH), and source the script into the shell that defines them.
	STUBS='
		for cmd in brew defaults sudo mas mise npm bundle mole git gh zsh tldr softwareupdate; do
			eval "$cmd() { echo \"$cmd \$*\" >>\"\$LOG\"; return \$STUB_STATUS; }"
		done
		uname() { echo "${UNAME:-Darwin}"; }
		claude() {
			echo "claude $*" >>"$LOG"
			[ "$*" != "plugin list --json" ] ||
				echo "[{\"id\":\"on@market\",\"enabled\":true},{\"id\":\"off@market\",\"enabled\":false},{\"id\":\"core@builtin\",\"enabled\":true}]"
			return $STUB_STATUS
		}
	'

	# The venv's commands (hyphenated ansible-galaxy can't be a POSIX function)
	# come from a fake activate that puts PATH stubs first, after the prepends.
	for cmd in ansible-galaxy ansible-playbook uv pip; do
		printf '#!/bin/sh\necho "%s $*" >>"$LOG"\nexit "$STUB_STATUS"\n' "$cmd" >"$STUB_BIN/$cmd"
		chmod +x "$STUB_BIN/$cmd"
	done
	printf 'PATH="%s:$PATH"\ndeactivate() { :; }\n' "$STUB_BIN" >"$FAKE_ROOT/env/bin/activate"

	# Interactive-only steps must never run headless; log it if they do.
	printf '#!/bin/sh\necho "audit-casks $*" >>"$LOG"\n' >"$FAKE_ROOT/script/audit-casks"
	chmod +x "$FAKE_ROOT/script/audit-casks"
	printf '#!/bin/sh\necho "script/ansible $*" >>"$LOG"\n' >"$FAKE_ROOT/script/ansible"
	chmod +x "$FAKE_ROOT/script/ansible"
	printf '#!/bin/sh\n' >"$FAKE_ROOT/script/blocking-io"
	chmod +x "$FAKE_ROOT/script/blocking-io"

	# HOME points into the sandbox so the lock, the log and
	# oh-my-zsh resolve there and never touch the real ones.
	mkdir -p "$FAKE_ROOT/.oh-my-zsh/tools"
	: >"$FAKE_ROOT/.oh-my-zsh/tools/upgrade.sh"

	export LOG
}

teardown() {
	rm -rf "$FAKE_ROOT"
}

run_update() {
	# `run` captures stdout, so [ -t 1 ] is false: the headless nightly path.
	run env -u ZSH -u XDG_CACHE_HOME -u XDG_STATE_HOME HOME="$FAKE_ROOT" DOTFILES_ROOT="$FAKE_ROOT" \
		LOG="$LOG" STUB_STATUS="$1" STUBS="$STUBS" \
		sh -c 'eval "$STUBS"; . "$0"' "$REPO_ROOT/script/update"
}

run_update_tty() {
	# Under a pseudo-terminal, [ -t 1 ] is true: the path a manual `up` takes.
	# DOTFILES_UPDATE_PULLED skips the self-update pull, which needs a real repo.
	run env -u ZSH -u XDG_CACHE_HOME -u XDG_STATE_HOME HOME="$FAKE_ROOT" DOTFILES_ROOT="$FAKE_ROOT" \
		LOG="$LOG" STUB_STATUS="$1" STUBS="$STUBS" DOTFILES_UPDATE_PULLED=1 \
		python3 -c 'import pty, sys; sys.exit(pty.spawn(sys.argv[1:]) >> 8)' \
		sh -c 'eval "$STUBS"; . "$0"' "$REPO_ROOT/script/update"
}

assert_called() {
	grep -qxF "$1" "$LOG" || fail "expected call '$1'; got:$(printf '\n%s' "$(cat "$LOG")")"
}

refute_called() {
	! grep -qE "$1" "$LOG" || fail "unexpected call matching '$1'; got:$(printf '\n%s' "$(cat "$LOG")")"
}

@test "update runs every step even when each one fails" {
	# One failing step used to abort the rest under set -e (e.g. mas upgrade
	# skipping mise, npm, gems and the Ansible roles).
	run_update 1
	[ "$status" -eq 1 ] || fail "update exited $status: $output"
	assert_called "brew update"
	assert_called "brew upgrade --formula"
	assert_called "brew bundle install --no-upgrade"
	assert_called "brew autoremove"
	assert_called "brew cleanup"
	assert_called "mise upgrade"
	assert_called "claude plugin marketplace update"
	assert_called "claude plugin update on@market"
	# Listing the plugins failed too, and is reported like any other step.
	echo "$output" | grep -q 'claude plugin list --json' || fail "plugin list failure not reported: $output"
	assert_called "npm ci"
	assert_called "bundle install"
	assert_called "uv pip install --upgrade -r requirements.txt"
	assert_called "ansible-galaxy collection install -r requirements.yml"
	assert_called "zsh $FAKE_ROOT/.oh-my-zsh/tools/upgrade.sh -v minimal"
	assert_called "tldr --update"
	assert_called "softwareupdate --list"
}

@test "update reports failed steps and exits nonzero" {
	# Tolerating failures used to mean always exiting 0, so launchctl and
	# script/doctor never saw a broken nightly run.
	run_update 1
	[ "$status" -eq 1 ] || fail "update exited $status: $output"
	case "$output" in
		*"Failed steps:"*"brew update"*"tldr --update"*) ;;
		*) fail "expected a failed-step summary; got: $output" ;;
	esac
	# script/doctor reads failures from here, not the log.
	status_file="$FAKE_ROOT/.local/state/dotfiles/update-status"
	grep -qx "failed=brew update" "$status_file" || fail "$(cat "$status_file")"
	grep -q "^finished=" "$status_file" || fail "$(cat "$status_file")"
}

@test "update exits 0 with no failure summary when every step succeeds" {
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	case "$output" in
		*"Failed steps"*) fail "unexpected failure summary: $output" ;;
	esac
	status_file="$FAKE_ROOT/.local/state/dotfiles/update-status"
	grep -q "^finished=" "$status_file" || fail "$(cat "$status_file")"
	! grep -q "^failed=" "$status_file" || fail "$(cat "$status_file")"
	# Each step's duration is recorded, for finding the slow ones.
	grep -qE "^step=[0-9]+ brew update$" "$status_file" || fail "$(cat "$status_file")"
}

@test "update trims the same log the launchd job writes" {
	plist="$REPO_ROOT/Library/LaunchAgents/com.balter.ben.update.plist"
	grep -qF '>>"$HOME/Library/Logs/dotfiles-update.log"' "$plist" ||
		fail "plist log path changed; update UPDATE_LOG in script/update to match"
	grep -qF 'UPDATE_LOG="${DOTFILES_UPDATE_LOG:-$HOME/Library/Logs/dotfiles-update.log}"' \
		"$REPO_ROOT/script/update" || fail "script/update's log path drifted from the plist"
}

@test "launch agents don't hardcode a home directory" {
	# launchd doesn't expand ~ or $HOME, so a literal /Users/<name> path only
	# works under that one account name; the agents expand $HOME through sh.
	for plist in "$REPO_ROOT"/Library/LaunchAgents/*.plist; do
		# Anywhere in the file, comments included: the repo is public, and a
		# comment naming the old path still names the account.
		! grep -n '/Users/' "$plist" || fail "${plist##*/} hardcodes a home directory"
		if command -v plutil >/dev/null; then
			plutil -lint -s "$plist" || fail "${plist##*/} is not a valid plist"
		fi
	done
}

@test "update skips when another run holds the lock" {
	# launchd runs a missed midnight job on wake, on top of a manual `up`.
	mkdir -p "$FAKE_ROOT/.cache/dotfiles-update.lock"
	echo "$$" >"$FAKE_ROOT/.cache/dotfiles-update.lock/pid"
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	[ ! -s "$LOG" ] || fail "expected no steps to run; got:$(printf '\n%s' "$(cat "$LOG")")"
}

@test "update reclaims a lock left by a dead run and releases it" {
	sh -c 'exit 0' &
	dead=$!
	wait "$dead"
	mkdir -p "$FAKE_ROOT/.cache/dotfiles-update.lock"
	echo "$dead" >"$FAKE_ROOT/.cache/dotfiles-update.lock/pid"
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	assert_called "brew update"
	[ ! -e "$FAKE_ROOT/.cache/dotfiles-update.lock" ] || fail "lock not released"
}

@test "headless update trims a long log to its tail" {
	mkdir -p "$FAKE_ROOT/Library/Logs"
	log="$FAKE_ROOT/Library/Logs/dotfiles-update.log"
	seq 1 10001 >"$log"
	run_update 0
	[ "$(wc -l <"$log" | tr -d ' ')" -eq 5000 ] || fail "log has $(wc -l <"$log") lines"
	[ "$(tail -n 1 "$log")" = 10001 ] || fail "log lost its newest line"
}

@test "headless update leaves a short log alone" {
	mkdir -p "$FAKE_ROOT/Library/Logs"
	log="$FAKE_ROOT/Library/Logs/dotfiles-update.log"
	seq 1 100 >"$log"
	run_update 0
	[ "$(wc -l <"$log" | tr -d ' ')" -eq 100 ] || fail "log has $(wc -l <"$log") lines"
}

@test "headless update skips interactive-only steps" {
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	# Cask upgrades need a GUI session and sudo; formula-only when headless.
	refute_called '^brew upgrade$'
	# Edits the tracked Brewfile; needs a human to review.
	refute_called '^audit-casks'
	# May prompt for sudo.
	refute_called '^mole'
	# A pull that needs auth or conflicts has no one to see it.
	refute_called '^git'
	# Can hang on an App Store sign-in and hold the lock.
	refute_called '^mas'
}

@test "update skips Homebrew on Linux" {
	# The Brewfile is macOS-only; install.sh doesn't install Homebrew on Linux.
	UNAME=Linux run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	refute_called '^brew'
	assert_called "mise upgrade"
}

@test "update never rewrites package-lock.json" {
	run_update 0
	refute_called '^npm (update|install)'
}

@test "update never rewrites Gemfile.lock" {
	run_update 0
	refute_called '^bundle update'
}

@test "headless update skips installing casks and App Store apps" {
	# A new cask can want sudo, and mas can hang on an App Store sign-in while
	# holding the update lock, so the nightly bundle install leaves both out.
	cat >"$FAKE_ROOT/Brewfile" <<-'BREWFILE'
		brew 'jq'
		cask 'foo'
		cask 'bar', greedy: true
		mas 'Baz', id: 1_234
	BREWFILE
	STUBS="$STUBS"'
		brew() {
			echo "brew $*" >>"$LOG"
			[ "$1" != bundle ] || echo "skip casks=$HOMEBREW_BUNDLE_CASK_SKIP mas=$HOMEBREW_BUNDLE_MAS_SKIP" >>"$LOG"
			return $STUB_STATUS
		}
	'
	run_update 0
	grep -qE '^skip casks=foo bar +mas=1234 *$' "$LOG" || fail "$(cat "$LOG")"
}

@test "update tells Homebrew not to ask before upgrading" {
	# Homebrew asks y/N before upgrading by default, stalling interactive runs.
	STUBS="$STUBS"'
		brew() { echo "brew $*${HOMEBREW_NO_ASK:+ (no-ask)}" >>"$LOG"; return $STUB_STATUS; }
	'
	run_update 0
	grep -q '^brew upgrade.* (no-ask)$' "$LOG" || fail "brew upgrade ran without HOMEBREW_NO_ASK: $(cat "$LOG")"
	# The interactive run is the one that actually stopped at the prompt.
	: >"$LOG"
	run_update_tty 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	grep -qxF 'brew upgrade (no-ask)' "$LOG" || fail "interactive brew upgrade ran without HOMEBREW_NO_ASK: $(cat "$LOG")"
}

@test "update updates only enabled Claude Code plugins" {
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	assert_called "claude plugin marketplace update"
	assert_called "claude plugin update on@market"
	refute_called '^claude plugin update off@market'
	# Built-ins ship inside Claude Code; updating one fails, so every up exited 1.
	refute_called '^claude plugin update core@builtin'
}

@test "update clones the writing-style skill when it's missing" {
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	assert_called "gh repo clone benbalter/writing-style $FAKE_ROOT/projects/writing-style"
	refute_called "pull --ff-only"
}

@test "update pulls a clean writing-style clone and links it as a skill" {
	mkdir -p "$FAKE_ROOT/projects/writing-style/.git"
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	assert_called "git -C $FAKE_ROOT/projects/writing-style pull --ff-only"
	refute_called "^gh repo clone"
	[ "$(readlink "$FAKE_ROOT/.claude/skills/writing-style")" = "$FAKE_ROOT/projects/writing-style" ] ||
		fail "skill not linked: $(ls -la "$FAKE_ROOT/.claude/skills" 2>&1)"
}

@test "update leaves a dirty writing-style clone alone" {
	mkdir -p "$FAKE_ROOT/projects/writing-style/.git"
	# git diff --quiet exits 1 on a dirty tree; every other stubbed call succeeds.
	STUBS="$STUBS"'
		git() { echo "git $*" >>"$LOG"; case "$*" in *"diff --quiet"*) return 1 ;; esac; return 0; }
	'
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	refute_called "writing-style pull"
}

@test "interactive update runs the terminal-only steps" {
	run_update_tty 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	# Casks upgrade too, not just formulae.
	assert_called "brew upgrade"
	refute_called '^brew upgrade --formula'
	assert_called "audit-casks --comment"
	assert_called "mas upgrade"
	assert_called "mole clean"
	# Re-applies defaults and security settings, but not app preferences.
	# Through script/ansible, which asks for the sudo password only when
	# there's a terminal to ask in.
	assert_called "script/ansible --tags defaults,security --skip-tags app-preferences"
	refute_called '^ansible-playbook'
	# The sudo prompt comes first, not 20 minutes in after the brew work.
	ansible_line=$(grep -n '^script/ansible' "$LOG" | head -1 | cut -d: -f1)
	brew_line=$(grep -n '^brew update' "$LOG" | head -1 | cut -d: -f1)
	[ "$ansible_line" -lt "$brew_line" ] || fail "script/ansible ran after brew update:$(printf '\n%s' "$(cat "$LOG")")"
}

@test "update after script/setup skips what setup just did" {
	DOTFILES_SETUP_RAN=1 run_update_tty 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	refute_called '^script/ansible'
	refute_called '^brew bundle install'
	refute_called '^uv pip install'
	refute_called '^ansible-galaxy'
	assert_called "brew update"
}

@test "headless update doesn't re-apply the playbook" {
	run_update 0
	[ "$status" -eq 0 ] || fail "update exited $status: $output"
	refute_called '^ansible-playbook'
	refute_called '^script/ansible'
}
