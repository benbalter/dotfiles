# Work Mac

Managed in [benbalter/dotfiles](https://github.com/benbalter/dotfiles/blob/main/claude/rules/work-mac.md) and linked into `~/.claude/rules/` only on a Mac whose `~/.config/dotfiles/env` sets `DOTFILES_PROFILE=work`, an employer-managed Mac. The macOS rules still apply except where these say otherwise.

- IT's MDM owns system settings, security tools, the proxy and certificates, and managed apps. Don't change, disable, or route around them; if one blocks a task, tell me.
- 1Password isn't installed there, so `op` doesn't work and commits are signed with a local SSH key. Ask where a secret lives rather than assuming `op`, and don't copy personal secrets onto the machine.
- Don't read browser profile files (Chrome's `Bookmarks`, `History`, `Cookies`, `Login Data`, or other browsers' equivalents). The Mac's security tooling flags it. Ask me for an export, or use Claude in Chrome.
- Keep the book's raw text off this disk. Reading the private book repos with `gh api` into the conversation is fine, and so are session transcripts. Don't clone those repos, save chapter text to a file, or leave copies in scratch files. A tool result big enough to get saved to a file counts too, so read one chapter per call and delete any saved output once you're done.
- The git hooks there block employer details in commits outside work repos. A block means reword the commit, not `--no-verify`.
