#!/usr/bin/env bats
# Test the voice gate: voice-check, paste-draft's refusal, guard-bash's
# clipboard and body rules, and the require-voice and voice-on-write hooks.
# Anything that needs Vale and the writing-style config skips without them,
# the way CI and Codespaces run.
# The fixtures are shell commands with literal $(cat FILE)s, as Claude sends them.
# shellcheck disable=SC2016

load test_helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
VOICE_CHECK="$REPO_ROOT/claude/bin/voice-check"
PASTE_DRAFT="$REPO_ROOT/claude/bin/paste-draft"
GUARD_BASH="$REPO_ROOT/claude/hooks/guard-bash"
REQUIRE_VOICE="$REPO_ROOT/claude/hooks/require-voice"
VOICE_ON_WRITE="$REPO_ROOT/claude/hooks/voice-on-write"

setup() {
	command -v jq >/dev/null || skip "jq not installed"
	# test_helper points XDG_CONFIG_HOME at a temp dir, which hides mise's
	# global config, so the mise shim for vale can't resolve a version. These
	# tests don't read the dotfiles profile, so put the real one back.
	export XDG_CONFIG_HOME="$HOME/.config"
	DIR="$(mktemp -d)"
	printf 'Ship the fix on Tuesday.\n' >"$DIR/clean.md"
	printf 'Ship the fix \342\200\224 then rest.\n' >"$DIR/dash.md"
	printf 'This is a really big change.\n' >"$DIR/warn.md"
}

teardown() {
	rm -rf "$DIR"
}

need_vale() {
	command -v vale >/dev/null || skip "vale not installed"
	[ -f "$HOME/.claude/skills/writing-style/.vale.ini" ] || skip "writing-style config not installed"
}

# bash_decision <command>: guard-bash's decision, empty if allowed.
bash_decision() {
	jq -n --arg c "$1" --arg d "$DIR" '{tool_input: {command: $c}, cwd: $d}' |
		"$GUARD_BASH" | jq -r '.hookSpecificOutput.permissionDecision // empty'
}

@test "voice-check passes clean text" {
	need_vale
	run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
}

@test "voice-check fails on an em dash" {
	need_vale
	run "$VOICE_CHECK" "$DIR/dash.md"
	[ "$status" -eq 1 ]
	[[ "$output" == *"em dash"* ]]
}

@test "voice-check lists warnings without failing" {
	need_vale
	run "$VOICE_CHECK" "$DIR/warn.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Review these"* ]]
}

@test "voice-check reads stdin" {
	need_vale
	run sh -c "printf 'a \342\200\224 b\n' | '$VOICE_CHECK' --ext .md"
	[ "$status" -eq 1 ]
}

@test "voice-check fails on -- and a spaced hyphen, but not in code" {
	need_vale
	printf 'Ship it -- then rest.\n' >"$DIR/dd.md"
	run "$VOICE_CHECK" "$DIR/dd.md"
	[ "$status" -eq 1 ]
	[[ "$output" == *"double hyphen"* ]]
	printf 'The tool works - mostly.\n' >"$DIR/sp.md"
	run "$VOICE_CHECK" "$DIR/sp.md"
	[ "$status" -eq 1 ]
	[[ "$output" == *"spaced hyphen"* ]]
	printf 'Run `ls -- -a` or quote `a \342\200\224 b`.\n\n- a list\n  - nested\n\n```sh\nfoo -- bar \342\200\224 baz\n```\n' >"$DIR/code.md"
	run "$VOICE_CHECK" "$DIR/code.md"
	[[ "$output" != *"Hard Rule 1"* ]]
}

@test "voice-check adds VOICE_CHECK_EXTRA_CONFIG's alerts, scoped by repo for stdin" {
	need_vale
	mkdir -p "$DIR/extra/Extra" "$DIR/myrepo"
	printf 'extends: existence\nmessage: "extra hit"\nlevel: warning\ntokens:\n  - Tuesday\n' >"$DIR/extra/Extra/Day.yml"
	printf 'StylesPath = .\n[*.md]\nBasedOnStyles = Extra\n[**/myrepo/*.md]\nExtra.Day = NO\n' >"$DIR/extra/.vale.ini"
	VOICE_CHECK_EXTRA_CONFIG="$DIR/extra/.vale.ini" run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Extra.Day: extra hit"* ]]
	# A stdin copy lands in a folder named after the caller's repo.
	git -C "$DIR/myrepo" init -q
	VOICE_CHECK_EXTRA_CONFIG="$DIR/extra/.vale.ini" run sh -c 'cd "$1" && "$2" --ext .md <"$3"' _ "$DIR/myrepo" "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Extra.Day"* ]]
}

