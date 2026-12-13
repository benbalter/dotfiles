#!/usr/bin/env bats
# Test script/doctor's symlink and last-update checks against a fake $HOME
# (the Linux lists, which match what install.sh links).

load test_helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

setup() {
	# The host's backup setup (from its env file, via the shell) mustn't leak
	# into the backup check; tests that want it set it themselves.
	unset DOTFILES_BACKUP_REPOSITORY
	TEST_HOME="$(mktemp -d)"
	STUB_BIN="$(mktemp -d)"
	# Force the Linux lists (and skip launchctl) wherever the suite runs, unless
	# a test sets UNAME=Darwin.
	# shellcheck disable=SC2016 # expands when the stub runs
	printf '#!/bin/sh\necho "${UNAME:-Linux}"\n' >"$STUB_BIN/uname"
	chmod +x "$STUB_BIN/uname"

	# Host-independent launchd, brew and mise. Each prints $<NAME>_OUT and
	# exits $<NAME>_STATUS (default: healthy, silent).
	cat >"$STUB_BIN/launchctl" <<'STUB'
#!/bin/sh
printf '%s\n' "${LAUNCHCTL_OUT-	last exit code = 0}"
exit "${LAUNCHCTL_STATUS:-0}"
STUB
	# `brew tap` lists $BREW_TAPS (default none).
	cat >"$STUB_BIN/brew" <<'STUB'
#!/bin/sh
if [ "$1" = tap ]; then
	[ -z "${BREW_TAPS:-}" ] || printf '%s\n' "$BREW_TAPS"
	exit 0
fi
printf '%s\n' "${BREW_OUT:-}"
exit "${BREW_STATUS:-0}"
STUB
	cat >"$STUB_BIN/mise" <<'STUB'
#!/bin/sh
[ -z "${MISE_OUT:-}" ] || printf '%s\n' "$MISE_OUT"
STUB
	chmod +x "$STUB_BIN/launchctl" "$STUB_BIN/brew" "$STUB_BIN/mise"

	# The macOS security read-backs, healthy unless a test overrides <NAME>_OUT,
	# so UNAME=Darwin tests never depend on the host's settings.
	# shellcheck disable=SC2016 # expands when the stub runs
	stub() { # <VAR prefix> <healthy output> <command>
		printf '#!/bin/sh\nprintf "%%s\\n" "${%s_OUT-%s}"\n' "$1" "$2" >"$STUB_BIN/$3"
		chmod +x "$STUB_BIN/$3"
	}
	stub SPCTL "assessments enabled" spctl
	stub FDESETUP "FileVault is On." fdesetup
	stub SOFTWAREUPDATE "Automatic checking for updates is turned on" softwareupdate
	stub SYSTEM_PROFILER "      Activation Lock Status: Enabled" system_profiler
	stub SHARING "" sharing
	stub PMSET " womp                 1" pmset
	stub PROFILES "Enrolled via DEP: No" profiles
	stub SOCKETFILTERFW "State = 1; stealth mode is on" socketfilterfw
	stub DSMEMBERUTIL "user is not a member of the group" dsmemberutil
	# find serves doctor's other checks too, so only the "home folders
	# private" scan of /Users is stubbed: FIND_USERS_OUT lists loose folders.
	real_find=$(command -v find)
	cat >"$STUB_BIN/find" <<STUB
#!/bin/sh
[ "\$1" = /Users ] || exec "$real_find" "\$@"
[ -z "\${FIND_USERS_OUT:-}" ] || printf '%s\n' "\$FIND_USERS_OUT"
STUB
	chmod +x "$STUB_BIN/find"
	# sysadminctl answers on stderr.
	# shellcheck disable=SC2016 # expands when the stub runs
	printf '#!/bin/sh\nprintf "%%s\\n" "${SYSADMINCTL_OUT-Secure token is ENABLED for user Test}" >&2\n' >"$STUB_BIN/sysadminctl"
	chmod +x "$STUB_BIN/sysadminctl"
	# script/other-users' directory lookups: $DSCL_USERS ("name uid" lines,
	# default none) all with a login shell and not hidden.
	cat >"$STUB_BIN/dscl" <<'STUB'
#!/bin/sh
case "$2" in
list) [ -z "${DSCL_USERS:-}" ] || printf '%s\n' "$DSCL_USERS" ;;
read) [ "$4" = UserShell ] && echo "UserShell: /bin/zsh" || exit 1 ;;
esac
STUB
	chmod +x "$STUB_BIN/dscl"
	echo "auth sufficient pam_tid.so" >"$STUB_BIN/sudo_local"
	echo "auth       include        sudo_local" >"$STUB_BIN/pam_sudo"
	# `defaults read <domain> <key>` answers from defaults.db, a tab-separated
	# copy of config.yml's macos_defaults (so they all match until a test edits
	# it). autoLoginUser isn't in it: reading it fails, as when the key is
	# absent, unless DEFAULTS_STATUS says otherwise. The analytics-sharing
	# keys in macos_security_settings read 0, as on a Mac with sharing off.
	yq -r '(.macos_defaults.system[], .macos_defaults.user[]) | [.domain, .key, .value] | @tsv' \
		"$REPO_ROOT/config.yml" | sed "s|{{ ansible_facts\['user_dir'\] }}|$TEST_HOME|" >"$STUB_BIN/defaults.db"
	# audit-defaults searches this instead of the host's system binaries: every
	# configured key, NUL-separated like a string table, so none look dead.
	yq -r '(.macos_defaults.system[], .macos_defaults.user[]) | .key' "$REPO_ROOT/config.yml" |
		tr '\n' '\0' >"$STUB_BIN/binary"
	cat >"$STUB_BIN/defaults" <<STUB
