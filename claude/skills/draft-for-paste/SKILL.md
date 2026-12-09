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
  - `voice-check:` the counts `paste-draft` printed, and each warning, suggestion, and Harper grammar hit with what you did (fixed, kept and why, or false positive).
  - `Self-check:` each of writing-style's numbered items as passed, fixed (and what), or not applicable. Don't collapse them into "all passed".
  - A revision gets a fresh receipt.
- Follow "Drafting text for me to paste" in `~/.claude/rules/preferences.md` (already in context, since Claude Code loads user rules every session) for skimmable structure and the prefilled Gmail and Google Calendar links. Those rules live there because claude.ai shares them.
