# DFA Methodology — Detailed Protocol

Read when running a non-trivial analysis or when SKILL.md's phase summary is insufficient. Contains CoT prompting templates, decomposition checklists, and worked examples.

## Table of contents
- [Phase 0: Scope](#phase-0-scope)
- [Phase 1: Source/Sink Extraction](#phase-1-sourcesink-extraction)
- [Phase 2: Call Graph Construction](#phase-2-call-graph-construction)
- [Phase 3: Per-Function Summaries](#phase-3-per-function-summaries)
- [Phase 4: Chain-of-Thought Trace](#phase-4-chain-of-thought-trace)
- [Phase 5: Path Feasibility Validation](#phase-5-path-feasibility-validation)
- [Cross-cutting: hallucination control](#cross-cutting-hallucination-control)

---

## Phase 0: Scope

Before any analysis, lock down:

| Item | Default | Notes |
|------|---------|-------|
| Entry point | Ask user | Function, endpoint, variable, file |
| Lens | Holistic (all 4) | taint / mutation / shape / control |
| Language | Detect from project | Affects which patterns to look for |
| Tooling available | Detect | `semgrep`, `codeql`, `ast-grep`, `tree-sitter`, `z3`, LSP |
| Depth budget | Ask if expensive | "Just this function," "this subsystem," "whole repo" |

**State the scope in one sentence before starting.** Example:
> "Tracing taint flows from the `/api/upload` HTTP handler through the file-processing subsystem to disk and DB sinks. Python project; semgrep + ast-grep available."

This sentence anchors the rest of the analysis.

---

## Phase 1: Source/Sink Extraction

### Step 1a: Mechanical sweep

Run `scripts/scan_sources_sinks.sh <path>` (or invoke `semgrep` taint-mode rules) for an initial heuristic pass. This catches the obvious patterns. **Don't trust it as exhaustive** — use as a starting point.

### Step 1b: Project-specific sources/sinks

Stock rule sets miss project-internal sinks. Prompt yourself:
> "What internal helpers in this codebase wrap a dangerous primitive? Search for wrappers around `subprocess`, `eval`, raw SQL, file writes, network requests, deserialization."

Use `ast-grep` to find call-sites of suspicious primitives, then trace back one level to find the internal wrappers — those are your project-specific sinks.

### Step 1c: Triple-vote uncertain labels

For each candidate source/sink that isn't obvious, classify it independently 3 times (per QLPro). Use this prompt template:

> Given the function signature and docstring below, classify it for **CWE-$X taint analysis**:
>   - SOURCE: introduces untrusted data
>   - SINK: dangerous consumer of data for $X
>   - NEITHER
> Respond with one word and a one-sentence justification.
>
> ```$lang
> $code
> ```

Repeat 3× with slight prompt variation (e.g., reverse the option order). Take the majority.

### Output

A table:

| Kind | Location | Rationale | Confidence |
|------|----------|-----------|-----------|
| SOURCE | `api/upload.py:42 (handle_upload)` | Reads `request.files["file"]` | High |
| SINK   | `storage/disk.py:88 (write_blob)` | Calls `open(path, "wb")` with caller-controlled path | High |
| SINK?  | `storage/disk.py:120 (atomic_write)` | Wraps write_blob | Medium (project-specific) |

---

## Phase 2: Call Graph Construction

Goal: enumerate the **slice** of the program reachable from sources or reaching sinks.

### Steps

1. **Forward slice from sources:** for each source function, find all functions it calls (transitively).
2. **Backward slice from sinks:** for each sink function, find all functions that call it (transitively).
3. **Intersection** = the subsystem we actually need to analyze. Everything else is irrelevant.

### Tool delegation

- `ast-grep` is excellent for finding call sites of a specific function: `ast-grep --pattern '$FUNC(...)' --lang python`. Wrap in shell loop to recurse.
- `tree-sitter` or LSP `find references` is more accurate for non-trivial cases (overloads, methods).
- For Python: `pyan3` or `pycallgraph` if installed; otherwise grep-based heuristic.
- For TS/JS: `madge`, `dependency-cruiser`.
- For Rust: `cargo-call-stack`, `cargo-callgraph`.

### Indirection — flag, don't ignore

Indirection points where dataflow gets fuzzy. **Always flag, never silently ignore:**

- **Dynamic dispatch:** virtual methods, traits, Java `interface`, Python duck-typing
- **Higher-order:** `map`, callbacks, function refs passed as args
- **Decorators / middleware:** wrapping functions can introduce or strip sanitization
- **Reflection / `eval` / dynamic imports:** call graph cannot be statically resolved
- **Async / event handlers:** callers run in different control flow

Output: edge list + indirection list.

```
caller → callee
api/upload.py:handle_upload → validation/check.py:validate_filename
api/upload.py:handle_upload → storage/disk.py:write_blob
storage/disk.py:write_blob → storage/disk.py:atomic_write
storage/disk.py:atomic_write → builtins:open

Indirection:
- api/upload.py:42 dispatches via `STORAGE_BACKENDS[name]` — runtime-dependent
- middleware in api/__init__.py wraps all handlers (potential sanitizer)
```

---

## Phase 3: Per-Function Summaries

For each function on a relevant path, write a structured summary. Per LLMDFA, this is what makes inter-procedural reasoning tractable.

### Template

```
function: file:line — name(params)
inputs:
  - param1: type, description
  - param2: type
state-reads: [globals, fields read]
state-writes: [globals, fields written]
calls:
  - other_func(param1) → returns X (X flows to return)
  - log(param2)        → side effect only
sanitizers-applied: [list of validation/escape calls in this function]
output:
  - return: derived from {param1 via other_func}
  - side-effects: [writes to disk, DB, network]
gates: [branch conditions that gate the flow]
```

### What to be precise about

- **Aliasing:** if `x = y`, both flow the same data. Note it.
- **Field access:** `obj.x` where `obj` is tainted — `obj.x` is also tainted unless the field is set elsewhere.
- **Mutation through references:** in languages with mutable shared state, who else can see the change?
- **Implicit flow:** `if (taint) { y = 1 }` — `y` carries information about `taint`.

### Length

One paragraph max per function. If it doesn't fit, the function is too big — summarize at the call boundary instead and flag it for deeper review.

---

## Phase 4: Chain-of-Thought Trace

Now compose summaries along the call graph for each (source, sink) pair.

### CoT prompt template

For each candidate path:

```
Path #N: $source_loc → ... → $sink_loc

Step 1 — Source: $source_loc emits $data_description.
  This is untrusted because: $reason.

Step 2 — Hop $loc: receives $data via $param_name.
  Transformation: $what_happens_to_data.
  Sanitizer present? $yes/no — describe if yes.
  Branch gate? $yes/no — describe condition if yes.

Step 3 — Hop ...
  ...

Step N — Sink: $sink_loc consumes $final_form.
  Why dangerous: $impact.

Aliases observed: $list
Implicit flows observed: $list
Open questions: $list
```

### Discipline

- **Walk every hop** — don't summarize "and then it gets to sink." Explicit hops catch transformations you'd otherwise miss.
- **Name each transformation** — assignment, function call, mutation, normalization, sanitization, cast, string concat. The act of naming forces you to inspect.
- **Quote the actual code** at the source, sink, and any sanitizer hops. Don't paraphrase critical lines.
- **Distinguish "taint reaches sink"** from "taint reaches sink **in dangerous form**". A sanitized value that reaches a sink is fine.

---

## Phase 5: Path Feasibility Validation

Per IRIS: this phase decides false-positive rate. Most reports fail here.

### Checklist for each candidate finding

1. **Branch satisfiability:** can all branch conditions on the path be true simultaneously?
   - Look for contradictions (`if x > 0` ... `if x < 0` upstream).
   - If `z3` is available, encode and check (see `tools.md`).
2. **Type guard tightness:** does a type guard or `instanceof` check actually constrain to a safe subtype?
3. **Sanitizer effectiveness:** does the sanitizer fully neutralize the threat? (e.g., `escape_html` neutralizes XSS but not SQLi.) Match the sanitizer to the sink's threat model.
4. **Early exits:** does the function return / throw / continue before reaching the sink under realistic conditions?
5. **Authentication / authorization:** is the source path actually reachable to an unauthenticated attacker, or is it gated?

### IRIS-style FP filter

For each candidate finding, write a "true/false positive judgment" prompt:

```
Given the path below and the surrounding code context, classify:
  - TRUE_POSITIVE: data flow is real, exploitable, and dangerous
  - FALSE_POSITIVE: path is blocked, sanitized, infeasible, or otherwise safe

Path: ...
Context: ...

Answer with classification + 2-sentence justification.
```

This judgment, with full context, dramatically cuts noise.

### Verdict scale

For each candidate path:

- **REAL** — feasible end-to-end, no effective sanitizer, exploitable
- **REQUIRES** — feasible only under specific runtime conditions; document them
- **SANITIZED** — sanitizer neutralizes the flow before sink
- **INFEASIBLE** — branch conditions or early exits block the path
- **SYNTACTIC_ONLY** — pattern matches but semantics make it harmless

Only **REAL** and **REQUIRES** make it into the final findings. Others go in an appendix.

---

## Cross-cutting: hallucination control

Patterns that show up across LLMDFA, IRIS, QLPro:

1. **Always cite file:line.** Never describe code without the location. If you can't cite it, you didn't read it.
2. **Quote, don't paraphrase, critical code.** Sanitizers, sinks, and source declarations get quoted verbatim.
3. **Explicitly mark uncertainty.** Use `(unverified — needs check)` for anything not directly read. Don't bluff.
4. **Triple-vote critical classifications.** When in doubt, ask 3×.
5. **Outsource to tools.** Anything mechanical → tool. Anything semantic → LLM.
6. **Acknowledge coverage gaps.** Phase 6 of every report = "what was NOT analyzed" — dynamic dispatch unresolved, library internals, async windows, etc.
