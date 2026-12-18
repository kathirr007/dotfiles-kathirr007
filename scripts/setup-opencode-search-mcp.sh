#!/usr/bin/env bash
#
# setup-opencode-search-mcp.sh — add the TinyFish, Tavily, Exa and Firecrawl
# search MCP servers to your OpenCode config. Nothing else is touched.
#
# Run (no chmod +x needed — pipe straight to bash):
#   curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.sh | bash
#
# Usage:
#   bash setup-opencode-search-mcp.sh                     # interactive, all four providers
#   bash setup-opencode-search-mcp.sh --only exa,tavily   # only these providers
#   bash setup-opencode-search-mcp.sh --yes               # no prompts: OAuth/no-key for all
#   bash setup-opencode-search-mcp.sh --auth exa=env --auth tavily=oauth --auth firecrawl=skip
#   bash setup-opencode-search-mcp.sh --dry-run           # print the entries, write nothing
#
# Options:
#   --only a,b,c          Providers to configure: tinyfish,tavily,exa,firecrawl (default: all)
#   --auth p=mode         Auth mode per provider (repeatable):
#                           oauth      bare remote entry; sign in later via /mcp or
#                                      `opencode mcp auth <name>` (Exa also sets oauth:true)
#                           env        header uses {env:VAR} (default var per provider,
#                           env:VAR    or a custom one after the colon) — key stays in your shell env
#                           skip       leave this provider untouched
#                         Paste-a-key and keep-existing are interactive-only.
#   --yes, -y             Non-interactive: every selected provider gets oauth/no-key
#   --config <path>       OpenCode config file (default: auto-detect, see below)
#   --dry-run             Show what would be written; change nothing
#   -h, --help            This help
#
# What it does:
#   0. makes sure python3 is available (auto-installs on Termux via pkg;
#      elsewhere install python3 and re-run)
#   1. picks your config: --config, else opencode.jsonc/opencode.json in
#      $OPENCODE_CONFIG_DIR or ~/.config/opencode (a jsonc holding only
#      "$schema" next to a real opencode.json means the .json is used)
#   2. asks per provider how its key should be provided — OAuth/no-key,
#      paste a key now (stored in <config-dir>/secrets/<id>-api-key, mode 600,
#      referenced from the config as {file:secrets/<id>-api-key}), an
#      environment variable ({env:...}), keep the existing entry, or skip.
#      Secrets are never written into the config itself and never echoed.
#   3. backs up the config to <file>.bak.<timestamp>, merges only
#      mcp.servers.<id> for the selected providers, preserves everything else,
#      then re-reads the file to verify.
#
# Notes:
#   - Comments in a .jsonc are lost when the file is rewritten (the backup
#     keeps the original). Providers you skip/keep are left exactly as-is.
#   - After running, restart OpenCode (or reload) and check `opencode mcp list`.
#     For OAuth providers, authenticate with `/mcp` inside OpenCode if prompted
#     servers do not connect. TinyFish/Exa/Firecrawl also work with a pasted key.
#
# Windows: use scripts/setup-opencode-search-mcp.ps1
#   irm https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/setup-opencode-search-mcp.ps1 | iex

set -euo pipefail

ALL_PROVIDERS="tinyfish tavily exa firecrawl"
ONLY=""
CONFIG_OVERRIDE=""
YES=0
DRY_RUN=0
AUTH_SPECS=""   # "id=mode;id=mode;" accumulated from --auth

die() { echo "ERROR: $*" >&2; exit 1; }
step() { printf '\033[0;36m> %s\033[0m\n' "$*"; }
ok()   { printf '\033[0;32m+ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m! %s\033[0m\n' "$*" >&2; }

# --- provider metadata --------------------------------------------------------
provider_name() { case "$1" in
  tinyfish) echo "TinyFish" ;; tavily) echo "Tavily" ;;
  exa) echo "Exa" ;; firecrawl) echo "Firecrawl" ;; *) echo "$1" ;; esac; }
