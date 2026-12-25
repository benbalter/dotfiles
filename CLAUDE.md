# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Personal dotfiles (public repo `benbalter/dotfiles`, checked out at `~/.files`) that set up macOS with Ansible and Homebrew. The Linux targets are GitHub Codespaces (and other containers) and WSL on a Windows PC, which get a symlink-only install from `install.sh`; on WSL it also installs zsh and points git at Git for Windows' credential manager.

## Commands

```sh
script/bootstrap   # create the Python venv (env/) and install Ansible collections
script/setup       # bootstrap + run the full playbook (prompts for sudo), aliased `apply`; --work (or --personal) records the Mac's profile first
script/update      # update dependencies, not the playbook; aliased to `up`, also runs nightly headless
script/lint        # ansible-lint, yamllint, shellcheck, shfmt, actionlint, rubocop, remark, plus TOML, zsh, git config and Brewfile syntax checks
script/test        # the whole BATS suite (bats test/)
script/doctor      # read-only health check: symlinks, .bak files, brew wrapper, launch agents, last update, packages, security, defaults
script/audit-defaults   # flag config.yml Apple defaults keys that no system binary contains (likely dead)
script/audit-baseline   # read-only audit against NIST mSCP's CIS Level 1 rules, with config.yml's overrides and exceptions
script/bench-shell      # time zsh startup and command lag with zsh-bench, against its noticeable thresholds
script/claude-ai-prefs  # copy claude/preferences.md for pasting into claude.ai; doctor and update warn when the pasted copy is stale
script/install-git-hooks # copy the gitleaks pre-commit hook (.config/git/template) into existing repos under ~/projects
```

- Run one test file: `bats test/config.bats`. Run one test by name: `bats test/install.bats -f 'install.sh links'`.
- Run part of the playbook: `. env/bin/activate && ansible-playbook playbook.yml --tags dotfiles --ask-become-pass`. Tags: `dotfiles`, `directories`, `packages`, `homebrew`, `mise`, `claude`, `languagetool`, `ohmyzsh`, `macos`, `defaults`, `dock`, `security`, `launchagents`, `app-preferences`.
- Preview playbook changes without applying them: add `--check --diff`.
- ansible-lint and yamllint run from the venv, so run `script/bootstrap` first on a fresh checkout.

## Architecture

**Entry points.** `install.sh` is the Codespaces entry point. On macOS it just `exec`s `script/setup`, which runs `playbook.yml`. On Linux it runs its own symlink-only path (common dotfiles, oh-my-zsh, and `script/install-tools` for delta/zoxide/fzf/yq/jq via mise); on WSL, where the clone is at `~/.files`, it also merges `claude/settings.json`. Codespaces skips that merge: its clone lives elsewhere, and the hooks hardcode `~/.files`. That makes `install.sh` a second, hand-maintained copy of the dotfile list. The playbook is macOS-only and fails fast elsewhere. Windows has its own entry point, [`windows/setup.ps1`](windows/setup.ps1); read [`.claude/rules/windows.md`](.claude/rules/windows.md) before changing anything in [`windows/`](windows/).

**`config.yml` drives the playbook.** It holds the dotfile lists, macOS defaults and directories. Lists are split `*_common` (linked everywhere, including by `install.sh`) and `*_macos` (playbook only). Tasks that shouldn't run in CI (anything that changes the runner's system or security settings) are guarded with `when: not is_ci`.

**Adding a dotfile** touches several places, and `test/config.bats` (lists against the repo) and `test/install.bats` (`install.sh` against the lists) fail if they drift apart:

- If it sits at the same path in the repo and in `$HOME`, add it to `dotfiles_files_common` or `dotfiles_files_macos`.
- If the paths differ, add a `src`/`dest` pair to `dotfile_links_common`.
- Every common entry must also be linked in `install.sh`. Anything that breaks without macOS or a desktop (1Password agent or signer, pinentry-mac, gh as the only git credential helper) belongs in the macOS list, or it breaks Codespaces. Commit signing and the gh credential helper live in `.gitconfig.macos` for this reason: in `.gitconfig` they overrode Codespaces' own signing and credentials, and every commit failed.
- The playbook and `install.sh` move any existing non-symlink target to `.bak` (or `.bak.<epoch>` if a `.bak` already exists) before linking.

**Homebrew.** The `Brewfile` is macOS-only, and `.Brewfile` is a symlink to it so `brew bundle --global` finds it. `script/update`, `script/doctor` and `script/clean` skip Homebrew on Linux.