@test "voice-check warns and still passes when the extra config is broken" {
	need_vale
	mkdir -p "$DIR/extra/Extra"
	printf 'extends: existence\ntokens:\n  - \x27it[\x27s]\x27\n' >"$DIR/extra/Extra/Bad.yml"
	printf 'StylesPath = .\n[*.md]\nBasedOnStyles = Extra\n' >"$DIR/extra/.vale.ini"
	VOICE_CHECK_EXTRA_CONFIG="$DIR/extra/.vale.ini" run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"skipped $DIR/extra/.vale.ini"* ]]
}

@test "voice-check fails, not passes, when Vale itself breaks" {
	command -v vale >/dev/null || skip "vale not installed"
	mkdir -p "$DIR/repo/styles"
	git -C "$DIR/repo" init -q
	printf 'StylesPath = styles\n\n[*.md]\nBasedOnStyles = NoSuchStyle\n' >"$DIR/repo/.vale.ini"
	cp "$DIR/clean.md" "$DIR/repo/"
	run "$VOICE_CHECK" "$DIR/repo/clean.md"
	[ "$status" -eq 1 ]
	[[ "$output" == *"vale failed"* ]]
}

@test "voice-check exits 2 without a config" {
	command -v vale >/dev/null || skip "vale not installed"
	HOME="$DIR" run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 2 ]
}

@test "paste-draft refuses a failing draft" {
	need_vale
	run "$PASTE_DRAFT" "$DIR/dash.md"
	[ "$status" -eq 1 ]
	[[ "$output" == *"not copied"* ]]
}

@test "guard-bash denies pbcopy and pasteboard JXA" {
	[ "$(bash_decision 'echo hi | pbcopy')" = deny ]
	cmd=$(printf "osascript -l JavaScript - <<'JS'\nObjC.import('AppKit');\n\$.NSPasteboard.generalPasteboard.clearContents;\nJS")
	[ "$(bash_decision "$cmd")" = deny ]
}

@test "guard-bash denies inline PR, issue, and MR bodies" {
	[ "$(bash_decision 'gh pr comment 1 --body "hi"')" = deny ]
	[ "$(bash_decision 'gh issue create --title x -b hi')" = deny ]
	[ "$(bash_decision 'glab mr note 1 -m "hi"')" = deny ]
	[ "$(bash_decision 'glab mr create -d "hi"')" = deny ]
	[ "$(bash_decision "gh pr comment 1 -F - <<'EOF'")" = deny ]
}

@test "guard-bash leaves gh's -d (draft) and -m (milestone) alone" {
	[ -z "$(bash_decision 'gh pr create -d --fill')" ]
	[ -z "$(bash_decision 'gh issue create -m v1 --title x --body-file clean.md')" ]
	[ -z "$(bash_decision 'gh pr review 1 --approve')" ]
}

@test "guard-bash still allows git commit -F -" {
	[ -z "$(bash_decision "git commit -F - <<'EOF'")" ]
}

@test "guard-bash runs voice-check on body files" {
	need_vale
	[ -z "$(bash_decision 'gh pr comment 1 --body-file clean.md')" ]
	[ "$(bash_decision 'gh pr comment 1 --body-file dash.md')" = deny ]
	[ -z "$(bash_decision 'glab mr note 1 -m "$(cat clean.md)"')" ]
	[ "$(bash_decision 'glab mr note 1 -m "$(cat dash.md)"')" = deny ]
	[ -z "$(bash_decision 'glab mr create --description-file clean.md')" ]
}

@test "guard-bash covers release notes, merge bodies, and gh api bodies" {
	[ "$(bash_decision 'gh release create v1 --notes "hi"')" = deny ]
	[ "$(bash_decision 'gh pr merge 1 --squash --body "hi"')" = deny ]
	[ "$(bash_decision 'gh api repos/o/r/issues/1/comments -f body="hi"')" = deny ]
	[ "$(bash_decision 'gh api repos/o/r/issues/1/comments -F body=@-')" = deny ]
	[ -z "$(bash_decision 'gh api repos/o/r/issues/1/comments -f title=x')" ]
	[ -z "$(bash_decision 'gh pr merge 1 --squash --delete-branch')" ]
	[ -z "$(bash_decision 'gh release create v1 --generate-notes')" ]
}