#!/bin/sh
[ "\$1" != -currentHost ] || shift
[ "\$3" != autoLoginUser ] || exit "\${DEFAULTS_STATUS:-1}"
case "\$2" in */CrashReporter/DiagnosticMessagesHistory) echo 0 && exit 0 ;; esac
awk -F '\t' -v d="\$2" -v k="\$3" '\$1 == d && \$2 == k { print \$3; found = 1 } END { exit !found }' "$STUB_BIN/defaults.db"
STUB
	chmod +x "$STUB_BIN/defaults"

	# Link everything install.sh would.
	while IFS= read -r file; do
		mkdir -p "$(dirname "$TEST_HOME/$file")"
		ln -s "$REPO_ROOT/$file" "$TEST_HOME/$file"
	done < <(yq -r '.dotfiles_files_common[]' "$REPO_ROOT/config.yml")
	while IFS=$'\t' read -r src dest; do
		mkdir -p "$(dirname "$TEST_HOME/$dest")"
		ln -s "$REPO_ROOT/$src" "$TEST_HOME/$dest"
	done < <(yq -r '.dotfile_links_common[] | [.src, .dest] | @tsv' "$REPO_ROOT/config.yml")
}

teardown() {
	rm -rf "$TEST_HOME" "$STUB_BIN"
}

run_doctor() {
	run env HOME="$TEST_HOME" DOTFILES_ROOT="$REPO_ROOT" PATH="$STUB_BIN:$PATH" \
		SOCKETFILTERFW="$STUB_BIN/socketfilterfw" SUDO_LOCAL="$STUB_BIN/sudo_local" \
		PAM_SUDO="$STUB_BIN/pam_sudo" AUDIT_DEFAULTS_BINARIES="$STUB_BIN/binary" \
		"$REPO_ROOT/script/doctor"
	# Per-section slices: the Homebrew and security checks depend on the host.
	links_output=$(echo "$output" | sed -n '/^==> Dotfile symlinks/,/^==> /p')
	update_output=$(echo "$output" | sed -n '/^==> Last update run/,/^==> Packages/p')
	agents_output=$(echo "$output" | sed -n '/^==> Launch agents/,/^==> /p')
	packages_output=$(echo "$output" | sed -n '/^==> Packages/,/^==> /p')
	security_output=$(echo "$output" | sed -n '/^==> Security/,/^==> /p')
	defaults_output=$(echo "$output" | sed -n '/^==> macOS defaults/,/^==> /p')
	app_prefs_output=$(echo "$output" | sed -n '/^==> App preferences/,/^==> /p')
}

