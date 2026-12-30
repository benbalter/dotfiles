---
name: draft-for-paste
description: How to hand Ben text he'll paste somewhere else (email, text message, Slack, LinkedIn post, PR or issue comment) or an event he'll add to his calendar. Covers the voice check and its receipt, clipboard copies, LinkedIn formatting, skimmable structure, and prefilled Gmail and Google Calendar links. Use whenever you draft or revise such a message or event.
---

# Drafting text for me to paste

Load the `writing-style` skill too when the draft is in my voice.

- Write the draft to a scratch `.md` file and copy it with `paste-draft FILE.md` (macOS), which runs `voice-check` first and refuses to copy on an error or em dash. The terminal's quote bar comes along when I copy a draft, so do this whenever you show one, and again after every revision. Links in the Markdown paste as hyperlinks. `guard-bash` denies `pbcopy` and `NSPasteboard`, so there's no other way to the clipboard; `paste-draft --raw` is for non-prose (a command, URL, or code).
- LinkedIn collapses the blank lines in pasted plain text, so copy a LinkedIn draft with `paste-draft --linkedin`, which spaces paragraphs with `<p><br></p>`. Google Chat drops paragraph spacing on a rich paste, so copy a Chat draft with `paste-draft --gchat`, which joins paragraphs with `<br><br>`.
- `voice-check` passing isn't the self-check. Vale catches banned words and some shapes, but you have to catch most structural tells yourself: rule-of-three rhythm, colon setups, "X, not Y" contrasts, and same-shape paragraphs. Run the full self-check from `writing-style` on every draft.
- End every draft you show me with a receipt, one line per item, so I can see the check ran:
  - `Left out:` what you cut to keep the draft short, a few words each, so I can ask for any of it back.
  - `voice-check:` the counts `paste-draft` printed, and each warning, suggestion, and Harper grammar hit with what you did (fixed, kept and why, or false positive).
  - `Self-check:` each of writing-style's numbered items as passed, fixed (and what), or not applicable. Don't collapse them into "all passed".
  - `Fact check:` each name, number, date, and link in the draft, and where you confirmed it.
  - `Empathy check:` how it reads to the person getting it, and to any team it names.
  - `Authenticity check:` each promise the draft makes ("I'll…", a date, an offer to help), plus any feeling, opinion, platitude, or firsthand claim I didn't give you. Cut each one or ask me about it. Otherwise "none".
  - `Taste check:` for a draft that recommends, decides, or proposes something, which line from the Taste section of `preferences.md` decided it and where the draft shows it, plus any line it cuts against and what that costs. Fix a conflict you can't justify. Otherwise "not applicable", since a thank-you or a scheduling note has no design decision in it.
  - A revision gets a fresh receipt.
- Follow "Drafting text for me to paste" in `~/.claude/rules/preferences.md` (already in context, since Claude Code loads user rules every session) for skimmable structure and the prefilled Gmail and Google Calendar links. Those rules live there because claude.ai shares them.

## The voice gate

- It runs [`voice-check`](https://github.com/benbalter/dotfiles/blob/main/claude/bin/voice-check) (Vale with my [vale-styles](https://github.com/benbalter/vale-styles), at suggestion level) on drafts copied with [`paste-draft`](https://github.com/benbalter/dotfiles/blob/main/claude/bin/paste-draft), on PR, issue, and MR bodies and comments, release notes, and `gh api` bodies ([`guard-bash`](https://github.com/benbalter/dotfiles/blob/main/claude/hooks/guard-bash) and [`require-voice`](https://github.com/benbalter/dotfiles/blob/main/claude/hooks/require-voice)), and on Markdown files you write with Write or Edit ([`voice-on-write`](https://github.com/benbalter/dotfiles/blob/main/claude/hooks/voice-on-write); `guard-bash` denies shell redirection into `.md`, which would skip it).
- Errors and dashes (an em dash, `--`, or a spaced ` - ` outside code) block. Warnings and suggestions don't, but the receipt has to say what you did with each.
- Each gate also denies until the session has loaded `writing-style` (a Skill call or a typed `/writing-style`, found in the transcript by [`skill-loaded`](https://github.com/benbalter/dotfiles/blob/main/claude/bin/skill-loaded)). That check passes where there's no transcript or the skill isn't installed (OpenCode, Codespaces).
