#!/data/data/com.termux/files/usr/bin/bash
#
# update-opencode.sh — re-download the latest OpenCode CLI and re-apply the
# Termux glibc patch. Safe to run any time; a running OpenCode keeps working
# until you restart it.
#
# Run (no chmod +x needed — pipe straight to bash):
#   curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/scripts/update-opencode.sh | bash
#   curl -fsSL ... | bash -s -- 2.3.0     # update to a specific version
#   curl -fsSL ... | bash -s -- --force   # re-download even if already latest
#
# Usage:
#   bash update-opencode.sh            # update to latest
#   bash update-opencode.sh 2.3.0      # update to a specific version
#   bash update-opencode.sh --force    # re-download even if already latest
#
# What it does:
#   0. makes sure the required Termux packages are present and installs any
#      that are missing: curl, tar, patchelf, glibc, glibc-runner
#      (the glibc repo is enabled automatically when needed)
#   1. downloads the linux-arm64 build from npm (same source as the official
#      installer, exact layout the official installer expects)
#   2. patches the ELF interpreter to Termux's glibc loader
#      (patch ONLY the interpreter — never --set-rpath, never run via grun)
#   3. installs it as ~/.opencode/bin/opencode.bin
#   4. (re)creates the ~/.opencode/bin/opencode wrapper
#   5. installs/updates the quality-order + auto-select model-router plugin/config
#
# Note: do NOT use the in-app "/update" command — it cannot detect this
# install layout, and if it ever did, it would overwrite the wrapper with an
# unpatched binary and break the setup. This script is the updater.

set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
BIN_DIR="$HOME/.opencode/bin"
BIN="$BIN_DIR/opencode.bin"
WRAPPER="$BIN_DIR/opencode"
INTERP="$PREFIX/glibc/lib/ld-linux-aarch64.so.1"
GLIBC_REPO_LIST="$PREFIX/etc/apt/sources.list.d/glibc.list"
META_URL="https://opencode.ai/update/api/latest/cli/npm"

FORCE=0
REQUESTED=""
for a in "$@"; do
  case "$a" in
    -f|--force) FORCE=1 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d'; exit 0 ;;
    *) REQUESTED="$a" ;;
  esac
done

die() { echo "ERROR: $*" >&2; exit 1; }

# --- step 0: required packages ------------------------------------------------
ARCH="$(uname -m)"
case "$ARCH" in
  aarch64|arm64) ;;
  *) die "Unsupported architecture '$ARCH' — the OpenCode builds used here are linux-arm64 only." ;;
esac

APT="apt-get"
command -v apt-get >/dev/null 2>&1 || APT="pkg"

# true when a package is installed (falls back to a command/ELF check when
# dpkg-query is not available)
have_pkg() {
  case "$1" in
    glibc) [ -x "$INTERP" ] && return 0 ;;
    glibc-runner) command -v grun >/dev/null 2>&1 && return 0 ;;
  esac
  if command -v dpkg-query >/dev/null 2>&1; then
    dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed' && return 0
  fi
  command -v "$1" >/dev/null 2>&1
}

apt_update() {
  DEBIAN_FRONTEND=noninteractive "$APT" update -y >/dev/null 2>&1 || true
}

apt_install() {
  if [ "$APT" = "pkg" ]; then
    DEBIAN_FRONTEND=noninteractive pkg install -y "$@"
  else
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
      -o Dpkg::Options::=--force-confold "$@"
  fi
}

# glibc + glibc-runner live in the termux-glibc repo, which is not enabled on a
# stock Termux install
ensure_glibc_repo() {
  [ -f "$GLIBC_REPO_LIST" ] && return 0
  echo "Enabling the Termux glibc repository..."
  have_pkg glibc-repo || apt_install glibc-repo || true
  if [ ! -f "$GLIBC_REPO_LIST" ]; then
    mkdir -p "$(dirname "$GLIBC_REPO_LIST")"
    printf '%s\n' \
      '# Termux glibc repository (added by update-opencode.sh)' \
      'deb https://packages-cf.termux.dev/apt/termux-glibc/ glibc stable' \
      > "$GLIBC_REPO_LIST"
  fi
}

ensure_dependencies() {
  local missing=() glibc_missing=() p

  for p in curl tar patchelf python3; do
    have_pkg "$p" || missing+=("$p")
  done

  have_pkg glibc        || glibc_missing+=("glibc")
  have_pkg glibc-runner || glibc_missing+=("glibc-runner")

  if [ "${#glibc_missing[@]}" -gt 0 ]; then
    ensure_glibc_repo
    missing+=("${glibc_missing[@]}")
  fi

  if [ "${#missing[@]}" -eq 0 ]; then
    echo "Packages OK: curl tar patchelf python3 glibc glibc-runner"
    return 0
  fi

  echo "Missing packages: ${missing[*]}"
  command -v "$APT" >/dev/null 2>&1 || die "Missing packages: ${missing[*]}
No package manager (apt-get / pkg) is available — install them manually and re-run."
  echo "Installing them now..."
  apt_update
  apt_install "${missing[@]}" || die "Could not install: ${missing[*]}
Install them manually and re-run:
  apt update && apt install ${missing[*]}"

  local still=()
  for p in "${missing[@]}"; do
    have_pkg "$p" || still+=("$p")
  done
  [ "${#still[@]}" -eq 0 ] || die "Still missing after install: ${still[*]}
Try installing them manually:
  apt update && apt install ${still[*]}"
  echo "Packages installed: ${missing[*]}"
}