# write_status <line>...: a fake script/update status file, one per line.
write_status() {
	STATUS="$TEST_HOME/.local/state/dotfiles/update-status"
	mkdir -p "${STATUS%/*}"
	printf '%s\n' "$@" >"$STATUS"
}

@test "doctor passes when every dotfile is linked" {
	run_doctor
	echo "$links_output" | grep -q '  ok    ' || fail "no links checked: $output"
	! echo "$links_output" | grep -q 'FAIL' || fail "unexpected failure: $links_output"
}

@test "doctor flags a missing, replaced, or misdirected link" {
	rm "$TEST_HOME/.zshrc"
	rm "$TEST_HOME/.gitconfig" && echo local >"$TEST_HOME/.gitconfig"
	ln -sf /nonexistent "$TEST_HOME/.digrc"
	run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$links_output" | grep -q "FAIL  $TEST_HOME/.zshrc is missing" || fail "$links_output"
	echo "$links_output" | grep -q "FAIL  $TEST_HOME/.gitconfig is a regular file" || fail "$links_output"
	echo "$links_output" | grep -q "FAIL  $TEST_HOME/.digrc points to /nonexistent" || fail "$links_output"
}

@test "doctor warns about leftover .bak files" {
	echo old >"$TEST_HOME/.npmrc.bak"
	run_doctor
	echo "$links_output" | grep -q "warn  $TEST_HOME/.npmrc.bak" || fail "$links_output"
}

@test "doctor reports the last update run's failed steps" {
	write_status "started=Tue" "finished=Tue" "failed=mas upgrade" "failed=tldr --update"
	run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$update_output" | grep -q "FAIL  run started Tue failed: mas upgrade" || fail "$update_output"
	echo "$update_output" | grep -q "FAIL  run started Tue failed: tldr --update" || fail "$update_output"
}

@test "doctor passes a clean update run" {
	write_status "started=Tue" "finished=Tue"
	run_doctor
	echo "$update_output" | grep -q "ok    run started Tue finished cleanly" || fail "$update_output"
	! echo "$update_output" | grep -q FAIL || fail "$update_output"
}

@test "doctor warns about an update run that never finished" {
	write_status "started=Tue"
	run_doctor
	echo "$update_output" | grep -q "warn  run started Tue never finished" || fail "$update_output"
}

@test "doctor flags an update that hasn't run in days on macOS" {
	write_status "started=Tue" "finished=Tue"
	touch -t 202001010000 "$STATUS"
	UNAME=Darwin run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$update_output" | grep -q "FAIL  no update has run in 2+ days" || fail "$update_output"
}

@test "doctor only warns about a stale update on Linux, which has no nightly job" {
	write_status "started=Tue" "finished=Tue"
	touch -t 202001010000 "$STATUS"
	run_doctor
	echo "$update_output" | grep -q "warn  no update has run in 2+ days" || fail "$update_output"
}

@test "doctor warns about timestamped .bak files too" {
	echo old >"$TEST_HOME/.npmrc.bak.1700000000"
	run_doctor
	echo "$links_output" | grep -q "warn  $TEST_HOME/.npmrc.bak.1700000000" || fail "$links_output"
}

@test "doctor reports a launch agent's failed exit code and its log" {
	LAUNCHCTL_OUT="	last exit code = 78" run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$agents_output" | grep -q "FAIL  com.balter.ben.update last exit code 78; see .*dotfiles-update.log" ||
		fail "$agents_output"
	echo "$agents_output" | grep -q "FAIL  com.balter.ben.tmpreaper last exit code 78" || fail "$agents_output"
}

