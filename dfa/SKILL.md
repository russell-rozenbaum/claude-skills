---
name: dfa
description: Conduct rigorous data-flow analysis on code using a hybrid LLM+tooling methodology modeled on SOTA research (LLMDFA, IRIS, LATTE). Decomposes into source/sink extraction, call-graph construction, per-function summaries, chain-of-thought trace, and path-feasibility validation. Use when the user asks to trace data, audit flows, find taint paths, model-check a subsystem, hunt injection/SSRF/XSS/deserialization/path-traversal bugs, reason about mutation order or race windows, validate schema-shape invariants, or find control-dependent information leaks. Also use for "where does this value come from?", "where does this variable end up?", "is this user input sanitized?", "can this path be reached?"
---

# Data Flow Analysis (`/dfa`)

A rigorous, decomposition-driven analysis modeled on state-of-the-art LLM+static-analysis research (LLMDFA, IRIS, LATTE, QLPro). Treat this as **model checking**, not casual code reading — it must be powerful enough to catch bugs that survive review.

**Core principle (from LLMDFA):** *Decompose the problem; delegate syntactic work to expert tools; use the LLM for semantic reasoning and path-feasibility judgment.* Hallucinations compound when the LLM tries to do everything. Keep each step small and verifiable.

## When to consult references

This skill is layered. Read only what the task requires:

- **`references/methodology.md`** — Full phase-by-phase protocol with CoT prompting templates. Read when running a non-trivial analysis, or when the summary below is insufficient.
- **`references/llm-research.md`** — SOTA methods with citations (IRIS, LLMDFA, LATTE, QLPro, SemTaint, Artemis, ViTAL). Read when the user asks about technique rationale, or to pick a specialized approach for binary/Android/PHP/Java.
- **`references/languages.md`** — Per-language source/sink catalogs (Python, TS/JS, Rust, Go) with framework-specific patterns. Read during Phase 1 (source/sink extraction) for the target language.
- **`references/tools.md`** — How to delegate to `semgrep`, `codeql`, `ast-grep`, `tree-sitter`, and LSP. Read before Phase 1 or 2 if any of these tools are available in the project.

**Always check which of these tools are installed before starting.** Delegating is how you avoid hallucinations on syntactic questions.

## Phase 0 — Scope

Establish before touching code:

1. **Entry point**: a value, variable, function, endpoint, or module. If unclear, ask.
2. **Flow lens**: taint? mutation? shape? control-dependent? If user says "everything" or doesn't specify, run the **Holistic Default** (all four, below).
3. **Language + tooling**: detect project language; list available analysis tools (`semgrep --version`, `codeql --version`, `ast-grep --version`, LSP presence). If a tool is available, consult `references/tools.md`.

State the scope, lens, and tools in one sentence before starting.

## Phase 1 — Source/Sink Extraction

Identify the boundaries:

- **Sources**: where data-of-interest originates. For taint: untrusted input (HTTP params, file reads, env vars, IPC, deserialization). For mutation: writers. For shape: producers. For control: branch conditions.
- **Sinks**: where data-of-interest is consumed dangerously. For taint: SQL, shell, `eval`, rendering, network, file writes. For mutation: readers depending on invariants. For shape: schema validation, egress. For control: leak channels.
- **Run `scripts/scan_sources_sinks.sh <path>`** for a fast heuristic sweep across common patterns. Cross-check with `references/languages.md` for language-specific patterns.
- If `semgrep` is installed, run its taint-mode rules (`references/tools.md` has one-liners). Feed results into your analysis — don't replace it.
- Distinguish **language-level** sinks (e.g. `eval`, `exec`) from **project-specific** sinks (your own helpers, abstractions).

Output: a list of `(kind, location, rationale)` tuples.

## Phase 2 — Call Graph Construction

Before tracing flows, build the call graph for the relevant subsystem:

1. Find all functions transitively reachable from sources, and all transitively calling into sinks.
2. Build a `caller → callee` map. Flag **indirection points** as analysis uncertainty:
   - Dynamic dispatch (interfaces, virtual methods, traits)
   - Callbacks and higher-order functions
   - Hooks, decorators, middleware chains
   - Reflection, `eval`, dynamic imports
