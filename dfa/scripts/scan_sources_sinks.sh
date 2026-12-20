#!/usr/bin/env bash
# Heuristic source/sink scanner for DFA Phase 1.
# Prefers semgrep if installed; falls back to ripgrep with curated patterns.
#
# Usage:  scan_sources_sinks.sh <path> [language]
# Languages: python | typescript | javascript | rust | go | auto (default)
#
# Output: tab-separated kind\tlang\tfile\tline\tmatch
# Pipe into Phase 1's source/sink table — this is a STARTING POINT, not exhaustive.

set -euo pipefail

PATH_ARG="${1:-.}"
LANG_ARG="${2:-auto}"

if [[ ! -e "$PATH_ARG" ]]; then
  echo "error: path not found: $PATH_ARG" >&2
  exit 1
fi

# --- Tool detection ---
HAS_SEMGREP=0
HAS_RG=0
command -v semgrep >/dev/null 2>&1 && HAS_SEMGREP=1
command -v rg      >/dev/null 2>&1 && HAS_RG=1

if [[ $HAS_RG -eq 0 ]]; then
  echo "error: ripgrep (rg) is required. Install via 'brew install ripgrep'." >&2
  exit 1
fi

# --- Prefer semgrep when available ---
if [[ $HAS_SEMGREP -eq 1 ]]; then
  echo "# Using semgrep with stock security rules. Cross-check with ripgrep fallback below." >&2
  semgrep --config=p/security-audit --config=p/owasp-top-ten "$PATH_ARG" \
    --quiet --json 2>/dev/null \
    | python3 -c '
import json, sys
data = json.load(sys.stdin)
for r in data.get("results", []):
    kind = "SINK" if "taint" in r.get("check_id","").lower() or "injection" in r.get("check_id","").lower() else "PATTERN"
    f = r.get("path","?")
    line = r.get("start",{}).get("line","?")
    rule = r.get("check_id","?")
    msg = r.get("extra",{}).get("message","").replace("\n"," ")[:120]
    print(f"{kind}\tsemgrep\t{f}\t{line}\t{rule}\t{msg}")
' || echo "# semgrep produced no results or failed" >&2
  echo "" >&2
  echo "# --- Heuristic ripgrep pass below (catches project-specific patterns semgrep misses) ---" >&2
fi

# --- Heuristic ripgrep patterns ---
# Two-letter prefix in column 1: SO=source, SI=sink, SA=sanitizer-candidate
# Format: kind \t lang \t pattern \t description