@test "doctor flags a launch agent that isn't loaded" {
	LAUNCHCTL_OUT="" LAUNCHCTL_STATUS=113 run_doctor
	echo "$agents_output" | grep -q "FAIL  com.balter.ben.update is not loaded" || fail "$agents_output"
}

@test "doctor passes loaded, logging launch agents" {
	run_doctor
	echo "$agents_output" | grep -q "ok    com.balter.ben.tmpreaper loaded" || fail "$agents_output"
	! echo "$agents_output" | grep -qE "FAIL|warn" || fail "$agents_output"
}

@test "doctor lists Brewfile entries that aren't installed" {
	UNAME=Darwin BREW_STATUS=1 BREW_OUT="→ Formula jq needs to be installed or updated." run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$packages_output" | grep -q "FAIL  Brewfile entries not installed" || fail "$packages_output"
	echo "$packages_output" | grep -q "^        Formula jq needs" || fail "$packages_output"
}

@test "doctor lists missing mise tools" {
	UNAME=Darwin MISE_OUT="node  24  (missing)" run_doctor
	echo "$packages_output" | grep -q "FAIL  mise tools not installed" || fail "$packages_output"
	echo "$packages_output" | grep -q "^        node  24  (missing)" || fail "$packages_output"
}

@test "doctor only warns about missing mise tools on Linux" {
	# install.sh installs a handful of the tools the linked mise config lists.
	write_status "started=Tue" "finished=Tue"
	MISE_OUT="node  24  (missing)" run_doctor
	[ "$status" -eq 0 ] || fail "$output"
	echo "$packages_output" | grep -q "warn  mise tools not installed" || fail "$packages_output"
}

@test "doctor passes when every package is installed" {
	UNAME=Darwin run_doctor
	echo "$packages_output" | grep -q "ok    every Brewfile entry installed" || fail "$packages_output"
	echo "$packages_output" | grep -q "ok    every mise tool installed" || fail "$packages_output"
}

@test "doctor skips Homebrew on Linux, where install.sh doesn't install it" {
	BREW_STATUS=1 run_doctor
	! echo "$output" | grep -q '==> Homebrew' || fail "$output"
	! echo "$packages_output" | grep -q Brewfile || fail "$packages_output"
}

@test "doctor flags an update that has held its lock for hours" {
	lock="$TEST_HOME/.cache/dotfiles-update.lock"
	mkdir -p "$lock"
	echo "$$" >"$lock/pid"
	touch -t 202001010000 "$lock"
	run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$update_output" | grep -q "FAIL  update PID $$ has held .* for 2+ hours" || fail "$update_output"
}

@test "doctor warns about a lock left by a dead update" {
	sh -c 'exit 0' &
	dead=$!
	wait "$dead"
	mkdir -p "$TEST_HOME/.cache/dotfiles-update.lock"
	echo "$dead" >"$TEST_HOME/.cache/dotfiles-update.lock/pid"
	run_doctor
	echo "$update_output" | grep -q "warn  stale lock .* from dead PID $dead" || fail "$update_output"
}

@test "doctor exits 0 on a healthy Linux install" {
	# The state install.sh leaves in a Codespace: links, no venv, no Homebrew.
	# Doctor failed there on the venv check alone. CI's unit-test job has no
	# venv either, so this covers that case there.
	write_status "started=Tue" "finished=Tue"
	run_doctor
	[ "$status" -eq 0 ] || fail "$output"
}

@test "doctor passes healthy macOS security settings" {
	UNAME=Darwin run_doctor
	echo "$security_output" | grep -q "ok    automatic update checks" || fail "$security_output"
	! echo "$security_output" | grep -q FAIL || fail "$security_output"
}

@test "doctor warns when an employer-style MDM enrollment has no work profile" {
	UNAME=Darwin PROFILES_OUT="Enrolled via DEP: Yes" run_doctor
	echo "$security_output" | grep -q "warn  this Mac's MDM enrolled it at setup" || fail "$security_output"
	UNAME=Darwin PROFILES_OUT="Enrolled via DEP: Yes" DOTFILES_PROFILE=work run_doctor
	! echo "$security_output" | grep -q "enrolled it at setup" || fail "$security_output"
}

