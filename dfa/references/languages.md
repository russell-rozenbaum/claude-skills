# Language-Specific Sources, Sinks & DFA Patterns

Read during Phase 1 (source/sink extraction) for the target language. Patterns derive from CodeQL's published taint models, Semgrep's rule library, and OWASP guidance.

## Table of contents
- [Python](#python)
- [TypeScript / JavaScript](#typescript--javascript)
- [Rust](#rust)
- [Go](#go)
- [Cross-language: serialization & shape](#cross-language-serialization--shape)

---

## Python

### Sources (untrusted input)

| Category | Patterns |
|----------|---------|
| HTTP request | `flask.request.{args,form,json,files,values,cookies,headers}`, `django.HttpRequest.{GET,POST,FILES,COOKIES,headers,body}`, `fastapi.Request.*`, `starlette.Request.*` |
| CLI | `sys.argv`, `argparse.Namespace.*`, `click.Argument`, `typer` params |
| Env | `os.environ[...]`, `os.getenv(...)` |
| Files | `open(...).read()`, `Path.read_text()`, `csv.reader`, `yaml.safe_load`, `json.load` (when source is untrusted) |
| Network | `urllib.urlopen`, `requests.get(...).{text,json,content}`, `socket.recv` |
| IPC | `multiprocessing.Queue.get`, `subprocess.PIPE` reads |
| Deserialization | `pickle.load`, `marshal.load`, `yaml.load` (unsafe), `dill.load` |

### Sinks (dangerous consumers)

| CWE | Patterns |
|-----|---------|
| Command injection | `os.system`, `subprocess.{run,call,Popen}` with `shell=True`, `os.popen`, `commands.getoutput` |
| SQL injection | Raw cursor `execute(f"...")`, `execute(... % ...)`, `execute(... + ...)`, `text(...)` in SQLAlchemy with f-string |
| XSS | Jinja2 `\|safe`, `Markup(...)`, `flask.render_template_string` with concat, `mark_safe` (Django), direct response writes of HTML |
| SSRF | `requests.{get,post}`, `urllib.urlopen`, `httpx.*`, `aiohttp.ClientSession.*` with caller-controlled URL |
| Path traversal | `open(path)`, `Path(path)`, `shutil.{copy,move}`, `os.remove` with caller-controlled path |
| Deserialization | `pickle.loads`, `yaml.load(...)` without SafeLoader, `eval`, `exec` |
| Code injection | `eval`, `exec`, `compile(..., 'exec')`, `__import__` |
| Template injection | Jinja2 `Environment().from_string(USER_INPUT)`, Mako `Template(USER_INPUT)` |

### Common sanitizers / barriers

- `shlex.quote`, `subprocess.list2cmdline` (still risky — prefer arg lists, not strings)
- `sqlalchemy.bindparam`, parameterized queries (`?` / `%s` placeholders, not f-strings)
- `werkzeug.utils.secure_filename` for paths
- `html.escape`, Jinja2 autoescape (default-on in Flask templates, NOT in `render_template_string` with raw concat)
- `ipaddress.ip_address` + allowlist for SSRF
- `pydantic.BaseModel` validation (constrained types only — `str` alone constrains nothing)

### Framework gotchas

- **Flask**: `render_template` autoescapes; `render_template_string` does too unless explicitly opted out — but `Markup(user_input)` bypasses.
- **Django**: `mark_safe` and `\|safe` filter are the explicit XSS escape hatches. ORM `.raw()` and `.extra()` are the SQL escape hatches.
- **FastAPI**: Pydantic validation on body params is taint-stripping for shape, but not for content (a `str` is still untrusted).
- **SQLAlchemy**: `text("SELECT * WHERE x = :x")` + `.params(x=user)` is safe; `text(f"... {user}")` is not.
- **Subprocess**: `shell=True` is the killer. With `shell=False` and a list of args, command injection is mostly defanged (still watch for argument injection like `--exec`).

---

## TypeScript / JavaScript

### Sources

| Category | Patterns |
|----------|---------|
| HTTP request (Express/Koa) | `req.{body,query,params,cookies,headers,files}` |
| HTTP request (Next.js) | `req.body`, `req.query`, route handler params, `searchParams` |
| HTTP request (Fastify) | `request.{body,query,params,headers}` |
| Browser | `location.{search,hash,href}`, `document.URL`, `document.referrer`, `window.name`, `localStorage`, `sessionStorage`, `postMessage` |
| Browser DOM | `document.cookie`, `document.location.*` |
| CLI | `process.argv`, `process.env` |
| File / network | `fs.readFile`, `fetch(...).text()`, `axios.get(...).data` (when target is untrusted), `WebSocket.onmessage.data` |
| Deserialization | `JSON.parse` (when source is untrusted — not by itself dangerous, but propagates taint) |

### Sinks

| CWE | Patterns |
|-----|---------|
| Command injection | `child_process.{exec,execSync,spawn}` with shell, `shelljs.exec` |
| SQL injection | `db.query(\`SELECT ... \${user}\`)`, raw `pg`/`mysql2` template strings, knex `.raw(...)` |
| XSS (DOM) | `element.innerHTML = ...`, `outerHTML`, `insertAdjacentHTML`, `document.write`, jQuery `.html(...)`, React `dangerouslySetInnerHTML` |
| XSS (server) | Express response writes of unescaped HTML, `res.send(\`<div>\${user}</div>\`)`, EJS `<%-` |
| SSRF | `fetch(url)`, `axios.{get,post}`, `http.request`, `got(url)`, `node-fetch` |
| Path traversal | `fs.{readFile,writeFile,unlink,createReadStream}` with caller-controlled path, `path.join(base, user)` (still vulnerable to `../`) |
| Open redirect | `res.redirect(user_url)`, `location.href = user_url` |
| Code injection | `eval`, `Function(...)`, `setTimeout(string, ...)`, `setInterval(string, ...)`, `vm.runInThisContext` |
| Prototype pollution | `Object.assign({}, user)`, deep merges with `__proto__`/`constructor`/`prototype` keys |

### Common sanitizers

- Parameterized queries: `db.query("SELECT ... WHERE x = ?", [user])`, knex `.where('x', user)`
- DOM: `textContent` (not `innerHTML`), DOMPurify
- React's default escaping (`{user}` is safe; `dangerouslySetInnerHTML` opts out)
- `path.resolve` + prefix check for path traversal
- URL allowlist + `URL` parsing for SSRF / open redirect
- `validator.js`, `zod`, `yup` for schema validation (constrained types only)

### Framework gotchas

- **React**: JSX expressions auto-escape. Refs, `dangerouslySetInnerHTML`, `href` with `javascript:` URLs, `eval`-ish anti-patterns are escape hatches.
- **Next.js**: Server components vs client components — taint scope differs. App Router `cookies()`, `headers()`, dynamic params from `params` are sources.
- **Express**: No autoescape. Sending HTML strings concatenated from `req.*` is XSS.
- **Prisma**: Parameterized by default; `$queryRaw` and `$executeRaw` accept raw strings — vulnerable.
- **TypeScript types do not constrain runtime values.** A `string` from `req.body` is still untrusted no matter what TS says.

### Prototype pollution — TS/JS-specific

A taint-like dataflow where untrusted keys flow into property assignments on shared prototypes. Sources: `JSON.parse(user)`, `qs.parse(user)`. Sinks: deep-merge functions, `Object.assign(target, user)`. Pattern this skill should always check on JS projects with deep merging.

---

## Rust

### Sources

| Category | Patterns |
|----------|---------|
| HTTP (Axum) | `extract::{Query,Path,Json,Form,Multipart}`, `HeaderMap`, `Request` body |
| HTTP (Actix) | `web::{Query,Path,Json,Form}`, `HttpRequest` |
| HTTP (Warp/Rocket) | Filter / handler param types from request |
| CLI | `std::env::args`, `clap` derived structs |
| Env | `std::env::{var,vars}` |
| Files / network | `tokio::fs::read`, `reqwest::get(...).text()`, `TcpStream::read` |
| Deserialization | `serde_json::from_str(user)`, `bincode::deserialize`, `rmp_serde::*` |

### Sinks

| CWE | Patterns |
|-----|---------|
| Command injection | `std::process::Command::new(...).arg(user)` (mostly safe — args are list-form, but watch shell wrappers); `Command::new("sh").arg("-c").arg(user)` is dangerous |
| SQL injection | `sqlx::query(&format!("..."))`, `diesel::sql_query(format!(...))` |
| Path traversal | `std::fs::{read,write}` + caller-controlled `Path` |
| SSRF | `reqwest::Client::*`, `surf::get` with caller-controlled URL |
| Memory unsafety (FFI/unsafe blocks) | `unsafe` casts, raw pointer derefs, `from_raw` constructors with caller-controlled data |
| Deserialization | `unsafe` deserialization, `bincode` with type confusion |

### Common sanitizers

- Parameterized queries: `sqlx::query!("... WHERE x = ?", x)`, Diesel's typed query builder
- `Path::canonicalize()` + prefix check for path traversal
- `url::Url::parse` + allowlist for SSRF
- `serde` schema validation (still — type alone doesn't sanitize content)

### Rust-specific concerns

- **Borrow checker doesn't sanitize.** A `&str` from request body is still untrusted.
- **`unsafe` blocks** are special — they're escape hatches from memory safety. Trace any data flowing into raw pointer ops, transmutes, `from_raw` constructors.
- **FFI boundaries** with C: data from FFI is untrusted by default.
- **Async / Send / Sync**: data flowing between tasks needs ordering analysis (mutation lens). Race conditions show up via `Arc<Mutex<T>>` ordering bugs.

---

## Go

### Sources

| Category | Patterns |
|----------|---------|
| HTTP | `r.URL.{Query,Path,RawQuery}`, `r.{Form,PostForm,FormValue,FormFile,Header,Cookie}`, `r.Body` |
| CLI | `os.Args`, `flag.*` |
| Env | `os.Getenv`, `os.Environ` |
| Files / network | `ioutil.ReadFile`, `http.Get(...).Body`, `net.Conn.Read` |

### Sinks

| CWE | Patterns |
|-----|---------|
| Command injection | `exec.Command("sh", "-c", user)`, `exec.Command(name, args...)` where `name` is user-controlled |
| SQL injection | `db.Exec(fmt.Sprintf("..."))`, `db.Query(fmt.Sprintf("..."))` |
| XSS | `html/template` is autoescape; `text/template` is NOT — using `text/template` for HTML is the classic Go XSS bug |
| SSRF | `http.Get`, `http.Client.Do`, `net.Dial` |
| Path traversal | `os.Open`, `os.ReadFile` with caller-controlled path |

### Common sanitizers

- Parameterized queries: `db.Exec("... WHERE x = $1", x)`
- `html/template` (not `text/template`) for HTML output
- `filepath.Clean` + prefix check (note: `Clean` does NOT prevent traversal alone)
- `net/url.Parse` + host allowlist

### Go-specific concerns

- **`html/template` vs `text/template` confusion** — most common Go XSS bug.
- **`context.Context` cancellation** — unrelated to taint, but worth tracking in mutation/control lens.
- **Goroutine race conditions** — `go fn(x)` capturing shared state. Mutation lens.

---

## Cross-language: serialization & shape

Shape transformations (parse → normalize → serialize) are language-agnostic patterns to watch:

- **Round-trip mismatch:** parsing input with one schema, serializing with another. `JSON.parse` then `JSON.stringify` may drop or reorder fields, breaking signature checks.
- **Number precision drift:** JS `JSON.parse` of large ints loses precision; Python `json.loads` doesn't. Cross-language flows can corrupt IDs.
- **Boolean coercion:** `"false"` → `True` in many languages. Validation must check parsed value, not raw string.
- **Schema validation gaps:** Pydantic / zod / serde validate shape, not content. A `str` field with `<script>` is still XSS-vector if it reaches an HTML sink.
- **Pickle / native serialization** is a code-execution sink in Python, Ruby, PHP. Always treat as code injection.

When tracing across language boundaries (e.g., backend Python → frontend TS), Phase 3 summaries should explicitly model the serialization step as a transformation, not a no-op.
