# @BenBalter's dotfiles

[![CI](https://github.com/benbalter/dotfiles/actions/workflows/ci.yml/badge.svg)](https://github.com/benbalter/dotfiles/actions/workflows/ci.yml)

@BenBalter's development environment and the scripts to initialize it and keep it up to date. Uses [Ansible](https://www.ansible.com) and [Homebrew](https://brew.sh) to set up macOS. On Linux (GitHub Codespaces and devcontainers), `install.sh` symlinks the cross-platform dotfiles and installs a few CLI tools instead.

## What's here

### Scripts

- `script/setup` — Set up all the things (bootstrap + Ansible playbook); `--work` (or `--personal`) first records the Mac's profile (see [Personal and work Macs](#personal-and-work-macs))
- `script/update` — Update all the things (see [Updating](#updating)); aliased to `up`
- `script/doctor` — Read-only health check: symlinks and leftover `.bak` files, the brew wrapper, launch agents, the last update run, missing Brewfile and mise packages, macOS security settings and `config.yml` defaults, and whether the repo is ready for `up`
- `script/bootstrap` — Install Python venv and Ansible dependencies
- `script/ansible` — Run the playbook (prompts for sudo)
- `script/audit-defaults` — Flag `config.yml` Apple defaults keys that no system binary contains anymore (likely dead); run it before adding a key
- `script/bench-shell` — Time zsh's startup and per-command lag with [zsh-bench](https://github.com/romkatv/zsh-bench) and flag anything past its noticeable thresholds
- `script/install-git-hooks` — Copy the gitleaks pre-commit hook into existing repos (`~/projects/*` by default); new clones get it through `init.templateDir`. Leaves other tools' hooks alone
- `script/audit-casks` — Report casks whose apps haven't been opened lately; `--comment` proposes removals in the `Brewfile`
- `script/audit-baseline` — Read-only audit against [NIST mSCP](https://github.com/usnistgov/macos_security)'s CIS Level 1 rules, with `config.yml`'s overrides and exceptions; `--verbose` lists every rule, `--offline` skips the fetch
- `script/backup` — Encrypted off-site backup of `config.yml`'s `backup_paths` with [restic](https://restic.net), run nightly by `script/update`; `--setup` copies its credentials from 1Password to the Keychain, `--snapshots` lists snapshots, `--restore <dir>` restores the latest
- `script/chrome-policy` — Apply `chrome/policies.json` to Chrome profiles through the Google Workspace Chrome Policy API (via GAM); `--check` shows drift, `--setup` asks questions. `apply` runs it from a terminal
- `script/claude-ai-prefs` — Copy `claude/preferences.md` for pasting into claude.ai; `--check` says whether the pasted copy is stale
- `script/spotlight-exclusions` — Show whether Spotlight skips `config.yml`'s `spotlight_exclusions`; `--apply` writes them (needs sudo), `--indexed` lists what's still indexed
- `script/git-work-identity` — On a work Mac, give work repos the work email and write the leak-guard rules; `--check` reports without writing
- `script/update-brewfile` — Sync the `Brewfile` with what's installed (personal Mac only: on a work Mac the dump would drop every skipped entry)
- `script/clean` — Remove unused Homebrew dependencies and old versions, and run mole's cleanup from a terminal; `--uninstall` also removes everything not in the `Brewfile` (destructive). Aliased to `clean`; `up` doesn't run it
- `script/install-tools` — Install delta, zoxide, fzf and yq on Linux without Homebrew (Codespaces, devcontainer)
- `script/app-preferences` — Merge the settings in `app-preferences/<domain>.plist` into each app's defaults (CleanShot X, Thaw, Safari, keyboard shortcuts), and `app-preferences/json/<path>` into JSON settings files under `$HOME` (Docker Desktop); `--check` shows drift. The playbook's `defaults` tag runs it
- `script/lint` — Run all linters (see [Linting](#linting))
- `script/test` — Run the BATS test suite
- `install.sh` — Codespaces entry point; runs `script/setup` on macOS, a symlink-only install on Linux
- `windows/setup.ps1` — Windows setup: installs `winget.json`, links git and Claude Code config, and merges `claude/settings.json` (see [Windows](#windows))

### Configuration

- Dotfiles (`.gitconfig`, `.zshrc`, etc.) symlinked into `~`
- Shell aliases and globals (`lib/`)
- Launch agents to keep Downloads tidy and dependencies up to date (`Library/`)
- macOS system and user defaults (`config.yml`)
- iPhone and iPad privacy: a profile to AirDrop and a checklist for the rest ([`ios/`](ios/README.md))
- Homebrew packages, casks, Mac App Store apps, and VS Code extensions (`Brewfile`), minus `Brewfile.work-skip` on a work Mac
- Per-machine profile and environment (untracked `~/.config/dotfiles/env`, read by `lib/profile`)

### What gets installed

The `Brewfile` manages formulae, casks, Mac App Store apps, and VS Code extensions. Language runtimes and global npm CLIs are pinned in mise (`.config/mise/config.toml`). Highlights:

| Category       | Examples                                       |
| -------------- | ---------------------------------------------- |
| Languages      | Ruby, Node, Python (pinned via mise), Go, Rust |
| Dev tools      | git, gh, delta, fzf, ripgrep, jq, mise, uv     |
| Linters        | shellcheck, shfmt, actionlint, vale            |
| Infrastructure | docker, act                                    |
| Applications   | Ghostty, VS Code, 1Password, Chrome, and more  |

## Personal and work Macs

The same repo sets up two kinds of Mac. Each machine's profile lives in the untracked `~/.config/dotfiles/env`, and [`lib/profile`](lib/profile) reads it for shells, `up`, `script/doctor` and the playbook.

| | Personal (default) | Work (`DOTFILES_PROFILE=work`) |
| --- | --- | --- |
| Apps | Everything in the `Brewfile` | Casks and Mac App Store apps are opt-in: only the `!cask` lines in [`Brewfile.work-skip`](Brewfile.work-skip) install. It also skips hobby, network-probing, file-sync and personal formulae and mise tools, and Caddy |
| Security and update policy | Set and verified by the playbook | Firewall, FileVault, remote access, System Settings lockdown and update policy left to IT's MDM (`script/doctor` only warns); Gatekeeper, TouchID for `sudo` and no auto-login still applied |
| Login window, computer name | Login window from `config.yml`; names from the untracked env file | Left to IT |
| Nightly `script/update`, `~/Downloads` cleanup | Run from launch agents | Disabled; run `up` by hand |
| Commit and tag signing | Through 1Password | With a local SSH key when the env file sets `DOTFILES_SSH_SIGNING_KEY`, otherwise off (both in `~/.gitconfig.local`) |
| Other local accounts | Get the security baseline | Left alone (usually IT's admin account) |
| `script/update-brewfile` | Runs | Refuses, so a dump can't delete the skipped entries |

MDM enrollment can't tell the two apart, because the personal Mac is enrolled too, so the profile is set explicitly: `script/setup --work` (or `--personal` to switch back). If a Mac looks company-enrolled but isn't on the work profile, `script/doctor` warns.

## Setting up a new machine from scratch

[MIGRATION.md](MIGRATION.md) has the full checklist, for replacing the personal Mac or [adding a work Mac](MIGRATION.md#work-mac). The short version:

### Before you start

Install the Xcode Command Line Tools (`xcode-select --install`). Until then `git` and `python3` are stubs that just prompt for them. On a personal Mac, sign in to the App Store too: the `Brewfile` installs Mac App Store apps through `mas`, and a failed `mas` install stops the playbook partway. A work Mac skips them. Homebrew is installed by the playbook (or, on a Workbrew-managed Mac, left to Workbrew).

### Install

Keep an authenticated sudo session open while setup runs; it covers Homebrew and App Store installs.

```sh
xcode-select --install         # wait for its installer window to finish first
git clone https://github.com/benbalter/dotfiles ~/.files
sudo -v
~/.files/script/setup          # personal Mac
~/.files/script/setup --work   # employer-managed Mac
```

The playbook installs Homebrew and the `Brewfile`, Mac App Store apps, dotfile symlinks, oh-my-zsh, mise runtimes and CLIs, Claude Code settings, the Dock, system and user defaults, and security settings (firewall, Gatekeeper, TouchID for `sudo`, and FileVault). On a work Mac it leaves the firewall, FileVault, remote-access and System Settings lockdowns, update policy, the login window and the computer name to IT. Gatekeeper, TouchID for `sudo`, and turning off automatic login still apply. The first setup then runs `up` (`script/update`) once. Setup is idempotent, so `apply` is an alias for it: run it again to re-apply `config.yml` after a change. It is macOS-only; on Linux, use `install.sh`.

To run part of the playbook, pass tags (`dotfiles`, `packages`, `homebrew`, `mise`, `claude`, `macos`, `defaults`, `dock`, `security`, `ohmyzsh`, …), and add `--check --diff` to preview:

```sh
cd ~/.files && . env/bin/activate
ansible-playbook playbook.yml --tags dotfiles --ask-become-pass
```

### After setup

- **Log out and back in.** FileVault is enabled at logout (personal Mac), and the launch agents (nightly `up`, Downloads cleanup) load at login.
- **1Password:** sign in, then turn on Settings → Developer → **Use the SSH agent** and **Integrate with 1Password CLI**. Git signs commits with the 1Password SSH key and SSH uses its agent, so both fail until this is done.
- **GitHub:** `gh auth login`. Git uses it as its HTTPS credential helper.
- **Work Mac:** set up a separate git identity for work repos, the work GitHub account, and a CA bundle if the network inspects TLS. See [MIGRATION.md](MIGRATION.md#after-setup).
- Run `script/doctor` to confirm everything is linked and healthy.

## Windows

Windows gets git, Claude Code, the apps in `winget.json`, and a per-user settings baseline, but no shell config. [`windows/setup.ps1`](windows/setup.ps1) installs the tools in [`winget.json`](winget.json) (gh, jq, yq, delta, mise, Vale and more) and symlinks `config.yml`'s `dotfiles_files_windows` and `dotfile_links_windows` into `%USERPROFILE%`. That covers `.gitconfig` plus [`.gitconfig.windows`](.gitconfig.windows), the global `CLAUDE.md`, preferences, commands, and skills. It also merges `claude/settings.json` into `~/.claude/settings.json`, so the hooks and status line run through Git Bash, and links the private `writing-style` skill once `gh` is signed in. It's idempotent, so rerun it after a change.

1. Turn on Developer Mode: open `ms-settings:developers` from Win+R (it's under **Settings → System → Advanced** on recent Windows 11 builds). Without it, Windows only lets an administrator create symlinks.
2. In 1Password, turn on **Settings → Developer → Use the SSH agent**. Git signs commits through `op-ssh-sign.exe` (from either the direct or the Microsoft Store install) and uses Windows OpenSSH, which reaches 1Password's agent.
3. Run these in PowerShell:

   ```powershell
   git -c core.autocrlf=input clone https://github.com/benbalter/dotfiles $HOME\.files
   powershell -ExecutionPolicy Bypass -File $HOME\.files\windows\setup.ps1
   gh auth login
   powershell -ExecutionPolicy Bypass -File $HOME\.files\windows\setup.ps1   # again, for writing-style
   ```

`core.autocrlf=input` matters only for that first clone: after it, `.gitattributes` keeps the shell scripts on LF line endings, because Git Bash can't run them with CRLF.

After the first run, use the same commands as on a Mac, from Git Bash. `script/setup` hands off to `setup.ps1` (`--work` and `--personal` are Mac-only), `script/update` runs `winget import` for new and newer packages alongside the mise, Claude plugin, and writing-style updates, and `script/doctor` checks the Windows links, `winget.json`, Developer Mode, the merged Claude Code settings, the 1Password signer, and the baseline.

The baseline is [`windows/baseline.ps1`](windows/baseline.ps1), which applies and checks `config.yml`'s `windows_registry` (privacy, ads, and gaming settings) and `windows_startup_disabled` (apps kept from starting at sign-in), and checks the machine-wide security settings it can't change without admin.

### Gaming

The baseline turns on Game Mode, turns off Game Bar's background recording and mouse acceleration, and keeps game launchers from starting at sign-in. [`.wslconfig`](.wslconfig) caps WSL's memory so a busy WSL session can't crowd out a game. The rest needs admin or lives in an app:

- From an admin PowerShell, run `powershell -ExecutionPolicy Bypass -File $HOME\.files\windows\admin.ps1` once, then reboot. It turns on hardware-accelerated GPU scheduling, lets PowerShell past Defender's Controlled Folder Access (which otherwise blocks the profile and desktop cleanup), and lets your account clear the Public desktop.
- On an ASUS laptop, [G-Helper](https://github.com/seerge/g-helper) (in `winget.json`) replaces Armoury Crate. Set Turbo on AC and Silent on battery, and auto refresh rate, so the panel runs at full speed plugged in.
- `script/doctor` warns while either is off.

## GitHub Codespaces

These dotfiles are automatically applied to new Codespaces when configured in your [GitHub settings](https://github.com/settings/codespaces). The `install.sh` script symlinks dotfiles, installs essential CLI tools (`delta`, `zoxide`, `fzf`, `yq`) with mise, sets up oh-my-zsh, and sets zsh as the default shell. macOS-specific configuration (SSH, GPG agent, Homebrew, commit signing through 1Password, etc.) is skipped, so Codespaces' own commit signing and credentials apply. The same path works in any Linux container; it's the only Linux path.

## Windows (WSL)

On Windows, the same `install.sh` runs inside [WSL](https://learn.microsoft.com/windows/wsl/) (Ubuntu). Install it with `wsl --install -d Ubuntu`, then clone this repository into the WSL home folder rather than under `/mnt/c`, where file access is slow, and run `./install.sh`. On top of the Codespaces setup, it installs zsh (sudo asks for your password), and, if [Git for Windows](https://gitforwindows.org) is installed, points git at its credential manager in `~/.gitconfig.local`. `gb` and `gh --web` open the Windows browser through `wslview`.

## Development

### Updating

Run `up` (alias for `script/update`). It pulls this repo (when the tree is clean), upgrades Homebrew and installs any new `Brewfile` entries, upgrades Mac App Store apps, mise tools (including global npm CLIs), oh-my-zsh, and tldr pages, refreshes this repo's npm/gem/Python/Ansible dependencies, clones or pulls the private `writing-style` Claude Code skill into `~/projects` (linking it into `~/.claude/skills`), and lists pending macOS updates without installing them. It doesn't run the playbook: `apply` (alias for `script/setup`) does that, and on a personal Mac also applies `chrome/policies.json` with `script/chrome-policy` when it has drifted.

A launch agent also runs it nightly at midnight, logging to `~/Library/Logs/dotfiles-update.log`. It reads `~/.config/dotfiles/env` too, so machine-specific settings like a CA bundle apply headless. With no terminal attached, it skips anything that needs a human: cask and App Store upgrades, installing new casks and App Store apps, the `git pull`, and `script/audit-casks`. A failed step doesn't stop the rest, but the run exits non-zero, and `script/doctor` reports which steps failed.

### Testing

A [BATS](https://github.com/bats-core/bats-core) test suite validates configuration integrity:

```sh
script/test
```

Tests cover config file validation, script syntax, permissions and strict-mode headers, shell library sourcing, the machine profile and its Brewfile skips, launch agents' paths, install script behavior (including backups), VS Code font settings, and `script/update`, `script/doctor`, `script/audit-casks` and `script/update-brewfile` (with every external command stubbed out).

### Linting

```sh
script/lint
```

Needs `script/bootstrap` (ansible-lint and yamllint run from the venv), `npm ci` (remark), and `bundle install` (rubocop). Runs every check, even after one fails, then lists the ones that failed:

| Linter       | What it checks           |
| ------------ | ------------------------ |
| ansible-lint | Playbook best practices  |
| yamllint     | YAML syntax              |
| shellcheck   | Shell script correctness |
| shfmt        | Shell formatting         |
| actionlint   | GitHub Actions workflows |
| rubocop      | Ruby files               |
| remark       | Markdown files           |

It also syntax-checks the TOML files, the zsh files (`zsh -n`), `.gitconfig` and `.gitconfig.macos`, and the `Brewfile` (`ruby -c`).

### CI

GitHub Actions runs four parallel jobs on pushes to `main`, on pull requests, and weekly (to catch upstream breakage):

1. **Test** — Full Ansible playbook execution on macOS, a second run to prove it's idempotent, and a `--check` run on the work profile
2. **Lint** — All linters above, on Ubuntu
3. **Unit test** — BATS test suite on macOS
4. **Install Linux** — The Codespaces path: runs `install.sh` on Ubuntu, checks the tools, that zsh loads and that git can commit, then runs the BATS suite there too
5. **Install WSL** — The Windows path: runs `install.sh` in WSL's Ubuntu on a Windows runner, as a sudo user, and checks that it installed zsh and the tools, set the login shell and Git for Windows' credential manager, and that git can commit