@test "doctor flags macOS security settings that were turned off" {
	UNAME=Darwin SPCTL_OUT="assessments disabled" PMSET_OUT=" womp 0" DEFAULTS_STATUS=0 \
		FIND_USERS_OUT="/Users/Deleted Users" SOFTWAREUPDATE_OUT="Automatic checking for updates is turned off" run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	for want in "Gatekeeper is off" "wake for network access is off" "automatic login is on" \
		"automatic update checks is off" "home folders private is off"; do
		echo "$security_output" | grep -q "FAIL  $want" || fail "missing '$want': $security_output"
	done
}

@test "doctor fails a work Mac's Touch ID for sudo, which the playbook applies there too" {
	echo "auth       sufficient     pam_smartcard.so" >"$STUB_BIN/pam_sudo"
	UNAME=Darwin DOTFILES_PROFILE=work run_doctor
	echo "$security_output" | grep -q "FAIL  sudo reads sudo_local is off (re-run" || fail "$security_output"
	! echo "$security_output" | grep -q "sudo_local is off (a work Mac" || fail "$security_output"
}

@test "doctor flags sudo no longer including sudo_local" {
	# An OS update replaces /etc/pam.d/sudo, which would leave Touch ID for
	# sudo configured in sudo_local but never read.
	echo "auth       sufficient     pam_smartcard.so" >"$STUB_BIN/pam_sudo"
	UNAME=Darwin run_doctor
	echo "$security_output" | grep -q "FAIL  sudo reads sudo_local is off" || fail "$security_output"
}

@test "doctor passes macOS defaults that match config.yml" {
	UNAME=Darwin run_doctor
	echo "$defaults_output" | grep -q "ok    com.apple.dock autohide" || fail "$defaults_output"
	echo "$defaults_output" | grep -q "ok    com.apple.screencapture location" || fail "$defaults_output"
	! echo "$defaults_output" | grep -Eq 'FAIL|warn' || fail "$defaults_output"
}

@test "doctor fails a drifted system default but only warns on a user one" {
	t=$'\t'
	sed -i.orig -e "s/${t}GuestEnabled${t}false\$/${t}GuestEnabled${t}1/" \
		-e "s/${t}autohide${t}true\$/${t}autohide${t}0/" "$STUB_BIN/defaults.db"
	UNAME=Darwin run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$defaults_output" | grep -q "FAIL  /Library/Preferences/com.apple.loginwindow GuestEnabled is 1, expected false" ||
		fail "$defaults_output"
	echo "$defaults_output" | grep -q "warn  com.apple.dock autohide is 0, expected true" || fail "$defaults_output"
}

@test "doctor reports a missing default as unset" {
	t=$'\t'
	sed -i.orig "/${t}ShowPathbar${t}/d" "$STUB_BIN/defaults.db"
	UNAME=Darwin run_doctor
	echo "$defaults_output" | grep -q "warn  com.apple.finder ShowPathbar is unset, expected true" || fail "$defaults_output"
}

@test "doctor warns about a default no system binary reads" {
	command -v rg >/dev/null || skip "needs ripgrep"
	tr '\0' '\n' <"$STUB_BIN/binary" | grep -vx ShowPathbar | tr '\n' '\0' >"$STUB_BIN/binary.new"
	mv "$STUB_BIN/binary.new" "$STUB_BIN/binary"
	UNAME=Darwin run_doctor
	echo "$defaults_output" | grep -q "warn  com.apple.finder ShowPathbar may be dead" || fail "$defaults_output"
	! echo "$defaults_output" | grep -q "autohide may be dead" || fail "a present key was flagged: $defaults_output"
}

