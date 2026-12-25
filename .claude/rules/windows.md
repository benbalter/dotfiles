---
paths:
  - "windows/**"
  - ".gitconfig.windows"
  - ".gitattributes"
  - "winget.json"
  - "config.yml"
---

# Windows setup

Windows has its own entry point, [`windows/setup.ps1`](../../windows/setup.ps1) (Windows PowerShell 5.1), with everything Windows-only in [`windows/`](../../windows/). It installs [`winget.json`](../../winget.json), links `config.yml`'s `dotfiles_files_windows` and `dotfile_links_windows` (read with yq, so unlike `install.sh` it holds no copy of the list), and merges `claude/settings.json` with `jq -s '.[0] * .[1]'`, the same semantics as the playbook's recursive combine. Windows-only git settings live in [`.gitconfig.windows`](../../.gitconfig.windows), included by `.gitconfig`. The machine-specific `op-ssh-sign.exe` path goes in `~/.gitconfig.local`. [`.gitattributes`](../../.gitattributes) forces LF, because Claude Code runs the `claude/` hooks through Git Bash there. It also applies [`windows/baseline.ps1`](../../windows/baseline.ps1) (`config.yml`'s `windows_registry` and `windows_startup_disabled`, which `script/doctor` checks), writes `$PROFILE` stubs for [`windows/profile.ps1`](../../windows/profile.ps1), merges [`windows/terminal.json`](../../windows/terminal.json) and [`windows/ghelper.json`](../../windows/ghelper.json) into apps that rewrite their own settings, runs [`windows/tidy.ps1`](../../windows/tidy.ps1), and schedules the nightly `up`. What needs admin is in [`windows/admin.ps1`](../../windows/admin.ps1), which setup never runs. Defender's Controlled Folder Access silently blocks writes to Documents and Desktop from untrusted apps: when a write there does nothing, that's the cause, and `admin.ps1` allows PowerShell through.