@test "guard-bash runs voice-check on release, merge, and gh api body files" {
	need_vale
	[ -z "$(bash_decision 'gh release create v1 --notes-file clean.md')" ]
	[ "$(bash_decision 'gh release create v1 --notes-file dash.md')" = deny ]
	[ -z "$(bash_decision 'gh pr merge 1 --body-file clean.md')" ]
	[ -z "$(bash_decision 'gh api repos/o/r/issues/1/comments -F body=@clean.md')" ]
	[ "$(bash_decision 'gh api repos/o/r/issues/1/comments -F body=@dash.md')" = deny ]
}

@test "guard-bash denies shell redirection into Markdown" {
	[ "$(bash_decision "cat > notes.md <<'EOF'")" = deny ]
	[ "$(bash_decision 'echo hi >> docs/README.md')" = deny ]
	[ "$(bash_decision 'printf x | tee -a "post.mdx"')" = deny ]
	[ -z "$(bash_decision 'cat notes.md')" ]
	[ -z "$(bash_decision 'echo hi > out.txt')" ]
	[ -z "$(bash_decision 'vale notes.md 2>/dev/null')" ]
	[ -z "$(bash_decision 'diff a.md b.md > /dev/null')" ]
}

@test "require-voice denies an MCP comment that fails" {
	need_vale
	out=$(jq -n --rawfile b "$DIR/dash.md" '{tool_input: {body: $b}}' | "$REQUIRE_VOICE")
	[ "$(printf '%s' "$out" | jq -r .hookSpecificOutput.permissionDecision)" = deny ]
	out=$(jq -n --rawfile b "$DIR/clean.md" '{tool_input: {body: $b}}' | "$REQUIRE_VOICE")
	[ -z "$out" ]
}

@test "require-voice passes AIPatterns hits back as context without denying" {
	need_vale
	out=$(jq -n '{tool_input: {body: "The upshot: the cache was cold and nobody had noticed it."}}' | "$REQUIRE_VOICE")
	[[ "$(printf '%s' "$out" | jq -r .hookSpecificOutput.additionalContext)" == *"AIPatterns.LabelAndExplain"* ]]
	[ "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty')" = "" ]
	out=$(jq -n --rawfile b "$DIR/warn.md" '{tool_input: {body: $b}}' | "$REQUIRE_VOICE")
	[ -z "$out" ]
}

@test "voice-on-write blocks Markdown that fails and skips other files" {
	need_vale
	out=$(jq -n --rawfile b "$DIR/dash.md" --arg f "$DIR/x.md" '{tool_input: {file_path: $f, content: $b}}' | "$VOICE_ON_WRITE")
	[ "$(printf '%s' "$out" | jq -r .decision)" = block ]
	out=$(jq -n --rawfile b "$DIR/dash.md" --arg f "$DIR/x.mdx" '{tool_input: {file_path: $f, content: $b}}' | "$VOICE_ON_WRITE")
	[ "$(printf '%s' "$out" | jq -r .decision)" = block ]
	out=$(jq -n --rawfile b "$DIR/dash.md" --arg f "$DIR/x.py" '{tool_input: {file_path: $f, new_string: $b}}' | "$VOICE_ON_WRITE")
	[ -z "$out" ]
	out=$(jq -n --rawfile b "$DIR/dash.md" --arg f "$HOME/.claude/projects/p/memory/m.md" '{tool_input: {file_path: $f, content: $b}}' | "$VOICE_ON_WRITE")
	[ -z "$out" ]
}

# on_write <text>: voice-on-write's output for a Write of that text.
on_write() {
	jq -n --arg b "$1" --arg f "$DIR/x.md" '{tool_input: {file_path: $f, content: $b}}' | "$VOICE_ON_WRITE"
}

@test "voice-on-write skips a marked generated file, not prose that says generated by" {
	need_vale
	dash=$(cat "$DIR/dash.md")
	nl='
'
	for text in "Text generated by AI. $dash" "# Text generated by AI$nl$nl$dash" "$dash$nl$nl$nl$nl$nl<!-- Generated by x -->"; do
		out=$(on_write "$text")
		[ "$(printf '%s' "$out" | jq -r .decision)" = block ]
	done
	for text in "<!-- Generated by x -->$nl$dash" "{/* generated by x */}$nl$dash" "---$nl# DO NOT EDIT$nl---$nl$dash"; do
		out=$(on_write "$text")
		[ -z "$out" ]
	done
}

@test "voice-on-write passes AIPatterns hits back as context, not other warnings" {
	need_vale
	out=$(on_write "The upshot: the cache was cold and nobody had noticed it.")
	[[ "$(printf '%s' "$out" | jq -r .hookSpecificOutput.additionalContext)" == *"AIPatterns.LabelAndExplain"* ]]
	out=$(on_write "$(cat "$DIR/warn.md")")
	[ -z "$out" ]
}

