#!/usr/bin/env bats
# Test claude/bin/instruction-review against a temporary home. The nudge runs
# at every session start, so a bug there nags or goes silent with no error.

load test_helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
REVIEW="$REPO_ROOT/claude/bin/instruction-review"

setup() {
	command -v jq >/dev/null || skip "jq not installed"
	export HOME="$BATS_TEST_TMPDIR/home"
	export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
	export CLAUDE_CODE_ENTRYPOINT=cli
	unset CODESPACES
	STATE="$XDG_STATE_HOME/dotfiles/instruction-review"
	mkdir -p "$HOME/.claude/rules" "$HOME/.claude/projects/-p/memory"
	NOW=$(date +%s)
	prompt 1 "shorter   please"
}

# prompt <days ago> <text>: add a line to the prompt history.
prompt() {
	jq -nc --arg d "$2" --argjson t "$(((NOW - $1 * 86400) * 1000))" \
		'{display: $d, pastedContents: {}, timestamp: $t, project: "/x/notes", sessionId: "abc"}' \
		>>"$HOME/.claude/history.jsonl"
}

# quiet: the last run exited 0 and printed nothing.
quiet() {
	[ "$status" -eq 0 ] || fail "$1: exit $status: $output"
	[ -z "$output" ] || fail "$1: $output"
}

@test "--due nudges once, then holds for a day" {
	run "$REVIEW" --due
	[ "$status" -eq 0 ]
	[[ "$output" == *"review"*"is due"* ]] || fail "no nudge: $output"
	run "$REVIEW" --due
	quiet "nudged twice"
	echo $((NOW - 1)) >"$STATE/next-nudge"
	run "$REVIEW" --due
	[ -n "$output" ] || fail "didn't nudge again after the hold"
}

@test "--due is silent when headless, in a Codespace, or without history" {
	CLAUDE_CODE_ENTRYPOINT=sdk-cli run "$REVIEW" --due
	quiet headless
	CODESPACES=true run "$REVIEW" --due
	quiet Codespace
	[ ! -e "$STATE/next-nudge" ] || fail "a silent run used up the nudge"
	rm "$HOME/.claude/history.jsonl"
	run "$REVIEW" --due
	quiet "no history"
}

@test "--due stays quiet when it can't save state" {
	touch "$BATS_TEST_TMPDIR/file"
	XDG_STATE_HOME="$BATS_TEST_TMPDIR/file" run "$REVIEW" --due
	quiet "unwritable state"
}

@test "--snooze and --done hold the nudge for a week" {
	for flag in --snooze --done; do
		rm -rf "$STATE"
		"$REVIEW" "$flag"
		[ "$(cat "$STATE/next-nudge")" -ge $((NOW + 7 * 86400)) ] || fail "$flag held for less than a week"
	done
}

@test "evidence covers the last 14 days, without bare slash commands" {
	prompt 20 "too old"
	prompt 1 "/clear"
	prompt 1 "/plan a thing"
	run "$REVIEW"
	[ "$status" -eq 0 ] || fail "$output"
	[[ "$output" == *$'notes\tabc\tshorter please'* ]] || fail "prompt missing: $output"
	[[ "$output" == *"/plan a thing"* ]] || fail "command with text missing: $output"
	[[ "$output" != *"too old"* ]] || fail "old prompt: $output"
	[[ "$output" != *"/clear"* ]] || fail "bare command: $output"
}

@test "evidence redacts credentials, even one the 300-character cut would split" {
	# Built here so no scanner mistakes the fixture for a real token.
	body=$(printf 'a1B2%.0s' 1 2 3 4 5 6 7 8 9)
	prompt 1 "use ghp_$body ok"
	prompt 1 "Authorization: Bearer $body ok"
	prompt 1 "PASSWORD=$body ok"
	prompt 1 "$(printf -- '-----BEGIN RSA PRIVATE KEY-----\n%s\n-----END RSA PRIVATE KEY----- ok' "$body")"
	prompt 1 "$(printf '%0290d' 0) ghp_$body"
	prompt 1 "the token budget: keep it short"
	run "$REVIEW"
	[ "$status" -eq 0 ] || fail "$output"
	[[ "$output" != *a1B2* ]] || fail "printed a credential: $output"
	[ "$(grep -c 'redacted\] ok' <<<"$output")" -eq 4 ] || fail "lost text around a credential: $output"
	[[ "$output" == *"the token budget: keep it short"* ]] || fail "redacted ordinary prose: $output"
}

@test "--done starts the next window when the evidence was read" {
	"$REVIEW" >/dev/null
	echo $((NOW - 2 * 86400)) >"$STATE/read"
	prompt 3 "already reviewed"
	"$REVIEW" --done
	run "$REVIEW"
	[[ "$output" == *"shorter please"* ]] || fail "lost a prompt typed during the review: $output"
	[[ "$output" != *"already reviewed"* ]] || fail "repeated a reviewed prompt: $output"
}

@test "evidence fails loudly when the history format changes" {
	echo '{"text": "new format"}' >"$HOME/.claude/history.jsonl"
	run "$REVIEW"
	[ "$status" -eq 1 ] || fail "status $status: $output"
	[[ "$output" == *"format may have changed"* ]] || fail "$output"
}

@test "one bad history line doesn't hide the rest" {
	echo 'not json' >>"$HOME/.claude/history.jsonl"
	prompt 1 "after the bad line"
	run "$REVIEW"
	[ "$status" -eq 0 ] || fail "status $status: $output"
	[[ "$output" == *"after the bad line"* ]] || fail "$output"
}

@test "evidence lists feedback memories, always-loaded files, and declined proposals" {
	printf -- '---\ndescription: be brief\nmetadata:\n  type: feedback\n---\n' >"$HOME/.claude/projects/-p/memory/brief.md"
	printf -- '---\ndescription: a fact\nmetadata:\n  type: project\n---\n' >"$HOME/.claude/projects/-p/memory/fact.md"
	echo "one two three" >"$HOME/.claude/CLAUDE.md"
	printf -- '---\npaths:\n  - "*.ps1"\n---\n' >"$HOME/.claude/rules/scoped.md"
	"$REVIEW" --decline "ban semicolons"
	run "$REVIEW"
	[[ "$output" == *$'brief.md\tbe brief'* ]] || fail "feedback memory missing: $output"
	[[ "$output" != *"a fact"* ]] || fail "listed a project memory: $output"
	[[ "$output" == *$'3\t'*"CLAUDE.md"* ]] || fail "word count missing: $output"
	[[ "$output" != *"scoped.md"* ]] || fail "counted a path-scoped rule: $output"
	[[ "$output" == *"ban semicolons"* ]] || fail "declined proposal missing: $output"
}

@test "an unknown flag or an empty --decline prints usage" {
	run "$REVIEW" --nope
	[ "$status" -eq 2 ]
	[[ "$output" == *"--snooze"* ]] || fail "no usage: $output"
	run "$REVIEW" --decline
	[ "$status" -eq 2 ] || fail "accepted an empty decline"
}