provider_url() { case "$1" in
  tinyfish) echo "https://agent.tinyfish.ai/mcp" ;;
  tavily) echo "https://mcp.tavily.com/mcp/" ;;
  exa) echo "https://mcp.exa.ai/mcp" ;;
  firecrawl) echo "https://mcp.firecrawl.dev/v2/mcp" ;; esac; }
provider_header() { case "$1" in
  tinyfish) echo "X-API-Key" ;; tavily|firecrawl) echo "Authorization" ;;
  exa) echo "x-api-key" ;; esac; }
provider_prefix() { case "$1" in
  tavily|firecrawl) echo "Bearer " ;; *) echo "" ;; esac; }
provider_env() { case "$1" in
  tinyfish) echo "TINYFISH_API_KEY" ;; tavily) echo "TAVILY_API_KEY" ;;
  exa) echo "EXA_API_KEY" ;; firecrawl) echo "FIRECRAWL_API_KEY" ;; esac; }
provider_secret() { echo "$1-api-key"; }
# oauth field written in key modes ("false") / oauth mode ("true"), or "" for none.
# Matches the known-good entries: exa/firecrawl disable OAuth when a key is used,
# exa opts into OAuth when keyless; tinyfish/tavily carry no oauth field.
provider_oauth_on_key() { case "$1" in exa|firecrawl) echo "false" ;; *) echo "" ;; esac; }
provider_oauth_on_oauth() { case "$1" in exa) echo "true" ;; *) echo "" ;; esac; }

valid_id() { case " $ALL_PROVIDERS " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

auth_for() {  # auth_for <id> -> override spec or ""
  local id="$1" pair
  local oldIFS="$IFS"; IFS=';'
  for pair in $AUTH_SPECS; do
    IFS="$oldIFS"
    case "$pair" in "$id="*) printf '%s' "${pair#*=}"; return 0 ;; esac
    IFS=';'
  done
  IFS="$oldIFS"
  printf ''
}

# --- args ---------------------------------------------------------------------
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d'; exit 0 ;;
    -y|--yes) YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --only) [ "$#" -ge 2 ] || die "--only needs a value (e.g. --only exa,tavily)"; ONLY="$2"; shift ;;
    --only=*) ONLY="${1#--only=}" ;;
    --auth) [ "$#" -ge 2 ] || die "--auth needs a value (e.g. --auth exa=env)"; AUTH_SPECS="${AUTH_SPECS}$2;"; shift ;;
    --auth=*) AUTH_SPECS="${AUTH_SPECS}${1#--auth=};"; ;;
    --config) [ "$#" -ge 2 ] || die "--config needs a path"; CONFIG_OVERRIDE="$2"; shift ;;
    --config=*) CONFIG_OVERRIDE="${1#--config=}" ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac
  shift
done

SELECTED=""
if [ -n "$ONLY" ]; then
  oldIFS="$IFS"; IFS=','
  for id in $ONLY; do
    IFS="$oldIFS"; id="$(printf '%s' "$id" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
    [ -n "$id" ] || continue
    valid_id "$id" || die "Unknown provider '$id'. Valid: $ALL_PROVIDERS"
    SELECTED="$SELECTED $id"; IFS=','
  done
  IFS="$oldIFS"
else
  SELECTED=" $ALL_PROVIDERS"
fi
[ -n "$(printf '%s' "$SELECTED" | tr -d ' ')" ] || die "No providers selected (--only)."

# validate --auth specs early
if [ -n "$AUTH_SPECS" ]; then
  oldIFS="$IFS"; IFS=';'
  for pair in $AUTH_SPECS; do
    IFS="$oldIFS"
    [ -n "$pair" ] || continue
    pid="${pair%%=*}"; pmode="${pair#*=}"
    valid_id "$pid" || die "Unknown provider in --auth: $pid"
    case "$pmode" in
      oauth|env|skip|env:*) ;;
      paste|keep) die "--auth $pid=$pmode is interactive-only (paste/keep need a prompt); omit it or pick oauth|env|skip" ;;
      *) die "Invalid --auth mode '$pmode' for $pid (oauth|env[:VAR]|skip)" ;;
    esac
    IFS=';'
  done
  IFS="$oldIFS"
