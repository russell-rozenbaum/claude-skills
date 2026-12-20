# Tool Delegation — Outsourcing Syntactic Work

LLMDFA's central thesis: hallucinations drop dramatically when the LLM delegates anything mechanical to a tool. Read this before Phase 1 or 2 to pick the right tool for the job.

## Detection one-liners

Run these at the start of an analysis to learn what's available:

```bash
# Run all in parallel; ignore failures
command -v semgrep >/dev/null && echo "semgrep: $(semgrep --version)"
command -v codeql  >/dev/null && echo "codeql:  $(codeql --version | head -1)"
command -v ast-grep >/dev/null && echo "ast-grep: $(ast-grep --version)"
command -v rg      >/dev/null && echo "ripgrep: $(rg --version | head -1)"
command -v z3      >/dev/null && echo "z3:      $(z3 --version)"
command -v tree-sitter >/dev/null && echo "tree-sitter: $(tree-sitter --version)"
```

Decision: **always prefer the most semantic tool available** for a given query. Hierarchy (most → least semantic):

```
CodeQL > Semgrep (taint mode) > ast-grep > tree-sitter > ripgrep > grep
```

---

## Semgrep

Strengths: fast, multi-language, has built-in **taint mode** with stock rules for OWASP Top 10. Best general-purpose Phase 1 tool.

### Run all stock taint rules on a path

```bash
semgrep --config=p/security-audit --config=p/owasp-top-ten <path>
```

### Language-specific quick scans

```bash
semgrep --config=p/python <path>
semgrep --config=p/javascript <path>
semgrep --config=p/typescript <path>
semgrep --config=p/golang <path>
```

### Custom taint rule (template)

For a project-specific source/sink:

```yaml
# my-rule.yaml
rules:
  - id: my-taint-rule
    mode: taint
    pattern-sources:
      - pattern: $X = request.json["...$ANY"]
    pattern-sinks:
      - pattern: db.query($X)
    pattern-sanitizers:
      - pattern: validate($X)
    message: "User input flows to db.query without validation"
    languages: [python]
    severity: WARNING
```

Run: `semgrep --config=my-rule.yaml <path>`

### Limitation

Semgrep's taint analysis is **intra-procedural by default**. For inter-procedural, use `--pro` (paid) or wire results through CodeQL.

---

## CodeQL

Strengths: deepest semantic analysis, true inter-procedural taint with global dataflow library. Best for whole-repo Phase 4 traces.

### Setup (one-time per language)

```bash
codeql database create <db-name> --language=python --source-root=<repo>
```

### Run a stock query suite

```bash
codeql database analyze <db-name> codeql/python-queries:Security \
  --format=sarif-latest --output=results.sarif
```

### IRIS-style workflow

Per IRIS (ICLR 2025):
1. Build CodeQL DB.
2. Use CodeQL to extract candidate APIs (sources/sinks unfiltered).
3. Prompt LLM to label each as source/sink/none for the target CWE.
4. Inject labels into a CodeQL taint config; rerun.
5. For each result, prompt LLM with path + context: "true positive or false?"

### Limitation

Slow setup, requires successful build for some languages (less so for Python, more so for Java/C++). Not viable for "quick analysis on uncompilable code" — use LLMDFA-style flow for that.

---

## ast-grep

Strengths: fast structural pattern matching across 20+ languages via tree-sitter. Sweet spot between `grep` and full SAST.

### Find all calls to a function

```bash
ast-grep --pattern '$F(...)' --lang python <path>
ast-grep --pattern 'subprocess.$M(...)' --lang python <path>
ast-grep --pattern '$DB.query($Q)' --lang typescript <path>
```

### Find calls with a specific argument shape

```bash
# Python: subprocess with shell=True
ast-grep --pattern 'subprocess.$M($_, shell=True, $$$)' --lang python

# TypeScript: dangerouslySetInnerHTML
ast-grep --pattern 'dangerouslySetInnerHTML={{ __html: $X }}' --lang tsx

# Rust: unsafe blocks
ast-grep --pattern 'unsafe { $$$ }' --lang rust
```

