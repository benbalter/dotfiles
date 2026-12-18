# Work Mac

Managed in [benbalter/dotfiles](https://github.com/benbalter/dotfiles/blob/main/claude/rules/work-mac.md) and linked into `~/.claude/rules/` only on a Mac whose `~/.config/dotfiles/env` sets `DOTFILES_PROFILE=work`, an employer-managed Mac. The macOS rules still apply except where these say otherwise.

- IT's MDM owns system settings, security tools, the proxy and certificates, and managed apps. Don't change, disable, or route around them; if one blocks a task, tell me.
- 1Password isn't installed there, so `op` doesn't work and commits are signed with a local SSH key. Ask where a secret lives rather than assuming `op`, and don't copy personal secrets onto the machine.
- Don't read browser profile files (Chrome's `Bookmarks`, `History`, `Cookies`, `Login Data`, or other browsers' equivalents). The Mac's security tooling flags it. Ask me for an export, or use Claude in Chrome.
- The git hooks there block employer details in commits outside work repos. A block means reword the commit, not `--no-verify`.