scan_lang() {
  local lang="$1"
  local rg_lang_flag=""
  case "$lang" in
    python)     rg_lang_flag="-tpy" ;;
    typescript) rg_lang_flag="-tts -ttsx" ;;
    javascript) rg_lang_flag="-tjs -tjsx" ;;
    rust)       rg_lang_flag="-trust" ;;
    go)         rg_lang_flag="-tgo" ;;
    auto)       rg_lang_flag="" ;;
    *)          rg_lang_flag="" ;;
  esac

  # Patterns: kind | regex | description
  local patterns

  if [[ "$lang" == "python" || "$lang" == "auto" ]]; then
    patterns=$(cat <<'EOF'
SO|request\.(args|form|json|files|values|cookies|headers)|Flask request input
SO|request\.(GET|POST|FILES|COOKIES|headers|body)|Django request input
SO|os\.environ|os\.getenv|Env var read
SO|sys\.argv|CLI argv
SO|pickle\.loads?\(|pickle deserialization (also a sink)
SO|yaml\.load\(|yaml.load without SafeLoader
SI|os\.system\(|Command exec
SI|subprocess\.(run|call|Popen)\(.*shell=True|subprocess shell=True
SI|os\.popen\(|popen
SI|\beval\(|eval
SI|\bexec\(|exec
SI|cursor\.execute\(f|f-string SQL execute
SI|\.execute\(.*%|%-format SQL execute
SI|render_template_string\(|Flask template-string render
SI|Markup\(|Flask Markup escape-hatch
SI|mark_safe\(|Django mark_safe
SI|requests\.(get|post|put|delete)\(|HTTP request (SSRF candidate)
SA|shlex\.quote\(|Shell quoting
SA|secure_filename\(|Werkzeug filename sanitizer
SA|html\.escape\(|HTML escape
SA|bindparam\(|SQL bindparam
EOF
)
    while IFS='|' read -r kind regex desc; do
      [[ -z "$kind" ]] && continue
      rg --no-heading --line-number -tpy "$regex" "$PATH_ARG" 2>/dev/null \
        | sed "s|^|${kind}\tpython\t|" \
        | awk -F: -v desc="$desc" '{print $1"\t"$2"\t"$3"\t"substr($0, index($0,$3)+length($3)+1)"\t"desc}' OFS='\t' \
        || true
    done <<< "$patterns"
  fi

  if [[ "$lang" == "typescript" || "$lang" == "javascript" || "$lang" == "auto" ]]; then
    patterns=$(cat <<'EOF'
SO|req\.(body|query|params|cookies|headers|files)|Express/Koa/Fastify request
SO|searchParams|Next.js searchParams
SO|location\.(search|hash|href)|Browser location
SO|document\.(URL|referrer|cookie)|Browser document source
SO|window\.name|window.name source
SO|process\.argv|process\.env|Node CLI/env
SI|child_process\.(exec|execSync|spawn)|child_process exec
SI|innerHTML\s*=|innerHTML write
SI|outerHTML\s*=|outerHTML write
SI|insertAdjacentHTML\(|insertAdjacentHTML
SI|dangerouslySetInnerHTML|React dangerous HTML
SI|document\.write\(|document.write
SI|\beval\(|eval
SI|new Function\(|Function constructor
SI|\.html\(|jQuery .html()
SI|res\.redirect\(|Open redirect candidate
SI|fetch\(|fetch (SSRF candidate)
SI|axios\.(get|post|put|delete)\(|axios HTTP (SSRF candidate)
SI|\$queryRaw|\$executeRaw|Prisma raw SQL
SA|DOMPurify|DOM sanitizer
SA|textContent\s*=|textContent (safe alternative)
EOF
)
    while IFS='|' read -r kind regex desc; do
      [[ -z "$kind" ]] && continue
      rg --no-heading --line-number -tts -ttsx -tjs -tjsx "$regex" "$PATH_ARG" 2>/dev/null \
        | sed "s|^|${kind}\tts/js\t|" \
        | awk -F: -v desc="$desc" '{print $1"\t"$2"\t"$3"\t"substr($0, index($0,$3)+length($3)+1)"\t"desc}' OFS='\t' \
        || true
    done <<< "$patterns"
  fi

  if [[ "$lang" == "rust" || "$lang" == "auto" ]]; then
    patterns=$(cat <<'EOF'
SO|extract::(Query|Path|Json|Form|Multipart)|Axum extractor
SO|web::(Query|Path|Json|Form)|Actix extractor
SO|std::env::(var|args)|Env/argv
SI|Command::new\("sh"\)|sh -c invocation
SI|sqlx::query\(&format!|sqlx format SQL
SI|sql_query\(format!|Diesel format SQL
SI|\bunsafe\s*\{|unsafe block
SI|reqwest::|HTTP request (SSRF candidate)
SA|canonicalize\(|Path canonicalize
SA|sqlx::query!|sqlx parameterized
EOF
)
    while IFS='|' read -r kind regex desc; do
      [[ -z "$kind" ]] && continue
      rg --no-heading --line-number -trust "$regex" "$PATH_ARG" 2>/dev/null \
        | sed "s|^|${kind}\trust\t|" \
        | awk -F: -v desc="$desc" '{print $1"\t"$2"\t"$3"\t"substr($0, index($0,$3)+length($3)+1)"\t"desc}' OFS='\t' \
        || true
    done <<< "$patterns"
  fi

  if [[ "$lang" == "go" || "$lang" == "auto" ]]; then
    patterns=$(cat <<'EOF'
SO|r\.URL\.(Query|Path|RawQuery)|HTTP URL
SO|r\.(Form|PostForm|FormValue|FormFile|Header|Cookie)|HTTP form/header
SO|r\.Body|HTTP body
SO|os\.(Args|Getenv|Environ)|CLI/env
SI|exec\.Command\("sh", *"-c"|sh -c invocation
SI|fmt\.Sprintf\(.*WHERE|format SQL WHERE
SI|text/template|text/template (XSS-prone for HTML)
SI|http\.Get\(|http.Client|HTTP request (SSRF)
SA|html/template|html/template (autoescape)
SA|filepath\.Clean\(|filepath.Clean
EOF
)
    while IFS='|' read -r kind regex desc; do
      [[ -z "$kind" ]] && continue
      rg --no-heading --line-number -tgo "$regex" "$PATH_ARG" 2>/dev/null \
        | sed "s|^|${kind}\tgo\t|" \
        | awk -F: -v desc="$desc" '{print $1"\t"$2"\t"$3"\t"substr($0, index($0,$3)+length($3)+1)"\t"desc}' OFS='\t' \
        || true
    done <<< "$patterns"
  fi
}

# --- Header ---
echo "# kind=SO(source), SI(sink), SA(sanitizer-candidate)"
echo -e "kind\tlang\tfile\tline\tmatch\tdescription"

scan_lang "$LANG_ARG"

echo "" >&2
echo "# Done. Cross-check with references/languages.md for project-specific patterns." >&2
echo "# Triple-vote uncertain labels (see references/llm-research.md → QLPro)." >&2