fi

# --- python3 ------------------------------------------------------------------
find_python() {
  local c
  for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c "" >/dev/null 2>&1; then echo "$c"; return 0; fi
  done
  return 1
}
PY="$(find_python || true)"
if [ -z "$PY" ]; then
  if [ -n "${TERMUX_VERSION:-}" ] || [ "${PREFIX:-}" = "${PREFIX:+*com.termux*}" ]; then
    step "python3 not found — installing via pkg..."
    pkg install -y python3 >/dev/null 2>&1 || true
    hash -r 2>/dev/null || true
    PY="$(find_python || true)"
  fi
fi
[ -n "$PY" ] || die "python3 is required but was not found.
Install it (Termux: pkg install python3, Debian/Ubuntu: sudo apt install python3,
macOS: brew install python3) and re-run this script."
ok "Using $PY ($("$PY" --version 2>&1 | awk '{print $2}'))"

# --- interactive input (must not steal the curl pipe) -------------------------
TTY_IN=""
if [ "${OPENCODE_SEARCH_MCP_TTY:-}" = "stdin" ]; then
  TTY_IN="/dev/stdin"
elif [ -t 0 ]; then
  TTY_IN="/dev/stdin"
elif { : < /dev/tty; } 2>/dev/null; then
  TTY_IN="/dev/tty"
fi
need_tty() {
  [ -n "$TTY_IN" ] || die "Interactive prompts need a terminal, but none is available (piped run without /dev/tty).
Re-run in a terminal, or go non-interactive: --yes, or --auth <provider>=oauth|env|skip."
}

ask() {  # ask <prompt> -> stdout
  local answer=""
  printf '%s' "$1" > /dev/tty 2>/dev/null || printf '%s' "$1" >&2
  read -r answer < "$TTY_IN" || answer=""
  printf '%s' "$answer"
}
ask_hidden() {  # ask_hidden <prompt> -> stdout (key never echoed on a real tty)
  local answer=""
  printf '%s' "$1" > /dev/tty 2>/dev/null || printf '%s' "$1" >&2
  if [ "$TTY_IN" = "/dev/tty" ] || [ -t 0 ]; then
    read -rs answer < "$TTY_IN" || answer=""
    printf '\n' > /dev/tty 2>/dev/null || true
  else
    read -r answer < "$TTY_IN" || answer=""
  fi
  printf '%s' "$answer"
}

# --- python helper: resolve config + report existing entries, and merge -------
# Shared by both modes via argv[1]. Prints TSV lines.
PYHELPER='
import json, os, pathlib, shutil, sys, time

mode = sys.argv[1]
config_dir = pathlib.Path(sys.argv[2]).expanduser()
override = sys.argv[3] if len(sys.argv) > 3 else ""

def strip_comments(text):
    out = []; i = 0; n = len(text); in_str = False; esc = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if esc: esc = False
            elif c == "\\": esc = True
            elif c == chr(34): in_str = False
            i += 1; continue
        if c == chr(34): in_str = True; out.append(c); i += 1; continue
        if c == "/" and i + 1 < n and text[i+1] == "/":
            while i < n and text[i] not in "\r\n": i += 1
            continue
        if c == "/" and i + 1 < n and text[i+1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i+1] == "/"): i += 1
            i += 2; continue
        out.append(c); i += 1
    return "".join(out)