3. Prefer `ast-grep` or `semgrep` for call-site enumeration over raw `grep` — structural queries beat text matching. See `references/tools.md`.
4. Output: a textual edge list. Mark cycles.

This phase is what makes inter-procedural analysis tractable. **Don't skip it.**

## Phase 3 — Per-Function Summaries

For each function on a relevant path, build a **dataflow summary**:

- Inputs (params + closures) and how they flow to outputs (return + side effects).
- State reads and writes.
- Calls made and what's passed through.
- Sanitizers / validators / type guards encountered.
- Branch conditions that gate flow.

Keep summaries short and structured (one paragraph per function max). They're the inputs to Phase 4. This matches LLMDFA's "function summarization" subtask decomposition.

## Phase 4 — Chain-of-Thought Trace

Compose the per-function summaries along the call graph to trace each `(source, sink)` pair end-to-end. **Think out loud.**

For each candidate path:

1. State the source: what data, where, why it's a source.
2. Step through hops: `file:line → file:line → ...`. At each hop, name the transformation (assignment, mutation, function call, normalization, sanitization, branch).
3. State the sink: what reaches it, why it matters.
4. Note any **aliasing** (assignments, references, captures) that broadens the flow.
5. Note any **control-dependent flows** (data influences a branch that influences another flow).

Use **natural-language reasoning**, not just code excerpts. The CoT trace is what catches subtle bugs. (See `references/methodology.md` for prompting templates.)

## Phase 5 — Path Feasibility Validation

For every candidate finding from Phase 4, validate the path is actually reachable:

- Are the branch conditions on the path satisfiable?
- Are the type guards actually constraining?
- Is there a sanitizer that fully neutralizes the flow?
- Is there an early return / exception that aborts the path?
- If an SMT solver (`z3`) is available, encode conditions and check. See `references/tools.md`.

If a path can't be feasibly walked at runtime, **drop it** — or downgrade to "syntactic only — likely false positive."

This phase is the difference between a noisy report and a useful one. IRIS uses exactly this pattern to cut false-positive rates.

## Holistic Default — four lenses

When the user doesn't specify, analyze under **all four**:

1. **Taint flows (security)** — untrusted input → dangerous sink. SQLi, XSS, SSRF, command injection, path traversal, secret exposure, unsafe deserialization.
2. **Mutation / state flows** — who writes shared state, in what order, which readers depend on invariants. Races, TOCTOU, ordering bugs.
3. **Type / shape transformations** — parse → normalize → serialize. Round-trip bugs, validation gaps, schema drift.
4. **Control-dependent (implicit) flows** — data influencing branches whose execution leaks information (timing, conditional writes, error-message leaks).

Label each finding with its lens.

## Output format

### 1. Setup
- Scope (entry point, lens, language, tools available)
- Sources identified (count + table)
- Sinks identified (count + table)
- Call graph summary (functions analyzed, cycles, indirection points flagged)

### 2. Traces
For each `(source, sink)` pair:
- **Path #N**: source → hop → hop → … → sink
- **Reasoning**: chain-of-thought walk
- **Feasibility**: reachable / blocked-by-X / requires-condition-Y
- **Verdict**: real flow / syntactic-only / sanitized

### 3. Findings
Grouped by severity (Critical / Major / Minor / Informational), each with:
- Lens (taint / mutation / shape / control)
- Path (file:line list)
- Why it matters (consequence at runtime)
- Suggested fix or hardening

### 4. Limitations
Be explicit about what was *not* analyzed: dynamic dispatch unresolved, third-party library internals, reflection/eval, async race windows not modeled, missing tooling. Honesty about coverage matters more than appearing thorough — this is what separates useful analysis from noise.

### 5. TL;DR
Two sentences: overall data-flow health, plus the highest-priority concern.

## Tone

Rigorous, methodical, and explicit about uncertainty. This skill is for serious validation work — the user wants confidence in the analysis, not a vibes-check. Show the reasoning chain so they can spot-check it.
