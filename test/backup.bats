#!/usr/bin/env bats
# Test script/backup against a local restic repository in a temp $HOME, with a
# fixed password instead of the Keychain, so nothing touches real backups.

load test_helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

setup() {
	TMP="$(mktemp -d)"
	HOME_DIR="$TMP/home"
	mkdir -p "$HOME_DIR/.claude/plans" "$HOME_DIR/.claude/projects/-p/memory" \
		"$HOME_DIR/.claude/projects/-p/transcripts" \
		"$HOME_DIR/Library/Application Support/com.elgato.StreamDeck/ProfilesV3"
	echo plan >"$HOME_DIR/.claude/plans/plan.md"
	echo memory >"$HOME_DIR/.claude/projects/-p/memory/MEMORY.md"
	echo pasted-secret >"$HOME_DIR/.claude/projects/-p/transcripts/session.jsonl"
	echo deck >"$HOME_DIR/Library/Application Support/com.elgato.StreamDeck/ProfilesV3/manifest.json"
	export RESTIC_REPOSITORY="$TMP/repo" RESTIC_PASSWORD=test-only
}

teardown() {
	rm -rf "$TMP"
}

# backup [args]: run script/backup against the test repository.
backup() {
	run env HOME="$HOME_DIR" XDG_CONFIG_HOME="$TMP/config" XDG_STATE_HOME="$TMP/state" \
		DOTFILES_BACKUP_REPOSITORY="$TMP/repo" DOTFILES_BACKUP_PASSWORD_COMMAND="echo test-only" \
		"$REPO_ROOT/script/backup" "$@"
}

@test "backup skips quietly where it isn't set up" {
	run env HOME="$HOME_DIR" XDG_CONFIG_HOME="$TMP/config" DOTFILES_BACKUP_REPOSITORY= "$REPO_ROOT/script/backup"
	[ "$status" -eq 0 ] || fail "exit $status: $output"
	echo "$output" | grep -q "not set up" || fail "$output"
}

@test "backup refuses on a work Mac, so employer data stays off personal storage" {
	mkdir -p "$TMP/config/dotfiles"
	echo 'DOTFILES_PROFILE=work' >"$TMP/config/dotfiles/env"
	for args in "" --setup; do
		# shellcheck disable=SC2086
		backup $args
		[ "$status" -ne 0 ] || fail "exit 0 for '$args': $output"
		echo "$output" | grep -q "work Mac" || fail "$output"
	done
	[ ! -e "$TMP/repo" ] || fail "created a repository"
}

@test "backup stores the configured paths, never transcripts, and restores them" {
	command -v restic >/dev/null || skip "restic not installed"
	restic init --quiet
	backup
	[ "$status" -eq 0 ] || fail "exit $status: $output"
	files=$(restic ls latest)
	echo "$files" | grep -q '/.claude/plans/plan.md$' || fail "$files"
	echo "$files" | grep -q '/.claude/projects/-p/memory/MEMORY.md$' || fail "$files"
	echo "$files" | grep -q 'ProfilesV3/manifest.json$' || fail "$files"
	! echo "$files" | grep -q 'transcripts' || fail "transcripts were backed up: $files"
	[ -s "$TMP/state/dotfiles/backup-last" ] || fail "no success timestamp"

	backup --restore "$TMP/out"
	[ "$status" -eq 0 ] || fail "restore exit $status: $output"
	diff "$HOME_DIR/.claude/plans/plan.md" "$TMP/out/.claude/plans/plan.md" || fail "plan differs"
	diff "$HOME_DIR/Library/Application Support/com.elgato.StreamDeck/ProfilesV3/manifest.json" \
		"$TMP/out/Library/Application Support/com.elgato.StreamDeck/ProfilesV3/manifest.json" || fail "deck differs"
}

@test "backup carries on when the last configured path doesn't exist" {
	command -v restic >/dev/null || skip "restic not installed"
	restic init --quiet
	# A Mac without Stream Deck: the last backup_paths entry is missing.
	rm -rf "$HOME_DIR/Library/Application Support/com.elgato.StreamDeck"
	backup
	[ "$status" -eq 0 ] || fail "exit $status: $output"
	restic ls latest | grep -q '/.claude/plans/plan.md$' || fail "plans weren't backed up"
}

@test "an unchanged backup adds no snapshot" {
	command -v restic >/dev/null || skip "restic not installed"
	restic init --quiet
	backup
	backup
	[ "$(restic snapshots --json | jq length)" -eq 1 ] || fail "$(restic snapshots)"
	echo more >>"$HOME_DIR/.claude/plans/plan.md"
	backup
	[ "$(restic snapshots --json | jq length)" -eq 2 ] || fail "$(restic snapshots)"
}

@test "backup_paths are relative and never include transcripts or session history" {
	paths=$(yq -r '.backup_paths[]' "$REPO_ROOT/config.yml")
	! echo "$paths" | grep -E '^(/|~)' || fail "absolute path in backup_paths"
	! echo "$paths" | grep -E 'transcripts|history\.jsonl|\.jsonl$|^\.claude/projects/\*$|^\.claude$' ||
		fail "backup_paths would include session transcripts or history"
}

@test "backup on Windows reads its password from 1Password, not the Keychain" {
	command -v restic >/dev/null || skip "restic not installed"
	restic init --quiet
	stubs="$TMP/stubs"
	mkdir -p "$stubs"
	printf '#!/bin/sh\necho MINGW64_NT-10.0\n' >"$stubs/uname"
	# A vault name with a space, to check restic gets the path as one argument.
	# shellcheck disable=SC2016 # expands when the stub runs
	printf '#!/bin/sh\n[ "$1 $2" = "read op://My Vault/backup/restic-password" ] && echo test-only\n' >"$stubs/op"
	printf '#!/bin/sh\necho "security called" >&2; exit 1\n' >"$stubs/security"
	chmod +x "$stubs"/*
	run env -u RESTIC_PASSWORD PATH="$stubs:$PATH" HOME="$HOME_DIR" XDG_CONFIG_HOME="$TMP/config" XDG_STATE_HOME="$TMP/state" \
		DOTFILES_BACKUP_REPOSITORY="$TMP/repo" DOTFILES_BACKUP_OP_ITEM="op://My Vault/backup" \
		"$REPO_ROOT/script/backup"
	[ "$status" -eq 0 ] || fail "exit $status: $output"
	restic ls latest | grep -q '/.claude/plans/plan.md$' || fail "plans weren't backed up"
}