def strip_trailing_commas(text):
    out = []; i = 0; n = len(text); in_str = False; esc = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if esc: esc = False
            elif c == "\\": esc = True
            elif c == chr(34): in_str = False
            i += 1; continue
        if c == chr(34): in_str = True; out.append(c); i += 1; continue
        if c == ",":
            j = i + 1
            while j < n and text[j] in " \t\r\n": j += 1
            if j < n and text[j] in "}]":
                i += 1; continue
        out.append(c); i += 1
    return "".join(out)

def load(path):
    if not path.exists(): return {}
    text = path.read_text(encoding="utf-8-sig")
    if not text.strip(): return {}
    try:
        return json.loads(strip_trailing_commas(strip_comments(text)))
    except Exception:
        return None  # unparseable

def choose():
    if override:
        return pathlib.Path(override).expanduser().resolve()
    jsonc = config_dir / "opencode.jsonc"
    js = config_dir / "opencode.json"
    if jsonc.exists():
        data = load(jsonc)
        real = isinstance(data, dict) and any(k != "$schema" for k in data)
        if real or not js.exists():
            return jsonc.resolve()
        return js.resolve()
    if js.exists(): return js.resolve()
    return (config_dir / "opencode.jsonc").resolve()

def servers_of(data):
    if not isinstance(data, dict): return {}
    mcp = data.get("mcp")
    if not isinstance(mcp, dict): return {}
    servers = mcp.get("servers")
    return servers if isinstance(servers, dict) else {}

if mode == "resolve":
    target = choose()
    data = load(target)
    print("CONFIG\t" + str(target))
    if data is None:
        print("UNPARSEABLE\t1")
    for pid, entry in servers_of(data).items():
        ref = ""
        if isinstance(entry, dict) and isinstance(entry.get("headers"), dict):
            ref = ";".join(f"{k}={v}" for k, v in entry["headers"].items())
        print("EXISTING\t%s\t%s" % (pid, ref))
elif mode == "merge":
    spec_file, dry = sys.argv[4], sys.argv[5] == "1"
    entries = {}
    for line in pathlib.Path(spec_file).read_text(encoding="utf-8").splitlines():
        if not line.strip(): continue
        pid, url, header, prefix, amode, value, oauth_field = (line.split("\t") + [""] * 7)[:7]
        entry = {"type": "remote", "url": url}
        if oauth_field == "true": entry["oauth"] = True
        elif oauth_field == "false": entry["oauth"] = False
        if amode in ("paste", "env"):
            entry["headers"] = {header: prefix + value}
        entries[pid] = entry
    target = choose()
    print("CONFIG\t" + str(target))
    if dry:
        print("DRYRUN\t" + json.dumps({"mcp": {"servers": entries}}, indent=2))
        sys.exit(0)
    data = load(target)
    if data is None:
        print("UNPARSEABLE\t1"); sys.exit(2)
    if not isinstance(data, dict): data = {}
    data.setdefault("$schema", "https://opencode.ai/config.json")
    mcp = data.get("mcp")
    if not isinstance(mcp, dict): mcp = {}; data["mcp"] = mcp
    servers = mcp.get("servers")
    if not isinstance(servers, dict): servers = {}; mcp["servers"] = servers
    if target.exists():
        backup = target.with_name(target.name + ".bak." + time.strftime("%Y%m%d%H%M%S"))
        shutil.copy2(target, backup)
        print("BACKUP\t" + str(backup))
    target.parent.mkdir(parents=True, exist_ok=True)
    for pid, entry in entries.items():
        servers[pid] = entry
    target.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    # verify by re-reading
    check = servers_of(load(target))
    for pid in entries:
        if pid not in check:
            print("VERIFY_FAIL\t" + pid); sys.exit(3)
    print("MERGED\t" + ",".join(entries.keys()))
else:
    print("unknown mode", file=sys.stderr); sys.exit(9)
'

CONFIG_DIR="${OPENCODE_CONFIG_DIR:-$HOME/.config/opencode}"
# expand a leading ~ in --config / OPENCODE_CONFIG_DIR for the python helper
case "$CONFIG_OVERRIDE" in "~"|"~/"*) CONFIG_OVERRIDE="$HOME${CONFIG_OVERRIDE#~}" ;; esac
case "$CONFIG_DIR" in "~"|"~/"*) CONFIG_DIR="$HOME${CONFIG_DIR#~}" ;; esac