@test "the hooks fail open when voice-check can't run" {
	out=$(jq -n --rawfile b "$DIR/dash.md" '{tool_input: {body: $b}}' | HOME="$DIR" "$REQUIRE_VOICE")
	[ -z "$out" ]
}

need_harper() {
	need_vale
	command -v harper-cli >/dev/null || skip "harper-cli not installed"
}

@test "voice-check lists Harper grammar hits without failing" {
	need_harper
	printf 'It makes the change a easier sell.\n' >"$DIR/grammar.md"
	run "$VOICE_CHECK" "$DIR/grammar.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Harper.AnA"* ]]
	[[ "$output" == *"1 grammar"* ]]
}

@test "voice-on-write passes Harper hits back as context on a pass" {
	need_harper
	printf 'It makes the change a easier sell.\n' >"$DIR/grammar.md"
	out=$(jq -n --rawfile b "$DIR/grammar.md" --arg f "$DIR/g.md" '{tool_input: {file_path: $f, content: $b}}' | "$VOICE_ON_WRITE")
	[[ "$(printf '%s' "$out" | jq -r .hookSpecificOutput.additionalContext)" == *"Harper.AnA"* ]]
	out=$(jq -n --rawfile b "$DIR/clean.md" --arg f "$DIR/c.md" '{tool_input: {file_path: $f, content: $b}}' | "$VOICE_ON_WRITE")
	[ -z "$out" ]
}

SKILL_LOADED="$REPO_ROOT/claude/bin/skill-loaded"

# fake_session: a HOME with writing-style installed and an empty transcript.
fake_session() {
	mkdir -p "$DIR/home/.claude/skills/writing-style" "$DIR/t"
	: >"$DIR/t/s.jsonl"
}

# loaded: skill-loaded's exit status for the fake transcript.
loaded() {
	jq -n --arg t "$DIR/t/s.jsonl" '{transcript_path: $t}' | HOME="$DIR/home" "$SKILL_LOADED" writing-style
}

@test "skill-loaded finds a Skill call, a typed /command, or a subagent's load" {
	fake_session
	run loaded
	[ "$status" -eq 1 ]
	printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"writing-style"}}]}}' >"$DIR/t/s.jsonl"
	run loaded
	[ "$status" -eq 0 ]
	printf '%s\n' '{"type":"user","message":{"content":"<command-name>/writing-style</command-name>"}}' >"$DIR/t/s.jsonl"
	run loaded
	[ "$status" -eq 0 ]
	: >"$DIR/t/s.jsonl"
	mkdir -p "$DIR/t/s/subagents"
	printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"writing-style"}}]}}' >"$DIR/t/s/subagents/agent-1.jsonl"
	run loaded
	[ "$status" -eq 0 ]
}

@test "skill-loaded ignores other skills" {
	fake_session
	printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"writing-style-extra"}}]}}' >"$DIR/t/s.jsonl"
	run loaded
	[ "$status" -eq 1 ]
	# A tool result that only quotes a Skill call isn't a load.
	printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","content":"\"name\":\"Skill\",\"input\":{\"skill\":\"writing-style\"} <command-name>/writing-style</command-name>"}]}}' >"$DIR/t/s.jsonl"
	run loaded
	[ "$status" -eq 1 ]
}

@test "skill-loaded fails open without a transcript or the skill" {
	fake_session
	run sh -c "echo '{}' | HOME='$DIR/home' '$SKILL_LOADED' writing-style"
	[ "$status" -eq 0 ]
	rm -rf "$DIR/home/.claude/skills/writing-style"
	run loaded
	[ "$status" -eq 0 ]
}

@test "the voice gates require writing-style when a transcript shows it wasn't loaded" {
	fake_session
	out=$(jq -n --rawfile b "$DIR/clean.md" --arg t "$DIR/t/s.jsonl" '{tool_input: {body: $b}, transcript_path: $t}' | HOME="$DIR/home" "$REQUIRE_VOICE")
	[ "$(printf '%s' "$out" | jq -r .hookSpecificOutput.permissionDecision)" = deny ]
	out=$(jq -n --rawfile b "$DIR/clean.md" --arg f "$DIR/x.md" --arg t "$DIR/t/s.jsonl" '{tool_input: {file_path: $f, content: $b}, transcript_path: $t}' | HOME="$DIR/home" "$VOICE_ON_WRITE")
	[ "$(printf '%s' "$out" | jq -r .decision)" = block ]
	for c in "paste-draft $DIR/clean.md" "gh pr comment 1 --body-file clean.md"; do
		out=$(jq -n --arg c "$c" --arg d "$DIR" --arg t "$DIR/t/s.jsonl" '{tool_input: {command: $c}, cwd: $d, transcript_path: $t}' | HOME="$DIR/home" "$GUARD_BASH")
		[ "$(printf '%s' "$out" | jq -r .hookSpecificOutput.permissionDecision)" = deny ]
	done
	out=$(jq -n --arg c "paste-draft --raw $DIR/clean.md" --arg d "$DIR" --arg t "$DIR/t/s.jsonl" '{tool_input: {command: $c}, cwd: $d, transcript_path: $t}' | HOME="$DIR/home" "$GUARD_BASH")
	[ -z "$out" ]
	# Once it's loaded, the gates fall through to voice-check (which can't
	# run under this HOME, so they pass).
	printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"writing-style"}}]}}' >"$DIR/t/s.jsonl"
	out=$(jq -n --rawfile b "$DIR/clean.md" --arg t "$DIR/t/s.jsonl" '{tool_input: {body: $b}, transcript_path: $t}' | HOME="$DIR/home" "$REQUIRE_VOICE")
	[ -z "$out" ]
}