ensure_dependencies

# --- model router configuration (run on install and when already up to date)
install_model_router() {
  local config_dir="${OPENCODE_CONFIG_DIR:-$HOME/.config/opencode}"
  local plugin_dir="$config_dir/model-router"
  local config_file="$config_dir/opencode.jsonc"
  if [ ! -f "$config_file" ] && [ -f "$config_dir/opencode.json" ]; then
    config_file="$config_dir/opencode.json"
  fi
  local stamp="$(date +%Y%m%d%H%M%S)"
  mkdir -p "$plugin_dir"
  if ! command -v python3 >/dev/null 2>&1; then
    if command -v pkg >/dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive pkg install -y python3 >/dev/null 2>&1 || true
    elif command -v apt-get >/dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive apt-get update -y >/dev/null 2>&1 || true
      DEBIAN_FRONTEND=noninteractive apt-get install -y python3 >/dev/null 2>&1 || true
    fi
  fi
  if [ -f "$config_file" ]; then cp -a "$config_file" "$config_file.bak.$stamp"; echo "Config backup: $config_file.bak.$stamp"; fi
  if [ -f "$plugin_dir/index.js" ]; then cp -a "$plugin_dir/index.js" "$plugin_dir/index.js.bak.$stamp"; fi
  cat > "$plugin_dir/index.js" <<'OPENCODE_ROUTER_PLUGIN_EOF'
import { Plugin } from "@opencode/plugin"

const CODING_RE = /\b(code|coding|program|programming|debug|debugging|refactor|repository|repo|typescript|javascript|python|rust|golang|java|kotlin|swift|cpp|sql|api|test|tests|bug|compile|build|function|class|component|frontend|backend|database|terminal|shell)\b|\bc\+\+/i
const COMPLEX_RE = /\b(complex|hard|difficult|deep|thorough|detailed|comprehensive|analyze|analysis|reason|reasoning|think|carefully|architecture|design|review|audit|security|migration|optimi[sz]e|prove|research|plan|planning|strategy|compare|trade-?offs?|step by step)\b/i
const SPEED_RE = /\b(quick|fast|speedy|simple|trivial|short|brief|one-liner|one liner|rapid)\b/i
const CHEAP_RE = /\b(cheap|budget|free|lowest cost|cost saving|cost-saving)\b/i
const LONG_CONTEXT_RE = /\b(long context|entire repo|whole repo|full repository|entire repository|whole codebase|entire codebase|large file|huge file|all files|everything in)\b/i
const IMAGE_RE = /\b(image|images|screenshot|screenshots|photo|photos|picture|pictures|diagram|diagrams|visual|vision|scan|chart)\b/i
const PDF_RE = /\b(pdf|document scan)\b/i
const VIDEO_RE = /\b(video|videos|movie|screencast|mp4|screen recording)\b/i
const AUDIO_RE = /\b(audio|voice|speech|mp3|wav|recording)\b/i
const STRONG_NAME_RE = /\b(pro|max|ultra|super|large|reason|reasoning|thinking|think|coder|coding|code|smart|advanced|premium|kimi|mistral|nemotron|muse|flint|ember)\b/i
const WEAK_NAME_RE = /\b(mini|lite|nano|small|tiny|flash|fast|lightweight)\b/i
const BAD_NAME_RE = /\b(safety|guard|moderation|translate|translation|calibration|embedding|embed|classifier|safeguard)\b/i
const COMPLEX_VARIANTS = ["max", "xhigh", "high", "thinking", "reasoning", "medium", "low", "minimal", "none"]
const SIMPLE_VARIANTS = ["minimal", "low", "none", "medium", "high", "max", "xhigh", "thinking", "reasoning"]
const SPEED_VARIANTS = ["minimal", "low", "none", "medium", "high", "max", "xhigh", "thinking", "reasoning"]
const CHEAP_VARIANTS = ["minimal", "low", "none", "medium", "high", "max", "xhigh", "thinking", "reasoning"]

function array(value) {
  return Array.isArray(value) ? value : []
}

function modelList(response) {
  if (Array.isArray(response)) return response
  if (Array.isArray(response?.data)) return response.data
  if (Array.isArray(response?.models)) return response.models
  if (Array.isArray(response?.data?.models)) return response.data.models
  return []
}

function keyFor(model) {
  return `${model.providerID}/${model.id}`
}

function autoModelID(options = {}) {
  return String(options.autoModelID ?? "auto")
}

function autoProviderID(options = {}) {
  return options.autoProviderID ? String(options.autoProviderID) : null
}

function isAutoRef(ref, options = {}) {
  if (!ref || typeof ref !== "object") return false
  const providerID = ref.providerID ?? ref.providerId ?? ref.provider
  const id = String(ref.id ?? ref.modelID ?? ref.model ?? "")
  if (id !== autoModelID(options)) return false
  const configuredProvider = autoProviderID(options)
  return !configuredProvider || !providerID || providerID === configuredProvider
}

function normalizedVariant(ref) {
  const variant = String(ref?.variant ?? "")
  return variant && variant !== "default" ? variant : ""
}

function refKey(ref) {
  if (!ref || typeof ref !== "object") return ""
  const providerID = ref.providerID ?? ref.providerId ?? ref.provider ?? ""
  const id = ref.id ?? ref.modelID ?? ref.model ?? ""
  if (!providerID || !id) return ""
  return `${providerID}/${id}#${normalizedVariant(ref)}`
}

function unwrap(value) {
  return value?.data ?? value
}

function cloneJSON(value, fallback) {
  try {
    return value === undefined ? fallback : JSON.parse(JSON.stringify(value))
  } catch {
    return fallback
  }
}

function nameText(model) {
  return [
    model.id,
    model.modelID,
    model.name,
    model.family,
    model.providerID,
    model.canonical,
    model.description,
  ]
    .filter(Boolean)
    .join(" ")
    .toLowerCase()
}

function variantIDs(model) {
  return array(model.variants)
    .map((variant) => String(variant?.id ?? variant ?? "").toLowerCase())
    .filter(Boolean)
}

function hasAny(values, candidates) {
  return candidates.some((candidate) => values.includes(candidate))
}

function logScore(value, unit, max, offset = 0) {
  if (!Number.isFinite(value) || value <= 0) return 0
  return Math.max(0, Math.min(max, Math.log2(value / unit) * offset))
}

function baseScore(model) {
  if (!model) return -Infinity
  let score = 0
  const capabilities = model.capabilities ?? {}
  const input = array(capabilities.input).map(String)
  const output = array(capabilities.output).map(String)
  const variants = variantIDs(model)
  const name = nameText(model)

  // No benchmark score is exposed by OpenCode. These are conservative
  // capability/quality hints, with exact benchmark data left to `classifier`.
  if ((model.type ?? "chat") === "chat") score += 8
  if (model.enabled === false) score -= 100
  if (model.status === "active") score += 12
  else if (model.status === "beta") score += 4
  else if (model.status === "alpha") score += 0
  else if (model.status === "deprecated") score -= 50

  if (capabilities.tools) score += 30
  if (input.includes("text")) score += 5
  if (output.includes("text")) score += 8
  else score -= 12
  for (const kind of ["image", "video", "pdf", "audio"]) {
    if (input.includes(kind)) score += kind === "image" ? 8 : kind === "pdf" ? 5 : 4
  }
  if (output.some((kind) => kind !== "text")) score += 2
  if (capabilities.temperature) score += 1
  if (array(capabilities.freeform).length) score += 4

  if (variants.length) score += 4
  if (hasAny(variants, ["max", "xhigh", "high", "thinking", "reasoning"])) score += 4
  if (hasAny(variants, ["max", "xhigh"])) score += 2
  if (variants.includes("medium")) score += 1

  if (STRONG_NAME_RE.test(name)) score += 5
  if (WEAK_NAME_RE.test(name)) score -= 3
  if (BAD_NAME_RE.test(name)) score -= 30

  const context = Number(model.limit?.context ?? 0)
  const outputLimit = Number(model.limit?.output ?? 0)
  score += logScore(context, 32768, 12, 2)
  score += logScore(outputLimit, 8192, 6, 1.5)

  return score
}

function releasedAt(model) {
  const value = Number(model.time?.released ?? 0)
  return Number.isFinite(value) ? value : 0
}

function compareModels(a, b, options = {}) {
  const aAuto = isAutoRef(a, options)
  const bAuto = isAutoRef(b, options)
  if (aAuto !== bAuto) return aAuto ? -1 : 1
  return (
    baseScore(b) - baseScore(a) ||
    releasedAt(b) - releasedAt(a) ||
    keyFor(a).localeCompare(keyFor(b))
  )
}

function attachmentText(file) {
  return [
    file?.mime,
    file?.mimeType,
    file?.name,
    file?.uri,
    file?.url,
    file?.description,
    file?.source?.uri,
    file?.source?.url,
  ]
    .filter(Boolean)
    .join(" ")
    .toLowerCase()
}

function addAttachmentRequirements(file, requirements) {
  const text = attachmentText(file)
  const mime = String(file?.mime ?? file?.mimeType ?? "").toLowerCase()
  if (mime.startsWith("image/") || /data:image\//i.test(text) || /\.(png|jpe?g|gif|webp|svg|bmp|heic)(\?|$)/i.test(text)) requirements.inputs.add("image")
  if (mime === "application/pdf" || /data:application\/pdf/i.test(text) || /\.pdf(\?|$)/i.test(text)) requirements.inputs.add("pdf")
  if (mime.startsWith("video/") || /data:video\//i.test(text) || /\.(mp4|mov|webm|mkv|avi)(\?|$)/i.test(text)) requirements.inputs.add("video")
  if (mime.startsWith("audio/") || /data:audio\//i.test(text) || /\.(mp3|wav|m4a|ogg|flac)(\?|$)/i.test(text)) requirements.inputs.add("audio")
}

function requirementsFor(prompt, files) {
  const requirements = { inputs: new Set() }
  if (IMAGE_RE.test(prompt)) requirements.inputs.add("image")
  if (PDF_RE.test(prompt)) requirements.inputs.add("pdf")
  if (VIDEO_RE.test(prompt)) requirements.inputs.add("video")
  if (AUDIO_RE.test(prompt)) requirements.inputs.add("audio")
  for (const file of array(files)) addAttachmentRequirements(file, requirements)
  return requirements
}

function promptScore(model, prompt, requirements) {
  let score = baseScore(model)
  const text = prompt.toLowerCase()
  if (!text && requirements.inputs.size === 0) return score

  const key = keyFor(model).toLowerCase()
  const id = String(model.id ?? "").toLowerCase()
  const name = String(model.name ?? "").toLowerCase()
  const nameAndFamily = nameText(model)
  const capabilities = model.capabilities ?? {}
  const input = array(capabilities.input).map(String)
  const variants = variantIDs(model)

  if (key && text.includes(key)) score += 100
  else if (id && id.length > 3 && text.includes(id)) score += 60
  else if (name && name.length > 3 && text.includes(name)) score += 50

  if (CODING_RE.test(prompt)) {
    if (capabilities.tools) score += 8
    if (/\b(code|coding|coder|program|software|developer|kimi|mistral|nemotron|muse|flint|ember)\b/i.test(nameAndFamily)) score += 6
    if (hasAny(variants, ["high", "max", "xhigh", "thinking"])) score += 3
  }

  if (COMPLEX_RE.test(prompt)) {
    if (hasAny(variants, ["high", "max", "xhigh", "thinking", "reasoning", "medium"])) score += 8
    if (Number(model.limit?.context ?? 0) >= 200000) score += 4
    if (Number(model.limit?.output ?? 0) >= 32768) score += 3
    if (/\b(pro|max|ultra|super|large|reason|reasoning|thinking|think|advanced|kimi|nemotron)\b/i.test(nameAndFamily)) score += 4
  }

  if (LONG_CONTEXT_RE.test(prompt) || prompt.length > 12000) {
    score += logScore(Number(model.limit?.context ?? 0), 32768, 12, 3)
    if (Number(model.limit?.context ?? 0) >= 500000) score += 5
  }

  if (requirements.inputs.has("image") || IMAGE_RE.test(prompt)) {
    if (input.includes("image")) score += 25
    if (input.includes("video")) score += 5
  }
  if (requirements.inputs.has("pdf") || PDF_RE.test(prompt)) {
    if (input.includes("pdf")) score += 25
    else if (input.includes("image")) score += 8
  }
  if (requirements.inputs.has("video") || VIDEO_RE.test(prompt)) {
    if (input.includes("video")) score += 25
    else if (input.includes("image")) score += 8
  }
  if (requirements.inputs.has("audio") || AUDIO_RE.test(prompt)) {
    if (input.includes("audio")) score += 25
  }

  if (SPEED_RE.test(prompt)) {
    if (WEAK_NAME_RE.test(nameAndFamily)) score += 8
    if (hasAny(variants, ["minimal", "low", "none"])) score += 5
    if (/\b(flash|fast|mini|lite)\b/i.test(nameAndFamily)) score += 4
  }

  if (CHEAP_RE.test(prompt)) {
    const prices = array(model.cost)[0]
    const inputCost = Number(prices?.input ?? NaN)
    const outputCost = Number(prices?.output ?? NaN)
    if (Number.isFinite(inputCost) && Number.isFinite(outputCost)) score += Math.max(0, 8 - (inputCost + outputCost) / 4)
    if (WEAK_NAME_RE.test(nameAndFamily)) score += 3
  }

  return score
}

function isChatCandidate(model, options = {}) {
  return (
    model?.enabled !== false &&
    !isAutoRef(model, options) &&
    (model.type ?? "chat") === "chat" &&
    model.status !== "deprecated" &&
    array(model.capabilities?.output).map(String).includes("text") &&
    keyFor(model)
  )
}

function candidateModels(models, options = {}) {
  const chat = modelList(models).filter((model) => model?.enabled !== false && !isAutoRef(model, options) && (model.type ?? "chat") === "chat" && keyFor(model))
  const usable = chat.filter(isChatCandidate)
  return usable.length ? usable : chat
}

function filterCandidates(models, requirements) {
  let pool = models
  const toolCapable = pool.filter((model) => model.capabilities?.tools)
  if (toolCapable.length) pool = toolCapable

  if (requirements.inputs.size) {
    const required = [...requirements.inputs]
    const complete = pool.filter((model) => {
      const input = array(model.capabilities?.input).map(String)
      return required.every((kind) => input.includes(kind))
    })
    if (complete.length) pool = complete
    else {
      const partial = pool.filter((model) => {
        const input = array(model.capabilities?.input).map(String)
        return required.some((kind) => input.includes(kind))
      })
      if (partial.length) pool = partial
    }
  }

  return pool
}

function describeModel(item) {
  const model = item.m
  const firstCost = array(model.cost)[0]
  return JSON.stringify({
    value: keyFor(model),
    name: model.name,
    provider: model.providerID,
    providerModelID: model.modelID,
    family: model.family || null,
    status: model.status,
    tools: Boolean(model.capabilities?.tools),
    input: array(model.capabilities?.input),
    output: array(model.capabilities?.output),
    reasoningVariants: variantIDs(model).filter((variant) => variant !== "none"),
    contextTokens: model.limit?.context ?? null,
    outputTokens: model.limit?.output ?? null,
    released: releasedAt(model) ? new Date(releasedAt(model)).toISOString().slice(0, 10) : null,
    pricePerMillionTokens: firstCost
      ? { input: firstCost.input, output: firstCost.output, cache: firstCost.cache }
      : null,
    heuristicScore: Math.round(item.score * 100) / 100,
    description: model.description || null,
  })
}

function normalizeClassifierModel(value) {
  if (!value) return null
  if (typeof value === "string") {
    const [providerID, ...rest] = value.split("/")
    const idWithVariant = rest.join("/")
    if (!providerID || !idWithVariant) return null
    const [id, variant] = idWithVariant.split("#")
    return { providerID, id, ...(variant ? { variant } : {}) }
  }
  if (typeof value === "object") {
    const providerID = value.providerID ?? value.providerId ?? value.provider
    const id = value.id ?? value.model ?? value.modelID
    if (!providerID || !id) return null
    return { providerID, id, ...(value.variant ? { variant: value.variant } : {}) }
  }
  return null
}

function classifierModelRef(ctx, allModels) {
  const options = ctx.options ?? {}
  const configured = normalizeClassifierModel(options.classifierModel)
  if (configured) return configured

  const decision = modelList(allModels).find(
    (model) => model.type === "decision" && model.enabled !== false && model.providerID === "opencode",
  ) ?? modelList(allModels).find((model) => model.type === "decision" && model.enabled !== false)

  if (decision) return { providerID: decision.providerID, id: decision.id }
  return { providerID: "opencode", id: "jev-1.13-free" }
}

async function chooseWithClassifier(ctx, shortlist, prompt, requirements, allModels) {
  if (!ctx.experimental?.generate?.decisions || shortlist.length === 0) return null

  const byKey = new Map(shortlist.map((item) => [keyFor(item.m), item.m]))
  const candidates = shortlist.map(describeModel).join("\n")
  const requiredInputs = [...requirements.inputs]
  const instructions = `Choose the single best available model for the user's prompt.

Consider actual capability fit, task difficulty, instruction following, coding/reasoning needs, tools, multimodal needs, context/output size, reliability status, recency, and explicit user requests. Prefer a model that can complete the whole task well. Do not choose a cheaper or faster model unless the user asks or the task is simple. If the user names a model, choose it when it is listed. Choose only one returned "value". Do not invent model IDs.

Required input kinds inferred from attachments/prompt: ${requiredInputs.length ? requiredInputs.join(", ") : "text only"}

Candidates (value, metadata, heuristicScore):
${candidates}`

  const result = await ctx.experimental.generate.decisions({
    model: classifierModelRef(ctx, allModels),
    input: [
      {
        type: "text",
        text: `User prompt:\n${prompt.slice(0, 12000)}${prompt.length > 12000 ? "\n[prompt truncated]" : ""}`,
      },
    ],
    questions: [
      {
        type: "choice",
        name: "best_model",
        instructions,
        choices: shortlist.map((item) => ({
          value: keyFor(item.m),
          description: `${item.m.name}; ${array(item.m.capabilities?.input).join(",") || "text"} input; tools=${Boolean(item.m.capabilities?.tools)}; context=${item.m.limit?.context ?? "unknown"}`,
        })),
      },
    ],
  })

  const answer = array(result?.answers).find((answer) => answer?.name === "best_model" && answer?.type === "choice")
  if (!answer) return null

  if (typeof answer.choice === "string" && byKey.has(answer.choice)) return byKey.get(answer.choice)

  const probabilities = array(answer.probabilities)
    .filter((entry) => typeof entry?.value === "string" && byKey.has(entry.value))
    .sort((a, b) => Number(b.probability ?? 0) - Number(a.probability ?? 0))

  return probabilities.length ? byKey.get(probabilities[0].value) : null
}

async function pickBest(ctx, allModels, prompt, files, options = {}) {
  const requirements = requirementsFor(prompt, files)
  const pool = filterCandidates(candidateModels(allModels, options), requirements)
  const ranked = pool
    .map((model) => ({ m: model, score: promptScore(model, prompt, requirements) }))
    .sort((a, b) => b.score - a.score || compareModels(a.m, b.m, options))

  if (!ranked.length) return null

  const maxCandidates = Math.max(1, Math.min(Number(options.maxCandidates ?? 32) || 32, 100))
  const shortlist = ranked.slice(0, maxCandidates)

  let chosen = null
  let source = "heuristic"
  if (options.classifier !== false && options.useClassifier !== false) {
    try {
      chosen = await chooseWithClassifier(ctx, shortlist, prompt, requirements, allModels)
      if (chosen) source = "classifier"
    } catch (error) {
      if (options.debug) console.warn(`model-router: classifier failed; using heuristic ranking: ${error?.message ?? error}`)
    }
  }

  if (!chosen) chosen = ranked[0].m
  return { model: chosen, source, ranked, requirements }
}

function pickVariant(model, prompt) {
  const variants = variantIDs(model)
  if (!variants.length) return undefined

  const complex = COMPLEX_RE.test(prompt) || CODING_RE.test(prompt) || prompt.length > 1500 || prompt.includes("```")
  let preferences
  if (SPEED_RE.test(prompt) && !COMPLEX_RE.test(prompt)) preferences = SPEED_VARIANTS
  else if (CHEAP_RE.test(prompt) && !COMPLEX_RE.test(prompt)) preferences = CHEAP_VARIANTS
  else if (complex) preferences = COMPLEX_VARIANTS
  else preferences = SIMPLE_VARIANTS

  for (const preference of preferences) {
    if (variants.includes(preference)) return preference
  }
  return undefined
}

function reorder(list, options = {}) {
  list.sort((a, b) => compareModels(a, b, options))
}

function addAutoModel(editor, options = {}) {
  const configuredProvider = autoProviderID(options)
  const list = array(editor.list())
  const realModels = list.filter((model) => !isAutoRef(model, options))
  const usable = realModels.filter((model) => isChatCandidate(model, options))
  const fallback = [...(usable.length ? usable : realModels)].sort((a, b) => compareModels(a, b, options))[0]
  if (!fallback) return null

  const hostProviderID =
    configuredProvider && realModels.some((model) => model.providerID === configuredProvider)
      ? configuredProvider
      : fallback.providerID
  const hostFallback =
    realModels
      .filter((model) => model.providerID === hostProviderID && isChatCandidate(model, options))
      .sort((a, b) => compareModels(a, b, options))[0] ?? fallback

  editor.update(hostProviderID, autoModelID(options), (draft) => {
    draft.id = autoModelID(options)
    draft.modelID = hostFallback.modelID ?? hostFallback.id
    draft.providerID = hostProviderID
    draft.type = "chat"
    draft.name = options.autoName ?? "Auto Select — best model for each prompt"
    if (hostFallback.family) draft.family = hostFallback.family
    if (hostFallback.package) draft.package = hostFallback.package
    draft.settings = cloneJSON(hostFallback.settings, {})
    draft.headers = cloneJSON(hostFallback.headers, {})
    draft.capabilities = {
      tools: true,
      input: [...new Set(["text", ...array(hostFallback.capabilities?.input).map(String)])],
      output: ["text"],
      temperature: Boolean(hostFallback.capabilities?.temperature),
    }
    draft.variants = []
    draft.time = { released: releasedAt(hostFallback) }
    draft.cost = cloneJSON(hostFallback.cost, [{ input: 0, output: 0, cache: { read: 0, write: 0 } }])
    draft.status = "active"
    draft.enabled = true
    draft.limit = cloneJSON(hostFallback.limit, { context: 1048576, output: 270000 })
  })

  return { providerID: hostProviderID, id: autoModelID(options) }
}

export default Plugin.define({
  id: "model-router",
  async setup(ctx) {
    const options = ctx.options ?? {}
    const sessionModes = new Map()

    async function loadSessionMode(sessionID) {
      if (!sessionID) return null
      if (sessionModes.has(sessionID)) return sessionModes.get(sessionID)
      try {
        const stored = unwrap(await ctx.storage.get(`session-mode:${sessionID}`))
        if (stored && typeof stored === "object") {
          sessionModes.set(sessionID, stored)
          return stored
        }
      } catch {
        // Storage is best-effort; in-memory state still applies for this process.
      }
      return null
    }

    async function saveSessionMode(sessionID, mode) {
      if (!sessionID || !mode) return
      sessionModes.set(sessionID, mode)
      try {
        await ctx.storage.set(`session-mode:${sessionID}`, mode)
      } catch {
        // Best effort only.
      }
    }

    async function currentSessionModel(sessionID) {
      try {
        const session = unwrap(await ctx.session.get({ sessionID }))
        return session?.model ?? null
      } catch {
        return null
      }
    }

    // OpenCode has no declarative `models.order`; a model transform can order
    // the candidate collection and add one virtual "Auto Select" entry. When
    // that entry is selected, per-prompt routing below is enabled for the
    // session. Selecting any real model/variant makes it sticky/manual.
    await ctx.model.transform((editor) => {
      let autoRef = null
      try {
        autoRef = addAutoModel(editor, options)
      } catch (error) {
        if (options.debug) console.warn(`model-router: could not add Auto Select model: ${error?.message ?? error}`)
      }

      const list = editor.list()
      try {
        reorder(list, options)
      } catch (error) {
        if (options.debug) console.warn(`model-router: could not reorder model list: ${error?.message ?? error}`)
      }

      // New sessions start in Auto mode when enabled. A manual /models choice
      // later changes the session ref and is then respected by the prompt hook.
      if (options.setDefault !== false && autoRef && editor.default?.set) {
        editor.default.set(autoRef.providerID, autoRef.id)
      }
    })

    if (options.autoSelect === false) return

    await ctx.session.hook("prompt", async (event) => {
      try {
        const prompt = typeof event.prompt?.text === "string" ? event.prompt.text : ""
        const files = array(event.prompt?.files)
        let currentRef = await currentSessionModel(event.sessionID)
        if (!currentRef) {
          try {
            const defaultModel = unwrap(await ctx.model.default())
            if (isAutoRef(defaultModel, options)) currentRef = defaultModel
          } catch {
            // Keep shouldAuto false unless Auto was explicitly selected/stored.
          }
        }
        const savedMode = await loadSessionMode(event.sessionID)

        let shouldAuto = false
        if (isAutoRef(currentRef, options)) {
          shouldAuto = true
        } else if (savedMode?.mode === "auto") {
          const currentKey = refKey(currentRef)
          // If the session model/variant differs from the last model routed by
          // Auto, the user manually changed it since the previous prompt.
          shouldAuto = !currentKey || !savedMode.refKey || currentKey === savedMode.refKey
        }

        if (!shouldAuto) {
          const key = refKey(currentRef)
          if (currentRef && !isAutoRef(currentRef, options) && key) {
            await saveSessionMode(event.sessionID, { mode: "manual", refKey: key })
          }
          event.metadata = {
            ...(event.metadata ?? {}),
            modelRouter: { mode: "manual", source: "manual" },
          }
          return
        }

        let allModels = modelList(await ctx.model.list())
        if (allModels.length === 0) {
          await ctx.model.reload()
          allModels = modelList(await ctx.model.list())
        }
        const result = await pickBest(ctx, allModels, prompt, files, options)
        if (!result?.model || isAutoRef(result.model, options)) return

        const variant = pickVariant(result.model, prompt)
        const routedRef = {
          providerID: result.model.providerID,
          id: result.model.id,
          ...(variant ? { variant } : {}),
        }
        await ctx.session.switchModel({
          sessionID: event.sessionID,
          model: routedRef,
        })
        await saveSessionMode(event.sessionID, {
          mode: "auto",
          refKey: refKey(routedRef),
          providerID: routedRef.providerID,
          modelID: routedRef.id,
          variant: variant ?? null,
        })

        if (options.debug) console.warn(`model-router selected ${keyFor(result.model)} source=${result.source}`)

        event.metadata = {
          ...(event.metadata ?? {}),
          modelRouter: {
            mode: "auto",
            providerID: result.model.providerID,
            modelID: result.model.id,
            variant: variant ?? null,
            source: result.source,
          },
        }
      } catch (error) {
        // Optional routing must never block the user's prompt.
        if (options.debug) console.warn(`model-router: selection failed; keeping current model: ${error?.message ?? error}`)
      }
    })
  },
})
OPENCODE_ROUTER_PLUGIN_EOF
  chmod 600 "$plugin_dir/index.js" 2>/dev/null || true
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$config_file" "$plugin_dir" <<'OPENCODE_ROUTER_MERGE_EOF'
import json, pathlib, re, shutil, sys, time
cfg = pathlib.Path(sys.argv[1])
pkg = sys.argv[2]
entry = {"package": pkg, "options": {"autoSelect": True, "classifier": True, "setDefault": True, "maxCandidates": 32, "debug": False}}

def strip_comments(text):
    out=[]; i=0; n=len(text); in_str=False; esc=False
    while i<n:
        c=text[i]
        if in_str:
            out.append(c)
            if esc: esc=False
            elif c=='\\': esc=True
            elif c=='"': in_str=False
            i+=1; continue
        if c=='"': in_str=True; out.append(c); i+=1; continue
        if c=='/' and i+1<n and text[i+1]=='/':
            while i<n and text[i] not in '\r\n': i+=1
            continue
        if c=='/' and i+1<n and text[i+1]=='*':
            i+=2
            while i+1<n and not (text[i]=='*' and text[i+1]=='/'): i+=1
            i+=2; continue
        out.append(c); i+=1
    return ''.join(out)

def strip_trailing_commas(text):
    out=[]; i=0; n=len(text); in_str=False; esc=False
    while i<n:
        c=text[i]
        if in_str:
            out.append(c)
            if esc: esc=False
            elif c=='\\': esc=True
            elif c=='"': in_str=False
            i+=1; continue
        if c=='"': in_str=True; out.append(c); i+=1; continue
        if c==',':
            j=i+1
            while j<n and text[j] in ' \t\r\n': j+=1
            if j<n and text[j] in '}]':
                i+=1; continue
        out.append(c); i+=1
    return ''.join(out)

def load(path):
    if not path.exists(): return {}
    text=path.read_text()
    if not text.strip(): return {}
    return json.loads(strip_trailing_commas(strip_comments(text)))

def backup(path):
    if path.exists():
        b=path.with_name(path.name+f".bak.{time.strftime('%Y%m%d%H%M%S')}")
        shutil.copy2(path,b); return b

def apply(data, target):
    if not isinstance(data, dict): data={}
    data.setdefault("$schema", "https://opencode.ai/config.json")
    plugins=data.get("plugins")
    if not isinstance(plugins, list):
        plugins=[]; data["plugins"]=plugins
    found=False
    for i,item in enumerate(plugins):
        val=item.get("package","") if isinstance(item,dict) else str(item)
        if val==pkg or "model-router" in str(val):
            plugins[i]=entry; found=True; break
    if not found: plugins.append(entry)
    backup(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(data, indent=2)+"\n")

try:
    data=load(cfg)
    apply(data, cfg)
except Exception as e:
    other = cfg.with_name("opencode.json" if cfg.name=="opencode.jsonc" else "opencode.jsonc")
    print(f"WARNING: could not parse {cfg} ({e}); applying model-router to {other} instead. Original preserved in backup if present.", file=sys.stderr)
    try:
        apply(load(other), other)
    except Exception as e2:
        print(f"WARNING: fallback merge to {other} also failed ({e2}); writing minimal plugin config to {cfg} (a backup was already made by the installer).", file=sys.stderr)
        apply({}, cfg)
OPENCODE_ROUTER_MERGE_EOF
  elif [ ! -f "$config_file" ]; then
    cat > "$config_file" <<EOF
{
  "$schema": "https://opencode.ai/config.json",
  "plugins": [
    {
      "package": "$plugin_dir",
      "options": {"autoSelect": true, "classifier": true, "setDefault": true, "maxCandidates": 32, "debug": false}
    }
  ]
}
EOF
  else
    echo "WARNING: python3 not found and config already exists; plugin installed at $plugin_dir but config was not merged." >&2
    echo "Add {\"package\": \"$plugin_dir\", \"options\": {\"autoSelect\": true, \"classifier\": true, \"setDefault\": true, \"maxCandidates\": 32, \"debug\": false}} to plugins in $config_file" >&2
  fi
  echo "Model router installed: $plugin_dir/index.js"
  echo "OpenCode config updated: $config_file"

  if command -v opencode >/dev/null 2>&1; then
    opencode api post /api/location/reload >/dev/null 2>&1 || true
    router_registered=0
    for _attempt in 1 2 3 4 5; do
      if opencode api get /api/plugin 2>/dev/null | grep -q '"id":"model-router"'; then router_registered=1; break; fi
      sleep 1
    done
    if [ "$router_registered" -eq 1 ]; then
      echo "Model router plugin registered: active"
    else
      echo "WARNING: model-router is installed but not shown as registered yet. Check $config_file contains \"model-router\" and $plugin_dir/index.js exists, then restart/reload OpenCode." >&2
    fi
  fi
}


[ -x "$INTERP" ] || die "glibc loader not found at $INTERP
Run this script again to install the glibc packages, or install manually:
  apt update && apt install glibc glibc-runner patchelf"

mkdir -p "$BIN_DIR"

ensure_opencode_path() {
  local bashrc="$HOME/.bashrc"
  local path_line="export PATH=\"$BIN_DIR:\$PATH\""
  mkdir -p "$HOME"
  if [ ! -f "$bashrc" ]; then
    printf '# Created by update-opencode-updated.sh\n' > "$bashrc"
    echo "Created $bashrc"
  fi
  if grep -Fq "$path_line" "$bashrc" 2>/dev/null || grep -Fq '$HOME/.opencode/bin:$PATH' "$bashrc" 2>/dev/null || grep -Fq '.opencode/bin:$PATH' "$bashrc" 2>/dev/null; then
    echo "PATH already includes OpenCode in $bashrc"
  else
    printf '\n# opencode\n%s\n' "$path_line" >> "$bashrc"
    echo "Added OpenCode to PATH in $bashrc"
  fi
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) export PATH="$BIN_DIR:$PATH" ;;
  esac
}

# --- currently installed version -------------------------------------------
current="$("$WRAPPER" --version 2>/dev/null | tail -n 1 | awk '{print $NF}' | sed 's/^v//' || true)"
[ -n "$current" ] || current="?"

# --- target version ----------------------------------------------------------
if [ -n "$REQUESTED" ]; then
  version="${REQUESTED#v}"
else
  meta="$(curl -fsSL "$META_URL")" || die "Could not fetch $META_URL"
  version="$(printf '%s' "$meta" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | head -n 1)"
  [ -n "$version" ] || die "Could not parse the latest version from $META_URL"
fi

echo "Installed: $current"
echo "Target:    $version"

# --- skip when already up to date and healthy (unless --force) ---------------
wrapper_ok() {
  [ -f "$WRAPPER" ] &&
  [ "$(head -c 2 "$WRAPPER" 2>/dev/null)" = "#!" ] &&
  grep -q "opencode.bin" "$WRAPPER" 2>/dev/null
}
interp_ok() {
  [ -f "$BIN" ] &&
  [ "$(patchelf --print-interpreter "$BIN" 2>/dev/null)" = "$INTERP" ]
}

if [ "$current" = "$version" ] && [ "$FORCE" -ne 1 ] && wrapper_ok && interp_ok; then
  echo "Already up to date ($version) and patched."
  ensure_opencode_path
  install_model_router
  exit 0
fi

# --- download + extract -------------------------------------------------------
tgz="cli-linux-arm64-$version.tgz"
tmp="$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/opencode-update.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

url="https://registry.npmjs.org/@opencode/cli-linux-arm64/-/$tgz"
echo "Downloading $url"
if ! curl -fL --progress-bar -o "$tmp/$tgz" "$url"; then
  # legacy package scope used by older releases
  url="https://registry.npmjs.org/@opencode-ai/cli-linux-arm64/-/$tgz"
  echo "Retrying $url"
  curl -fL --progress-bar -o "$tmp/$tgz" "$url"
fi

tar -xzf "$tmp/$tgz" -C "$tmp"
src="$tmp/package/bin/opencode"
[ -f "$src" ] || die "Downloaded archive does not contain package/bin/opencode"

# --- patch the interpreter (and ONLY the interpreter) --------------------------
patchelf --set-interpreter "$INTERP" "$src"

# --- install --------------------------------------------------------------------
# copy to a temp name first, then rename: atomic, and a running opencode
# process is never touched mid-write
cp "$src" "$BIN_DIR/.opencode.bin.new"
chmod 755 "$BIN_DIR/.opencode.bin.new"
mv -f "$BIN_DIR/.opencode.bin.new" "$BIN"

# wrapper: regenerated every run so it always matches the layout above
{
  printf '#!%s/bin/bash\n' "$PREFIX"
  cat <<'EOF'
unset LD_PRELOAD
exec "$HOME/.opencode/bin/opencode.bin" "$@"
EOF
} > "$WRAPPER"
chmod 755 "$WRAPPER"

# legacy shim the official installer also creates (only if missing)
if [ ! -e "$BIN_DIR/opencode2" ]; then
  printf '#!%s/bin/sh\nexec "%s/opencode" "$@"\n' "$PREFIX" "$BIN_DIR" > "$BIN_DIR/opencode2"
  chmod 755 "$BIN_DIR/opencode2"
fi

# --- verify -----------------------------------------------------------------------
echo "Interpreter: $(patchelf --print-interpreter "$BIN")"
out="$("$WRAPPER" --version 2>/dev/null || true)"
echo "Installed : ${out:-<no output>}"
case "$out" in
  *"$version"*) echo "OK: OpenCode $version installed and patched." ;;
  *) die "Verification failed — 'opencode --version' did not report $version." ;;
esac

ensure_opencode_path
install_model_router
opencode api post /api/location/reload >/dev/null 2>&1 || true

if command -v opencode >/dev/null 2>&1; then
  echo "OpenCode is on PATH: $(command -v opencode)"
else
  echo "Added OpenCode to $HOME/.bashrc; open a new Termux session or run: export PATH=\"$BIN_DIR:\$PATH\""
fi