step "Resolving OpenCode config in $CONFIG_DIR ..."
RESOLVE_OUT="$("$PY" -c "$PYHELPER" resolve "$CONFIG_DIR" "$CONFIG_OVERRIDE")" \
  || die "Could not inspect the OpenCode config."
CONFIG_FILE="$(printf '%s\n' "$RESOLVE_OUT" | awk -F'\t' '$1=="CONFIG"{print $2}')"
printf '%s\n' "$RESOLVE_OUT" | grep -q '^UNPARSEABLE' \
  && die "Config $CONFIG_FILE exists but is not parseable JSON/JSONC. Fix or move it, pass --config <path>, and re-run."
[ -n "$CONFIG_FILE" ] || die "Could not resolve a config file."
CFG_DIR="$(dirname "$CONFIG_FILE")"
ok "Config: $CONFIG_FILE"

existing_ref() {  # existing_ref <id> -> current header ref(s) or ""
  printf '%s\n' "$RESOLVE_OUT" | awk -F'\t' -v id="$1" '$1=="EXISTING" && $2==id {print $3}'
}
has_existing() {
  printf '%s\n' "$RESOLVE_OUT" | awk -F'\t' -v id="$1" '$1=="EXISTING" && $2==id {found=1} END{exit !found}'
}

# --- per-provider auth choices -------------------------------------------------
SPEC_FILE="$(mktemp "${TMPDIR:-/tmp}/opencode-search-mcp.XXXXXX")"
trap 'rm -f "$SPEC_FILE"' EXIT
APPLIED=""

for pid in $SELECTED; do
  name="$(provider_name "$pid")"
  url="$(provider_url "$pid")"
  header="$(provider_header "$pid")"
  prefix="$(provider_prefix "$pid")"
  envvar="$(provider_env "$pid")"
  secret="$(provider_secret "$pid")"
  override="$(auth_for "$pid")"
  mode=""; env_value=""; oauth_field=""

  if [ -n "$override" ]; then
    case "$override" in
      oauth) mode="oauth" ;;
      env) mode="env"; env_value="$envvar" ;;
      env:*) mode="env"; env_value="${override#env:}" ;;
      skip) mode="skip" ;;
    esac
  elif [ "$YES" -eq 1 ]; then
    mode="oauth"
  else
    need_tty
    cur="$(existing_ref "$pid")"
    echo ""
    echo "== $name  ($url)"
    if has_existing "$pid"; then
      if [ -n "$cur" ]; then echo "   current: $cur"; else echo "   current: entry present (no header)"; fi
    fi
    echo "   1) OAuth / no key"
    echo "   2) Paste API key now (stored in $CFG_DIR/secrets/$secret, mode 600)"
    echo "   3) Environment variable {env:$envvar}"
    if has_existing "$pid"; then echo "   4) Keep existing entry"; fi
    echo "   0) Skip this provider"
    def="1"; [ -n "$cur" ] && def="4"
    choice="$(ask "   Choose [default $def]: ")"
    [ -n "$choice" ] || choice="$def"
    case "$choice" in
      1) mode="oauth" ;;
      2) mode="paste" ;;
      3) mode="env"; env_value="$envvar" ;;
      4) mode="keep" ;;
      0) mode="skip" ;;
      *) warn "Invalid choice '$choice' — skipping $name."; mode="skip" ;;
    esac
  fi

  case "$mode" in
    skip)
      echo "- $name ($pid): skipped"
      continue ;;
    keep)
      if has_existing "$pid"; then
        echo "- $name ($pid): keeping existing entry"
      else
        warn "$name has no existing entry to keep — using OAuth/no-key."
        mode="oauth"
      fi ;;
  esac

  case "$mode" in
    oauth)
      oauth_field="$(provider_oauth_on_oauth "$pid")"
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$pid" "$url" "$header" "$prefix" "oauth" "" "$oauth_field" >> "$SPEC_FILE"
      ok "$name ($pid): OAuth/no-key entry ($url)"
      ;;
    env)
      [ -n "$env_value" ] || env_value="$envvar"
      if [ -z "${!env_value:-}" ]; then
        warn "$env_value is not set in this shell — set it before starting OpenCode, e.g.: export $env_value=<your-key>"
      fi
      oauth_field="$(provider_oauth_on_key "$pid")"
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$pid" "$url" "$header" "$prefix" "env" "{env:$env_value}" "$oauth_field" >> "$SPEC_FILE"
      ok "$name ($pid): {env:$env_value} header"
      ;;
    paste)
      key="$(ask_hidden "   Paste the $name API key (hidden, Enter to skip): ")"
      if [ -z "$key" ]; then
        warn "No key entered — using OAuth/no-key for $name."
        oauth_field="$(provider_oauth_on_oauth "$pid")"
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$pid" "$url" "$header" "$prefix" "oauth" "" "$oauth_field" >> "$SPEC_FILE"
        ok "$name ($pid): OAuth/no-key entry ($url)"
      else
        mkdir -p "$CFG_DIR/secrets"
        printf '%s' "$key" > "$CFG_DIR/secrets/$secret"
        chmod 600 "$CFG_DIR/secrets/$secret" 2>/dev/null || true
        unset key
        oauth_field="$(provider_oauth_on_key "$pid")"
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$pid" "$url" "$header" "$prefix" "paste" "{file:secrets/$secret}" "$oauth_field" >> "$SPEC_FILE"
        ok "$name ($pid): key stored in $CFG_DIR/secrets/$secret (config references it via {file:...})"
      fi
      ;;
  esac
  APPLIED="$APPLIED $pid"