# stub_vale: a fake vale on PATH that logs each call and lints clean, with
# HOME pointed at a temp skill config. Its sync fails when $DIR/sync-fails
# exists, and otherwise syncs each package except one named in $DIR/drop:
# styles a and c as folders, config package b under .vale-config.
stub_vale() {
	mkdir -p "$DIR/bin" "$DIR/home/.claude/skills/writing-style"
	styles="$DIR/home/.claude/skills/writing-style/styles"
	cat >"$DIR/bin/vale" <<STUB
#!/bin/sh
echo "\$*" >>"$DIR/vale.log"
case "\$*" in
*sync)
	[ -e "$DIR/sync-fails" ] && exit 1
	drop=\$(cat "$DIR/drop" 2>/dev/null)
	mkdir -p "$styles/.vale-config"
	for p in a c; do [ "\$p" = "\$drop" ] || mkdir -p "$styles/\$p"; done
	[ "b" = "\$drop" ] || touch "$styles/.vale-config/2-b.ini"
	;;
*) echo '{}' ;;
esac
STUB
	chmod +x "$DIR/bin/vale"
	printf 'StylesPath = styles\nPackages = a.zip, \\\n  b.zip\n[*.md]\nBasedOnStyles = Vale\n' \
		>"$DIR/home/.claude/skills/writing-style/.vale.ini"
	export HOME="$DIR/home" PATH="$DIR/bin:$PATH"
}

@test "voice-check syncs the skill's packages once, then not again" {
	stub_vale
	run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[ "$(grep -c 'sync$' "$DIR/vale.log")" -eq 1 ]
}

@test "voice-check resyncs when the skill's Packages change" {
	stub_vale
	run "$VOICE_CHECK" "$DIR/clean.md"
	sed -i.bak 's/b.zip/c.zip/' "$HOME/.claude/skills/writing-style/.vale.ini"
	run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[ "$(grep -c 'sync$' "$DIR/vale.log")" -eq 2 ]
}

@test "voice-check warns, still lints, and waits an hour after a failed sync" {
	stub_vale
	touch "$DIR/sync-fails"
	run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"aren't fully synced"* ]]
	run "$VOICE_CHECK" "$DIR/clean.md"
	[[ "$output" == *"aren't fully synced"* ]]
	# The second run waits out the hour instead of syncing again.
	[ "$(grep -c 'sync$' "$DIR/vale.log")" -eq 1 ]
	touch -t 200001010000 "$HOME/.claude/skills/writing-style/styles/.voice-check-sync-failed"
	rm "$DIR/sync-fails"
	run "$VOICE_CHECK" "$DIR/clean.md"
	[[ "$output" != *"aren't fully synced"* ]]
	[ "$(grep -c 'sync$' "$DIR/vale.log")" -eq 2 ]
}

@test "voice-check says so when harper-cli is missing" {
	stub_vale
	ln -s "$(command -v jq)" "$DIR/bin/jq"
	PATH="$DIR/bin:/usr/bin:/bin" run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"grammar wasn't checked"* ]]
}

@test "voice-check resyncs when a package never landed" {
	stub_vale
	echo b >"$DIR/drop"
	run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"aren't fully synced"* ]]
	rm "$DIR/drop" "$HOME/.claude/skills/writing-style/styles/.voice-check-sync-failed"
	run "$VOICE_CHECK" "$DIR/clean.md"
	[[ "$output" != *"aren't fully synced"* ]]
	run "$VOICE_CHECK" "$DIR/clean.md"
	[ "$(grep -c 'sync$' "$DIR/vale.log")" -eq 2 ]
}
