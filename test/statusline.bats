#!/usr/bin/env bats
# Test the Claude Code status line by feeding it the JSON Claude Code sends on
# stdin. Claude Code shows whatever it prints, so a misread field shows up as
# "null" or a blank line rather than an error.

load test_helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
STATUSLINE="$REPO_ROOT/claude/bin/statusline"

setup() {
	command -v jq >/dev/null || skip "jq not installed"
	export COLUMNS=120
}

# plain: the status line with its ANSI color codes stripped.
plain() {
	"$STATUSLINE" | sed $'s/\x1b\\[[0-9;]*m//g'
}

input() { # input REPO-NAME
	jq -n --arg d "$REPO_ROOT" --arg r "$1" '{
		workspace: {current_dir: $d, repo: {name: $r}},
		session_name: "Fix the thing",
		model: {display_name: "Opus 5.5"},
		context_window: {used_percentage: 23.7}
	}'
}

@test "statusline shows repo, branch, session, model and context" {
	branch=$(git -C "$REPO_ROOT" branch --show-current)
	[ -n "$branch" ] || branch=$(git -C "$REPO_ROOT" rev-parse --short HEAD)
	out=$(input dotfiles | plain)
	[ "$out" = "● dotfiles · $branch · Fix the thing · Opus 5.5 · ctx 23%" ] ||
		fail "got: $out"
}

@test "statusline gives a repo the same color every time" {
	a=$(input dotfiles | "$STATUSLINE")
	b=$(input dotfiles | "$STATUSLINE")
	[ "$a" = "$b" ] || fail "colors differ"
	case $(input dotfiles | "$STATUSLINE") in
		$'\033[1;'*) ;;
		*) fail "repo name isn't colored" ;;
	esac
}

@test "statusline never prints null for missing fields" {
	out=$(echo '{}' | plain)
	case $out in *null*) fail "got: $out" ;; esac
}

@test "statusline falls back to the folder name and shows the worktree" {
	out=$(jq -n '{workspace: {project_dir: "/x/my-app", current_dir: "/nonexistent",
		git_worktree: "feat"}}' | plain)
	[ "$out" = "● my-app:feat" ] || fail "got: $out"
}

@test "statusline drops segments to fit a narrow terminal" {
	out=$(input dotfiles | COLUMNS=30 plain)
	[ "${#out}" -le 26 ] || fail "too wide (${#out}): $out"
}

@test "statusline survives input that isn't JSON" {
	run sh -c "echo 'not json' | '$STATUSLINE'"
	[ "$status" -eq 0 ] || fail "exit $status: $output"
}