- This Mac runs plain Homebrew, owned by the login user. The repo still supports a **Workbrew**-managed Mac (where `brew` runs as the `workbrew` user through `/opt/workbrew/bin/brew`): the playbook, `lib/globals`, `script/update` and `script/doctor` detect the wrapper and adapt, and the playbook skips the `geerlingguy.mac.homebrew` role there, whose chown tasks break Workbrew. CI covers only the plain-Homebrew path.
- Global npm CLIs belong in `.config/mise/config.toml` as `npm:` entries, not in the Brewfile. They first moved there because Brewfile `npm` entries failed against Workbrew's node prefix; mise also keeps them independent of Homebrew's node.

**`script/update` runs headless** from a nightly launchd job with a minimal `PATH` and no TTY. Anything interactive (sudo prompts, cask upgrades, `script/audit-casks`) must be guarded with `[ -t 1 ]`. Wrap each step in `step`, which records a failure without stopping the rest; the run exits 1 with a list of failed steps, and records the run in `~/.local/state/dotfiles/update-status` for `script/doctor`. It updates dependencies only: it never runs the playbook, and housekeeping (`brew autoremove`/`cleanup`, mole) is `script/clean`, run by hand. Applying `config.yml` is `script/setup` (aliased `apply`, since it's idempotent), which also runs `script/chrome-policy` and runs `up` only on a machine's first setup; between `apply` runs, `script/doctor` reports drift. Keep it that way: a root job running code from this user-writable repo would be a privilege-escalation path.

**macOS defaults.** Read [`.claude/rules/macos-defaults.md`](.claude/rules/macos-defaults.md) before changing a default, a security setting or a firewall entry in [`config.yml`](config.yml) or [`playbook.yml`](playbook.yml): a system default written to a bare domain reports success and does nothing.

**App preferences.** Third-party app settings that `osx_defaults` can't write (nested arrays, data blobs, keys with dots) live as curated XML plists in `app-preferences/<domain>.plist`, and settings an app keeps in a JSON file it also rewrites (Docker Desktop) live in `app-preferences/json/<path under $HOME>`. Both are merged key by key by `script/app-preferences` (playbook `defaults` tag; `--check` in doctor). Track only keys chosen on purpose, never window frames, license keys or account state; `test/app-preferences.bats` enforces that, since the repo is public.

**`lib/`** (`globals`, `aliases`, `auto-complete`) is sourced by interactive `.zshrc`, so never add `set -e` or `set -u` there.

**Per-machine settings** that shouldn't be in this public repo go in untracked `~/.zshrc.local` and `~/.gitconfig.local`, which `.zshrc` and `.gitconfig` load last, and `~/.ssh/config.local`, which `.ssh/config` includes first (ssh keeps the first value it sees). Environment that the headless `script/update` also needs (a CA bundle) goes in `~/.config/dotfiles/env`, which [`lib/profile`](lib/profile) sources for shells, `update`, `doctor` and the playbook. This Mac's names go there too (`DOTFILES_COMPUTER_NAME`, `DOTFILES_LOCAL_HOSTNAME`); the playbook sets them with `scutil` and leaves a name alone when its variable is unset.

**Backups.** [`script/backup`](script/backup) runs nightly from `script/update` and backs up `config.yml`'s `backup_paths` (Claude Code memory and plans, Stream Deck profiles) with [restic](https://restic.net), encrypted before anything leaves the Mac. Everything that identifies the storage stays out of this public repo: `DOTFILES_BACKUP_REPOSITORY` and `DOTFILES_BACKUP_OP_ITEM` go in the env file, and the restic password and S3 credentials live in the Keychain (service `dotfiles-backup`), copied there from 1Password by `script/backup --setup` so headless runs need no prompt. Never add Claude Code transcripts or `history.jsonl`; `test/backup.bats` rejects them. `script/doctor` fails when no backup has finished in two days.

**Machine profile.** `DOTFILES_PROFILE=work` in that env file marks an employer-managed Mac; the default is `personal`. MDM enrollment can't tell them apart, because a personal Mac may be enrolled too. On a work Mac the playbook (`is_work`) skips `macos_defaults.system`, the computer name and the security setters (FileVault, firewall, update schedule, remote-access daemons, authorizationdb), all of which belong to the MDM. `brew bundle` also skips the [`Brewfile.work-skip`](Brewfile.work-skip) entries via `dotfiles_bundle_skip`: casks and App Store apps are opt-in there (`cask *` / `mas *`, with `!cask <name>` exceptions), while formulae and mise tools (`mise <tool>`, via `MISE_DISABLE_TOOLS`) are skipped one by one; it gives repos whose remote matches `DOTFILES_WORK_GIT_REMOTES` the `DOTFILES_WORK_EMAIL` from the env file, via [`script/git-work-identity`](script/git-work-identity) and an include in `.gitconfig`, so no work email or host appears in this repo (on a work Mac whose `script/doctor` warns under Git identity, follow [MIGRATION.md](MIGRATION.md#after-setup)'s steps, asking for the email and hosts rather than guessing and writing them only to the env file); it also keeps `launch_agents_work_disabled` (the nightly update) disabled and leaves other local accounts alone, and `script/update-brewfile` refuses to run, since a dump would delete those entries. The skip list is a separate file because a dump would wipe conditionals inside the Brewfile. `script/git-work-identity` also points the org's github.com remotes at the work GitHub account (`DOTFILES_WORK_GH_USER`) and writes the gitleaks rules that the template's `pre-commit` and `commit-msg` hooks use to block employer details outside work repos (`DOTFILES_WORK_LEAK_TERMS` adds words). A work Mac signs commits with a local SSH key from `DOTFILES_SSH_SIGNING_KEY`, since 1Password isn't installed there, and `.ssh/config` uses 1Password's agent only where its socket exists. The setup steps are in [MIGRATION.md](MIGRATION.md#work-mac).

**`claude/`** holds the global Claude Code config:

- Read [`.claude/rules/claude-config.md`](.claude/rules/claude-config.md) before changing `claude/`, `.claude/`, [`.config/opencode/`](.config/opencode/) or the playbook's `claude` tasks. It covers what's linked and what's merged, how OpenCode reuses Claude Code's config, and what each hook does.
- Install third-party skills as plugins when they ship one: add them to `enabledPlugins` and `extraKnownMarketplaces` in `claude/settings.json`, and the playbook installs them while `script/update` keeps them current. Vendor installers like `npx impeccable install` copy files into `~/.claude` that nothing tracks or updates, and write their hooks into whichever project you ran them from. Skills with no plugin go in the playbook's `Install Claude skills` loop (`skills add --global`), never copied into `~/.claude/skills` by hand.
- Every marketplace here is code that `script/update` pulls from its default branch and runs, and plugins can ship hooks, MCP servers and `PATH` shims. Before adding one, read its `hooks/hooks.json`, `.mcp.json` and `plugin.json`, prefer publishers you'd trust with a shell, and add only the plugins you'll use rather than a whole marketplace. Skip ones that hook `Bash` or shim CLIs: they'd fight `guard-bash` (Trail of Bits' `gh-cli` is left out for that). A plugin that bundles an MCP server replaces any copy of that server in `~/.claude.json`, so remove the duplicate.
- Keep `autoMode` and `permissions` out of `claude/settings.json`. They name private hosts and this repo is public; a test enforces it.