### Best use in this skill

- Phase 2 call-graph construction: enumerate call sites of suspicious primitives.
- Phase 1 sink discovery: find all uses of a known dangerous API.

---

## tree-sitter (direct)

Strengths: language-agnostic AST. Useful when ast-grep doesn't have a built-in pattern for your language, or for custom AST walks.

### Parse a file and dump the AST

```bash
tree-sitter parse <file>
```

### Use in a script

For LLMDFA-style "delegate parsing to a library," wire `tree-sitter` Python bindings:

```python
from tree_sitter import Parser
import tree_sitter_python as tspython
parser = Parser()
parser.set_language(tspython.language())
tree = parser.parse(bytes(open(path).read(), "utf8"))
# walk tree.root_node ...
```

This is what LLMDFA does internally — the LLM proposes "find all call expressions where the callee is `eval`" and a tree-sitter walk verifies / extracts the actual nodes.

---

## z3 / SMT solver

Strengths: validates path conditions are simultaneously satisfiable. Phase 5's secret weapon.

### Use case

Path conditions: `x > 0` upstream, `x < 0` downstream → contradictory → path infeasible.

### Encoding template

```python
from z3 import Int, Solver, sat
x = Int('x')
s = Solver()
s.add(x > 0)
s.add(x < 0)
print(s.check())  # → unsat → path infeasible
```

For string conditions, z3 has a string theory; encoding is more involved but feasible for specific predicates.

### When to actually use

Don't reach for SMT on every path — overkill. Use it when:
- A finding hinges on whether two conditions can hold simultaneously, AND
- Manual reasoning is uncertain, AND
- The cost of a false-positive report is high (e.g., a security audit deliverable)

---

## LSP (language server)

Strengths: project-level rename, find-references, type info. Underused for DFA.

### Use cases

- **Find-references** for a function = call-graph edges (more accurate than ast-grep for overloads, methods).
- **Type-on-hover** = ground-truth types at any expression. Useful for tracking how a value's type narrows along a path.
- **Goto-definition** = follow a callee to its body without grep.

### Interface

LSPs talk JSON-RPC. Tools like `lsp-cli` or scripting via `pylsp`/`typescript-language-server` make them callable. For ad-hoc use, your IDE's "find references" output (copy-pasted) is fine.

---

## Tool selection by task

| Task | Preferred tool | Fallback |
|------|---------------|----------|
| Bulk source/sink scan, OWASP CWEs | Semgrep `--config=p/security-audit` | `scripts/scan_sources_sinks.sh` |
| Inter-procedural taint, whole repo | CodeQL (with IRIS-style LLM labels) | Semgrep Pro, then manual |
| Find all call sites of `$FUNC` | ast-grep | LSP find-references → ripgrep |
| Find structural patterns (`unsafe { }`, `shell=True`) | ast-grep | ripgrep with regex |
| Verify path-condition feasibility | z3 | manual reasoning, document the assumption |
| Find references to a method | LSP | ast-grep, then dedupe |
| Extract AST for custom walk | tree-sitter Python bindings | language-specific parser |

---

## Anti-patterns

1. **Asking the LLM to "find all calls to X" via reading files.** Use ast-grep / LSP. Faster, exhaustive, no hallucinations.
2. **Asking the LLM to "decide if these conditions are satisfiable."** Encode in z3 if it matters.
3. **Trusting `grep` for structural questions.** `grep "eval"` matches strings, comments, documentation. Use ast-grep for "actual call to `eval`".
4. **Running CodeQL on uncompilable code.** Switch to LLMDFA flow (compilation-free) instead.
5. **Trusting Semgrep's intra-procedural taint as inter-procedural.** Default is intra; check before reporting "no flow."