done

[ -s "$SPEC_FILE" ] || { echo "Nothing to do (all selected providers skipped/kept)."; exit 0; }

# --- merge ---------------------------------------------------------------------
step "Writing mcp.servers to $CONFIG_FILE ..."
MERGE_OUT="$("$PY" -c "$PYHELPER" merge "$CONFIG_DIR" "$CONFIG_OVERRIDE" "$SPEC_FILE" "$([ "$DRY_RUN" -eq 1 ] && echo 1 || echo 0)")" \
  || die "Merge failed (see above). Your original config was not overwritten unless a backup line was printed."
printf '%s\n' "$MERGE_OUT" | awk -F'\t' '$1=="BACKUP"{print "+ Backup: " $2}'
printf '%s\n' "$MERGE_OUT" | awk -F'\t' '$1=="MERGED"{print "+ Merged: " $2}'
if [ "$DRY_RUN" -eq 1 ]; then
  printf '%s\n' "$MERGE_OUT" | awk '/^DRYRUN\t/{sub(/^DRYRUN\t/, ""); show=1} show'
  echo "Dry run — nothing was written."
else
  ok "Verified: $CONFIG_FILE now contains the selected server(s)."
fi

if [ "$DRY_RUN" -ne 1 ] && command -v opencode >/dev/null 2>&1; then
  opencode api post /api/location/reload >/dev/null 2>&1 || true
fi

# --- next steps ----------------------------------------------------------------
cat <<EOF

Next steps:
  1. (Re)start OpenCode, then check:  opencode mcp list
  2. OAuth providers: if a server does not connect, authenticate it from
     inside OpenCode with /mcp (or: opencode mcp auth <name>).
  3. Env-var providers: export the variable(s) in the shell that launches
     OpenCode (TINYFISH_API_KEY, TAVILY_API_KEY, EXA_API_KEY, FIRECRAWL_API_KEY).
  4. Pasted keys live in $CFG_DIR/secrets/ — keep them private; never commit them.
EOF
