---
name: sticky
description: Labels the current chat with a 1-3 word sticky note so the user can glance back later and know what it was about. With -plus, adds a 1-2 sentence summary of what happened and where it stands. Use only when the user invokes /sticky or /sticky -plus.
argument-hint: "[-plus]"
---

# Sticky

Reply with a sticky-note label for this whole conversation, nothing else.

## Plain `/sticky`

- One line: 1-3 words naming what the chat is about, e.g. `Login bug.` or `Pricing page.`
- Name the main topic, not the last message. Use the user's own words where they have them.
- No preamble, no tool calls, no TLDR, no follow-up question.

## `/sticky -plus` (also `+`, `plus`, `-p`)

- Line 1: the same 1-3 word label, in bold.
- Then 1-2 short sentences: what was done or decided, and what is still open or next. Name concrete artifacts
  (branch, file, PR, link) only if the user would need them to pick up again.
- Nothing more.

Example:

**Login bug.**
Traced the redirect loop to the session cookie path; fix is on branch fix/login-loop. Open: add a test for expired sessions.
