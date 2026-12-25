---
paths:
  - "config.yml"
  - "playbook.yml"
  - "script/audit-defaults"
  - "script/doctor"
  - "script/firewall-extras"
  - "script/other-users"
---

# macOS defaults and security settings

**macOS defaults.** `macos_defaults.system` entries run with `become: true`, so they must use an absolute domain path like `/Library/Preferences/com.apple.foo`. A bare domain writes to root's preferences and has no effect, yet the task still reports success. The playbook reads back each system default and fails unless it matches `config.yml`, which catches this. Unlike other system changes, these deliberately run in CI so that read-back is exercised. Some keys are stripped by their daemon after the write (`AutomaticCheckEnabled`); drive those through their CLI instead. Firewall settings go through `socketfilterfw`, not `defaults`, and automatic update checks through `softwareupdate --schedule`. Settings like these, which only a CLI can change, are one list in `config.yml`, `macos_security_settings`: a read command, the pattern it must (`expect`) or mustn't (`reject`) print, and a setter. The playbook sets and reads back each one and `script/doctor` checks the same list, so adding a setting there covers both. Firewall app entries are an allowlist too: `firewall_allowed_apps` in `config.yml` names the third-party apps allowed incoming connections, and the playbook removes any other allowed entry (each firewall prompt's "Allow" click adds one) via [`script/firewall-extras`](../../script/firewall-extras). A read-back can't tell when macOS has stopped reading a key altogether; `script/audit-defaults` checks for that (run it before adding a key).

`macos_defaults.user` entries marked `all_users: true` are a security baseline that's also written, as each user, for every other local login. The playbook finds those logins with [`script/other-users`](../../script/other-users) (`dscl`: UID ≥ 501, a login shell, not hidden) rather than listing them, so no username lands in this public repo. `script/doctor` uses the same list to warn if one becomes an admin or loses the secure token it needs to unlock FileVault. Everything else in `user` is personal taste and stays on the account that runs the playbook. CI has no second user, so that path is untested there.