@test "doctor only warns about drifted app preferences" {
	# The stubbed defaults has no domains, so every tracked app has drifted.
	UNAME=Darwin run_doctor
	echo "$app_prefs_output" | grep -q "warn  pl.maketheweb.cleanshotx: .* differ from app-preferences/" ||
		fail "$app_prefs_output"
	! echo "$app_prefs_output" | grep -q FAIL || fail "$app_prefs_output"
}

@test "doctor checks other logins are standard accounts that can unlock FileVault" {
	DSCL_USERS="other 502" UNAME=Darwin run_doctor
	echo "$security_output" | grep -q "ok    other is a standard account" || fail "$security_output"
	echo "$security_output" | grep -q "ok    other can unlock FileVault" || fail "$security_output"
}

@test "doctor only warns about another login that's an admin or can't unlock FileVault" {
	DSCL_USERS="other 502" DSMEMBERUTIL_OUT="user is a member of the group" \
		SYSADMINCTL_OUT="Secure token is DISABLED for user Other" UNAME=Darwin run_doctor
	echo "$security_output" | grep -q "warn  other is an administrator" || fail "$security_output"
	echo "$security_output" | grep -q "warn  other can't unlock FileVault" || fail "$security_output"
	! echo "$security_output" | grep -q "FAIL  other" || fail "$security_output"
}

@test "doctor fails a home folder other accounts can read" {
	chmod 750 "$TEST_HOME"
	UNAME=Darwin run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$security_output" | grep -q "FAIL  home folder is readable by other accounts" || fail "$security_output"
}

@test "doctor warns about a tap the Brewfile doesn't use" {
	UNAME=Darwin BREW_TAPS="someone/leftover" run_doctor
	echo "$packages_output" | grep -q "warn  taps the Brewfile doesn't use" || fail "$packages_output"
	echo "$packages_output" | grep -q "^        someone/leftover$" || fail "$packages_output"
	! echo "$packages_output" | grep -q "FAIL  taps" || fail "$packages_output"
}

@test "doctor passes when every tap is in use" {
	UNAME=Darwin run_doctor
	echo "$packages_output" | grep -q "ok    no taps beyond the Brewfile's" || fail "$packages_output"
}

@test "doctor fails Activation Lock being off" {
	SYSTEM_PROFILER_OUT="      Activation Lock Status: Disabled" UNAME=Darwin run_doctor
	[ "$status" -ne 0 ] || fail "doctor should exit non-zero"
	echo "$security_output" | grep -q "FAIL  Activation Lock is off" || fail "$security_output"
}

@test "doctor skips Activation Lock on a Mac that doesn't report it" {
	SYSTEM_PROFILER_OUT="      Model Name: MacBook Pro" UNAME=Darwin run_doctor
	! echo "$security_output" | grep -q "Activation Lock" || fail "$security_output"
}

@test "doctor warns about a share open to guests" {
	# One line: shfmt releases disagree on how to indent a continued
	# assignment prefix, which failed CI's format check either way.
	share='name:\t\tSomeone Public Folder\npath:\t\t/Users/someone/Public\n\tsmb:\t{\n\t\tname:\tSomeone Public Folder\n\t\tguest access:\t1\n\t}'
	SHARING_OUT="$(printf '%b' "$share")" UNAME=Darwin run_doctor
	echo "$security_output" | grep -q "warn  shares open to guests" || fail "$security_output"
	echo "$security_output" | grep -q "^        Someone Public Folder$" || fail "$security_output"
}

@test "doctor passes when no share is open to guests" {
	UNAME=Darwin run_doctor
	echo "$security_output" | grep -q "ok    no shares open to guests" || fail "$security_output"
	echo "$security_output" | grep -q "ok    firewall entries match config.yml" || fail "$security_output"
}

@test "doctor warns when a removed third-party launch agent comes back" {
	label=$(yq -r '.launch_agents_removed[0]' "$REPO_ROOT/config.yml")
	mkdir -p "$TEST_HOME/Library/LaunchAgents"
	touch "$TEST_HOME/Library/LaunchAgents/$label.plist"
	run_doctor
	echo "$agents_output" | grep -q "warn  $label starts at login again" || fail "$agents_output"
}

