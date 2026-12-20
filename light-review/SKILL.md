---
name: light-review
description: Decides whether a PR, branch, commit or set of changes is technically sound and complete (it will hold up in production and delivers its goal), and answers with a verdict (approve, or don't approve yet) plus only the problems that truly block it. Light in feedback only: it does the same depth of investigation as a full code review, but does not judge code quality, and reports no minor issues, nits, code smells, tech debt, style points or optional improvements. Use when the user asks "should we merge this", "is this PR ready", "can I approve this", "light review", "merge check", wants a lenient or non-nitpicky review, a go/no-go on a change, or invokes /light-review. For a full list of findings at every severity, use code-review instead.
---

# Light Review

Answer one question: **is this change technically sound and complete, so that it should be merged as it is?**

- **Sound:** it will hold up in production. It works in ordinary use, fails safely, and breaks nothing that already works.
- **Complete:** it delivers what it set out to deliver. No piece the goal needs is missing or half-done.

How well the code is crafted is not the question. Whether it is the best possible implementation, whether it carries code smells or adds tech debt: that is what a code review judges, and none of it belongs here. Code that is plain, repetitive or inelegant but sound and complete gets approved.

**"Light" describes the feedback, not the effort.** Do the same amount of work as a full code review: read as much, trace as much, check as many routes. What differs is where the attention goes (soundness and completeness, not craft) and what is surfaced (blockers only). An approval here is a claim that every route was checked and nothing serious was found, so a quick skim that ends in "Approve" is a failed review.

Everything that does not change the verdict stays out of the report, because a list of small remarks buries the answer and costs the author time for no real gain.

## 1. Scope

Use the scope the user gave: a PR number, a branch name (compare it with its base, `git diff <base>...<branch>`), a commit, or staged or unstaged changes. With no scope given, review uncommitted changes if there are any; otherwise the current branch against its base. Ask only if neither exists.

State the scope in one line before starting.

## 2. Work out what the change is for

Before judging anything, establish the change's goal, its boundaries and its priorities, stated or not. Read the PR description, the commit messages, the branch name, linked issues and any docs the change itself touches. Then infer what is left unsaid: what the change is deliberately not doing, what it trades away, and how much polish its kind of work calls for (a prototype behind a flag is not a payments migration).

The change is judged against that goal, not against an ideal version of the code.

## 3. Investigate thoroughly

Leniency applies to what gets reported, never to how hard to look. A small or tidy-looking diff gets the same depth as a large one. Cover every route a full review would:

- Read the whole diff, then the code around it: callers, callees, and anything that depends on what changed.
- Trace the data through: where inputs enter, how they are transformed, where state is written.
- Walk the failure paths: bad input, a dependency that errors or times out, partial writes, concurrent use.
- Check both sides of every contract the change touches (API and client, schema and query, migration and code).
- Check security wherever untrusted data or permissions are involved.
- Check that the change does what it set out to do, end to end.
- Read the project's instructions (CLAUDE.md and the like) for hard rules the change must respect.
- Run the project's quick checks (typecheck, unit tests for the touched code) when they are cheap. Follow the project's own rules about heavier test runs.

For a large diff, the routes may be split across subagents. Tell them to return candidate blockers with evidence, and confirm each one yourself before it goes in the report.

## 4. Decide what counts as a blocker

A blocker is something that makes the change unsound or incomplete: it would do real harm, or leave the goal unmet, if the change merged as it is. It must be:

- **Serious.** One of:
  - the change fails at its own goal, or a part the goal needs is missing or unfinished
  - it breaks behaviour that already works and that people rely on
  - it loses, corrupts or exposes data
  - it opens a security hole
  - it crashes or misbehaves in ordinary use
  - it is hard to undo once merged (a migration, published data, a public interface)
  - it directly conflicts with an explicit project rule or a stated requirement
- **Likely.** It happens in realistic use, not only in a contrived case.
- **Caused by this change.** Problems that were already there are not this change's to answer for, unless it makes them clearly worse.
- **Confirmed.** Trace the path or reproduce it before reporting. A wrong blocker costs more than a missed nit, so anything that cannot be confirmed is either checked further or dropped.

Everything else is not a blocker and is left out completely: naming, style, formatting, structure that could be cleaner, code smells, tech debt, a better design that was not chosen, small duplication, refactoring ideas, tests for unlikely paths, hypothetical edge cases, performance with no measurable effect, wording in comments or docs, and anything outside the change's scope.

The test for each candidate: **if the author ignored this and merged, would someone notice and regret it?** If not, it does not appear in the report, in any form. There is no "minor notes" section, no "worth considering", no "non-blocking, but". When in doubt between blocker and not, ask whether the fix is needed or merely nicer; only needed things are reported.

## 5. Report

Keep it short. One of two shapes.

**Approve**

```
**Approve.**

<One or two sentences: what the change does and what was checked, so the approval can be trusted.>
```

Nothing follows it. An approval is not softened with suggestions.

**Don't approve yet**

```
**Don't approve yet.** <N> blocker(s).

1. `path/to/file.ext:LINE`: <what goes wrong, as a concrete case: this input or state leads to this result>
   Fix: <the smallest change that resolves it>
```

List blockers worst first. Each gets a location, the concrete failure and the smallest fix; no severity labels, no essay on principles. If every blocker is a quick fix, say so in the first line ("one small fix"), so the author knows the change is close.

Two additions are allowed, one line each, and only when they apply:

- **Not checked:** something that bears on the verdict could not be verified (for example, a migration that could not be run). Say what, so the approval is not read as covering it.
- **Outside this change:** a serious problem that was already there and was found in passing. Mark it as not affecting the verdict.

## 6. After the report

Change nothing. This is a read-only check; fixes wait for the user to ask.
