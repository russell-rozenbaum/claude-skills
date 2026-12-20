# LLM-Assisted Data Flow Analysis — SOTA Research

Annotated bibliography of the methods this skill is built on. Read when the user asks about technique rationale, or when choosing a specialized approach for a specific language/domain.

## Table of contents
- [LLMDFA (NeurIPS 2024)](#llmdfa-neurips-2024) — foundational decomposition method
- [IRIS (ICLR 2025)](#iris-iclr-2025) — neuro-symbolic, whole-repo, beats CodeQL
- [LATTE (TOSEM 2025)](#latte-tosem-2025) — binary-level taint analysis
- [QLPro](#qlpro) — triple-voting classifier on top of CodeQL specs
- [SemTaint](#semtaint) — multi-agent taint specification extraction
- [Artemis (OOPSLA 2025)](#artemis-oopsla-2025) — PHP SSRF specialist
- [ViTAL (ICSE 2026)](#vital-icse-2026) — Android GUI taint
- [Design takeaways for this skill](#design-takeaways-for-this-skill)

---

## LLMDFA (NeurIPS 2024)

**Citation:** Wang et al. *LLMDFA: Analyzing Dataflow in Code with Large Language Models.* NeurIPS 2024. [arXiv:2402.10754](https://arxiv.org/abs/2402.10754) · [PDF](https://proceedings.neurips.cc/paper_files/paper/2024/file/ed9dcde1eb9c597f68c1d375bbecf3fc-Paper-Conference.pdf) · [code](https://github.com/chengpeng-wang/LLMDFA)

**One-line:** Compilation-free, customizable dataflow analysis that decomposes the job into subtasks and outsources delicate reasoning to external tools.

**Key ideas:**
- Works on **uncompilable code** — no working build required. Huge for fast-moving codebases.
- **Decomposes** the analysis into subtasks:
  1. Source/sink extraction (LLM proposes, parsing library verifies)
  2. Function summarization (LLM writes concise summaries; not monolithic traces)
  3. Path composition (LLM chains summaries along the call graph)
  4. Path feasibility (outsourced to an **automated theorem prover / SMT solver**)
- Each subtask is small enough that hallucinations get caught by a subsequent tool-based check.
- **Results:** 87.10% precision, 80.77% recall; F1 improvements up to +0.35 over prior LLM-alone baselines.

**Why it matters for this skill:** LLMDFA is the blueprint. This skill's phase structure (Phase 1–5) maps directly to LLMDFA subtasks. The "delegate syntactic work to tools" instruction in `SKILL.md` comes from this paper.

---

## IRIS (ICLR 2025)

**Citation:** Li et al. *IRIS: LLM-Assisted Static Analysis for Detecting Security Vulnerabilities.* ICLR 2025. [arXiv:2405.17238](https://arxiv.org/abs/2405.17238) · [OpenReview PDF](https://openreview.net/pdf?id=9LdJDU7E91)

**One-line:** Neuro-symbolic pipeline — LLM infers project-specific taint specs, feeds them into CodeQL, then LLM filters false positives. Beats plain CodeQL.

**Pipeline:**
1. Build project; use CodeQL to extract candidate APIs (imports, internal params).
2. Prompt LLM to **label each API as source / sink / neither** for the target vulnerability class.
3. Compile labels into CodeQL specifications; run CodeQL's taint query.
4. For each alert, feed the path + surrounding context back to the LLM for a **"true positive / false positive" classification**.

**Why it works:** LLM does *inference of project-specific knowledge* (what's a source here?) and *semantic judgment* (is this path plausible?). CodeQL does the heavy graph lifting.

**Results on CWE-Bench-Java:** CodeQL alone detects 27 vulnerabilities. IRIS with GPT-4 detects 55. False discovery rate improves by 5 percentage points. GPT-4's recall against CodeQL's hand-crafted sink specs: **87.11%**.

**Why it matters for this skill:** The "let the LLM filter false positives with the full path in context" step is Phase 5's validation pattern. If CodeQL is available, `tools.md` describes how to replicate IRIS's workflow.

---

## LATTE (TOSEM 2025)

**Citation:** *LLM-Powered Static Binary Taint Analysis.* ACM TOSEM 2025. [DOI: 10.1145/3711816](https://dl.acm.org/doi/10.1145/3711816)

**One-line:** First fully-automated LLM-powered binary taint analysis; found 37 new firmware bugs, 10 assigned CVEs.

**Key ideas:**
- Removes the "human expert hand-writes propagation rules" bottleneck that crippled Emtaint / Arbiter / Karonte.
- LLM infers taint sources, sinks, and propagation semantics directly from disassembled binary.
- Demonstrates LLMs can handle the **spec-writing** problem, not just the trace problem, even with almost no natural-language signal.

**Why it matters for this skill:** Use this reference when the user is doing DFA on compiled artifacts, firmware, or languages where source isn't available. Binary taint is a specialty — don't wing it; point to LATTE's methodology.

---

## QLPro

**Citation:** *QLPro: Automated Code Vulnerability Discovery via LLM and Static Code Analysis Integration.* [arXiv:2506.23644](https://arxiv.org/html/2506.23644v1)

**One-line:** Triple-voting LLM classifier over CodeQL-extracted specs — cheap way to cut LLM hallucinations in source/sink labeling.

**Method:**
- Extract all candidate taint specs from the project via CodeQL.
- Classify each as {source, sink, neither} by querying the LLM **three independent times** and majority-voting.
- Form (source, sink) pairs for downstream taint analysis.

**Why it matters for this skill:** When Phase 1 labels are uncertain, prompt the LLM independently 3× and take the majority. Cheap, effective, no extra infrastructure. General-purpose hallucination reduction trick.

---

## SemTaint

**Citation:** *Multi-Agent Taint Specification Extraction for Vulnerability Detection.* [arXiv:2601.10865](https://arxiv.org/html/2601.10865v1)

**One-line:** Multi-agent system — LLM semantic understanding combined with traditional static analysis — extracts sources, sinks, call edges, and library flow summaries per package.

**Key ideas:**
- Specialist agents: one for source extraction, one for sinks, one for library summaries, one for call-edge resolution.
- Specifications are **per-package**, not monolithic — reflects how real taint varies by library.

**Why it matters for this skill:** On large projects, split source extraction, sink extraction, and summary generation into separate prompt chains rather than one big prompt. Cuts hallucination and keeps each chain focused.

---

## Artemis (OOPSLA 2025)

**Citation:** *Artemis: LLM-Assisted Inter-procedural Path-Sensitive Taint Analysis for SSRF in PHP.*

**One-line:** PHP-specialized SSRF detection using LLM-assisted inter-procedural path-sensitive taint.

**Why it matters for this skill:** If the user is hunting SSRF specifically in PHP, this is the SOTA baseline. The general method — path-sensitive taint + LLM assist — transfers to other web-app languages.

---

## ViTAL (ICSE 2026)

**Citation:** *ViTAL: LLM-Powered Taint Analysis for GUI Field Visualization Auditing in Android.* ICSE 2026. [Details](https://conf.researchr.org/details/icse-2026/icse-2026-software-engineering-in-practice/54/ViTAL-LLM-Powered-Taint-Analysis-for-GUI-Field-Visualization-Auditing-in-Android)

**One-line:** End-to-end Android taint; maps server-side fields to client-side GUI; LLM does code summarization across the JS/Kotlin/Java boundary.

**Why it matters for this skill:** For Android or any cross-boundary analysis (mobile ↔ backend, web ↔ worker), LLM-based code summarization handles the language/serialization gap. Direct inspiration for Phase 3 summaries.

---

## Design takeaways for this skill

Reading across all seven papers, consistent principles emerge:

1. **Decompose relentlessly.** Monolithic "analyze this codebase for bugs" prompts hallucinate. Break into: extract → label → summarize → compose → validate. Each sub-step is small and checkable.
2. **Delegate syntactic work.** Use parsers (tree-sitter, ast-grep), graph engines (CodeQL, Semgrep), and solvers (z3) for anything deterministic. LLMs are for semantic reasoning and spec inference.
3. **LLMs excel at spec inference.** GPT-4 hits 87%+ recall matching expert sink specs. Ask the LLM "is this API a source/sink for $CWE?" — trust it more than you'd expect, but verify with tool checks.
4. **LLMs excel at false-positive filtering.** Feed a candidate path + full context back to the LLM and ask "is this real?" — IRIS shows this cuts FDR substantially.
5. **Triple-voting cuts hallucinations cheaply.** For critical classifications, query 3× and majority-vote.
6. **Project-specific specs beat universal rules.** Every codebase has its own sinks (internal helpers, DSLs). Infer them per-project, don't rely on stock rule sets alone.
7. **Be honest about coverage.** Dynamic dispatch, reflection, native code, async — flag what was skipped. "Found nothing" is worthless if you didn't check half the graph.