@test "doctor fails a backup that hasn't finished in days" {
	mkdir -p "$TEST_HOME/.local/state/dotfiles"
	echo $(($(date +%s) - 300000)) >"$TEST_HOME/.local/state/dotfiles/backup-last"
	DOTFILES_BACKUP_REPOSITORY=s3:example run_doctor
	echo "$output" | grep -q "FAIL  no backup has finished in 2+ days" || fail "$output"
}

@test "doctor passes a recent backup and skips the check where backups aren't set up" {
	mkdir -p "$TEST_HOME/.local/state/dotfiles"
	date +%s >"$TEST_HOME/.local/state/dotfiles/backup-last"
	DOTFILES_BACKUP_REPOSITORY=s3:example run_doctor
	echo "$output" | grep -q "ok    last backup 0h ago" || fail "$output"
	run_doctor
	! echo "$output" | grep -q "==> Backup" || fail "$output"
}

@test "doctor warns when a work Mac's work email isn't set up" {
	DOTFILES_PROFILE=work DOTFILES_WORK_EMAIL='' run_doctor
	identity_output=$(echo "$output" | sed -n '/^==> Git identity/,/^==> /p')
	echo "$identity_output" | grep -q "warn  set DOTFILES_WORK_EMAIL" || fail "$identity_output"
	DOTFILES_PROFILE=work DOTFILES_WORK_EMAIL=me@work.example DOTFILES_WORK_GIT_REMOTES=gitlab.work.example \
		HOME="$TEST_HOME" "$REPO_ROOT/script/git-work-identity" >/dev/null
	DOTFILES_PROFILE=work DOTFILES_WORK_EMAIL=me@work.example DOTFILES_WORK_GIT_REMOTES=gitlab.work.example run_doctor
	identity_output=$(echo "$output" | sed -n '/^==> Git identity/,/^==> /p')
	echo "$identity_output" | grep -q "ok    work repos get the work email" || fail "$identity_output"
	run_doctor
	identity_output=$(echo "$output" | sed -n '/^==> Git identity/,/^==> /p')
	echo "$identity_output" | grep -q "warn  .*left over from the work profile" || fail "$identity_output"
}

@test "doctor checks a work Mac's local commit signing" {
	export DOTFILES_PROFILE=work DOTFILES_WORK_EMAIL=me@work.example DOTFILES_WORK_GIT_REMOTES=gitlab.work.example
	signing() {
		run_doctor
		echo "$output" | sed -n '/^==> Git identity/,/^==> /p'
	}
	signing | grep -q "warn  commit signing is off" || fail "$(signing)"

	ssh-keygen -q -t ed25519 -N '' -C test -f "$TEST_HOME/sign" || fail "ssh-keygen failed"
	export DOTFILES_SSH_SIGNING_KEY="$TEST_HOME/sign.pub"
	signing | grep -q "warn  commit signing isn't set to" || fail "$(signing)"

	printf '[commit]\n\tgpgsign = true\n[user]\n\tsigningkey = %s\n' "$DOTFILES_SSH_SIGNING_KEY" >"$TEST_HOME/.gitconfig.local"
	# shellcheck disable=SC2016 # expands when the stub runs
	printf '#!/bin/sh\necho "256 ${AGENT_HAS:-none} test"\n' >"$STUB_BIN/ssh-add"
	chmod +x "$STUB_BIN/ssh-add"
	signing | grep -q "warn  signing key isn't in the SSH agent" || fail "$(signing)"

	AGENT_HAS=$(ssh-keygen -lf "$DOTFILES_SSH_SIGNING_KEY" | awk '{ print $2 }')
	export AGENT_HAS
	signing | grep -q "ok    commits are signed with" || fail "$(signing)"
}

@test "doctor skips the git identity check on a personal Mac" {
	run_doctor
	! echo "$output" | grep -q "==> Git identity" || fail "$output"
}