## Conventions

- Shell scripts are POSIX `sh` and start with `set -eu` plus the `(set -o pipefail) 2>/dev/null && set -o pipefail || true` idiom. shfmt enforces tab indentation (`-i 0 -ci`).
- A script in `claude/` or `.claude/` that calls jq defines the Windows shim right after that idiom (`case $(uname -s) in MINGW* | MSYS* | CYGWIN*) … jq -b …`). jq on Windows ends lines with CRLF, so without `-b` every `$(jq -r …)` value keeps a `\r`: `voice-on-write`'s `*.md` match failed silently, and the status line lost its branch.
- Ansible uses fully qualified module names (`ansible.builtin.*`), and tasks must be idempotent: use `creates:`, `changed_when`, or a stat/check task before a command.
- BATS tests use the `fail()` from `test/test_helper.bash`. bats-support/bats-assert are deliberately not vendored, so the suite runs the same under brew bats-core and apt bats.
- Comments explain *why*, often citing the specific breakage that motivated a workaround. Keep that when editing nearby code.
- Launch agents run through `/bin/sh -c` so the shell expands `$HOME`. launchd doesn't expand `~` or `$HOME` in a plist, and literal `/Users/<name>` paths broke under any other account name. A test rejects `/Users/` in them, and `script/doctor` finds each log from its `>>` redirect.
- `script/lint` runs every linter and lists all failures; add new linters with its `lint` helper rather than a bare command, so one failure can't hide the rest.
- `script/update`, `script/doctor` and `script/clean` read the repo's `Brewfile` directly (not `--global`), so they work before setup links `~/.Brewfile`. Headless, `update` skips casks and `mas` apps.
- In `lib/aliases`, `clean` runs `script/clean`; the git merged-branch cleanup is `gclean`, and `git reset --hard` + `git clean` is `greset`.
