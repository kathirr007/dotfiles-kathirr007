#!/usr/bin/env bash
# setup-auto-router.sh
# Installs the "Auto (free)" model router plugin for OpenCode and sets it
# as the default model. Only "plugins" and "model" in the config are
# touched; every other setting is preserved.
# Run once per user/machine. Idempotent — safe to re-run.

set -euo pipefail

# --- Configuration ----------------------------------------------------------
PLUGIN_DIR="${HOME}/.config/opencode/auto-router"
CONFIG_FILE="${HOME}/.config/opencode/opencode.jsonc"
# ---------------------------------------------------------------------------

log() { printf '\033[1;32m[auto-router]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[auto-router]\033[0m %s\n' "$*"; }
err() { printf '\033[1;31m[auto-router]\033[0m %s\n' "$*" >&2; }

# 1. Ensure config directory exists
mkdir -p "$(dirname "$CONFIG_FILE")"

# 2. Write the plugin
mkdir -p "$PLUGIN_DIR"
log "Writing plugin to $PLUGIN_DIR/index.ts"

cat >"$PLUGIN_DIR/index.ts" <<'PLUGIN_EOF'
import { Plugin } from "@opencode/plugin"
import { appendFileSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
import { fileURLToPath } from "node:url"

const PROVIDER_ID = "opencode"
const AUTO_ID = "auto"
const AUTO_REF = { providerID: PROVIDER_ID, id: AUTO_ID }
const AUTO_KEY = `${PROVIDER_ID}/${AUTO_ID}`

const MINUTE = 60_000
const HOUR = 60 * MINUTE

type AnyModel = any
type AnyRef = { providerID: string; id: string }

type RouteState = {
  candidates: AnyModel[]
  tried: Set<string>
  currentKey: string
  active: boolean
}

const debugLog = (...args: unknown[]) => {
  const flag = process.env.OPENCODE_AUTO_ROUTER_DEBUG
  if (!flag || flag === "0" || flag === "false") return
  try {
    appendFileSync(
      "/tmp/opencode/auto-router.log",
      `${new Date().toISOString()} ${args
        .map((a) => (typeof a === "string" ? a : JSON.stringify(a)))
        .join(" ")}\n`,
    )
  } catch {}
}

const keyOf = (model: AnyModel | AnyRef | undefined | null): string => {
  if (!model) return ""
  return `${model.providerID}/${model.id}`
}

const sameModel = (a: AnyModel | AnyRef | undefined | null, b: AnyModel | AnyRef | undefined | null): boolean =>
  !!a && !!b && a.providerID === b.providerID && a.id === b.id

const isAuto = (model: AnyModel | AnyRef | undefined | null): boolean => sameModel(model, AUTO_REF)

// Route marks remember which sessions the plugin itself routed to a concrete
// model. Selections remember which sessions had a model deliberately chosen
// for them via /models (a session.model.selected event from a user/client
// action, never from the plugin's own switchTo). Both persist across restarts
// and are shared by every plugin instance (one per location) through a small
// state file. A session is only managed while it sits on a model the plugin
// routed it to (or on "auto"/the config default), so a model the user picks
// manually in /models is never touched.
const MARK_TTL = 30 * 24 * HOUR
const MARK_MAX_ENTRIES = 500

const stateDir = `${homedir()}/.local/state/opencode/auto-router`
const stateFile = `${stateDir}/route-marks.json`
// Shared TUI client state: the most recent model picked in any OpenCode
// client on this machine. Used to recognise models the TUI copies into new
// sessions at creation time (its /new passes the active model in the create
// payload, which fires no session.model.selected event).
const clientModelFile = `${homedir()}/.local/state/opencode/model.json`

// Expected switches are published to the shared state file so that every
// plugin instance (one per location) recognises the resulting
// session.model.selected event as the plugin's own switch instead of a
// manual pick. Short TTL; pruned on every read.
const EXPECTED_TTL = 15_000

type RouteMark = { key: string; at: number }
type RouterState = {
  marks?: Record<string, RouteMark>
  selections?: Record<string, RouteMark>
  expected?: Record<string, number>
}

const prune = (map: unknown): Record<string, RouteMark> => {
  const out: Record<string, RouteMark> = {}
  if (!map || typeof map !== "object") return out
  const cutoff = Date.now() - MARK_TTL
  for (const [sessionID, mark] of Object.entries(map as Record<string, any>)) {
    if (mark && typeof mark.key === "string" && Number(mark.at) >= cutoff) {
      out[sessionID] = { key: mark.key, at: Number(mark.at) }
    }
  }
  return out
}

const readState = (): RouterState => {
  try {
    const raw = JSON.parse(readFileSync(stateFile, "utf8"))
    if (!raw || typeof raw !== "object") return {}
    const expected: Record<string, number> = {}
    if (raw.expected && typeof raw.expected === "object") {
      const cutoff = Date.now() - EXPECTED_TTL
      for (const [k, at] of Object.entries(raw.expected as Record<string, any>)) {
        if (typeof at === "number" && at >= cutoff) expected[k] = at
      }
    }
    return { marks: prune(raw.marks), selections: prune(raw.selections), expected }
  } catch {
    return {}
  }
}

const writeState = (state: RouterState) => {
  try {
    mkdirSync(stateDir, { recursive: true })
    const cap = (map: Record<string, RouteMark>) =>
      Object.fromEntries(
        Object.entries(map)
          .sort((a, b) => b[1].at - a[1].at)
          .slice(0, MARK_MAX_ENTRIES),
      )
    writeFileSync(
      stateFile,
      JSON.stringify({
        marks: cap(state.marks ?? {}),
        selections: cap(state.selections ?? {}),
        expected: state.expected ?? {},
      }),
    )
  } catch {}
}

const setRouteMark = (sessionID: string, key: string) => {
  const state = readState()
  state.marks = state.marks ?? {}
  state.marks[sessionID] = { key, at: Date.now() }
  writeState(state)
  debugLog("mark set", sessionID, key)
}

const clearRouteMark = (sessionID: string) => {
  const state = readState()
  if (!state.marks || !(sessionID in state.marks)) return
  delete state.marks[sessionID]
  writeState(state)
  debugLog("mark cleared", sessionID)
}

const hasRouteMark = (sessionID: string, model: AnyModel | AnyRef | undefined | null): boolean => {
  if (!sessionID || !model || !model.providerID || !model.id) return false
  const mark = readState().marks?.[sessionID]
  return !!mark && mark.key === keyOf(model)
}

const recordSelection = (sessionID: string, key: string) => {
  const state = readState()
  state.selections = state.selections ?? {}
  state.selections[sessionID] = { key, at: Date.now() }
  writeState(state)
  debugLog("selection recorded", sessionID, key)
}

const hasSelection = (sessionID: string): boolean => {
  if (!sessionID) return false
  return !!readState().selections?.[sessionID]
}

// Published by switchTo BEFORE the model switch so every plugin instance can
// recognise the resulting session.model.selected event as the plugin's own.
const setExpectedSwitch = (sessionID: string, key: string) => {
  const state = readState()
  state.expected = state.expected ?? {}
  state.expected[`${sessionID}|${key}`] = Date.now()
  writeState(state)
}

const isExpectedSwitchFresh = (sessionID: string, key: string): boolean => {
  if (!sessionID || !key) return false
  const at = readState().expected?.[`${sessionID}|${key}`]
  return typeof at === "number" && Date.now() - at < EXPECTED_TTL
}

// The most recent model picked in any OpenCode client on this machine, or
// null when unavailable. The inherited-model rule stays inactive without it,
// which fails safe toward respecting explicitly set models.
const recentPickKey = (): string | null => {
  try {
    const j = JSON.parse(readFileSync(clientModelFile, "utf8"))
    const first = Array.isArray(j?.recent) ? j.recent[0] : null
    if (first && first.providerID && first.modelID) return `${first.providerID}/${first.modelID}`
    return null
  } catch {
    return null
  }
}

const listModels = (result: any): AnyModel[] => {
  if (Array.isArray(result)) return result
  if (result && Array.isArray(result.data)) return result.data
  return []
}

const hasZeroCost = (model: AnyModel): boolean => {
  const tiers = Array.isArray(model?.cost) ? model.cost : []
  if (tiers.length === 0) return false
  return tiers.every(
    (tier: any) => Number(tier?.input) === 0 && Number(tier?.output) === 0,
  )
}

const isFreeCandidate = (model: AnyModel): boolean => {
  if (!model || !model.id || !model.providerID) return false
  if (model.providerID === PROVIDER_ID && model.id === AUTO_ID) return false
  if (model.enabled === false) return false
  if (model.type && model.type !== "chat") return false
  if (model.status === "deprecated") return false
  if (!model.capabilities || model.capabilities.tools !== true) return false
  if (!hasZeroCost(model)) return false
  return true
}

const modelText = (model: AnyModel): string =>
  `${model.providerID}/${model.id} ${model.name ?? ""} ${model.family ?? ""}`.toLowerCase()

const firstRule = (text: string, rules: Array<[RegExp, number]>, fallback = 0): number => {
  for (const [pattern, score] of rules) {
    if (pattern.test(text)) return score
  }
  return fallback
}

const qualityScore = (model: AnyModel): number => {
  const text = modelText(model)
  let score = 48

  if (/nemotron-3-ultra|550b|claude-opus|gpt-6\.3-astra/.test(text)) score += 13
  else if (/kimi-k3|qwen4|step-5|deepseek-v4\.1|glm-5\.3|muse-ember|subq-savant|super-vl|120b|inkling/.test(text))
    score += 10
  else if (/\bpro\b|\bopus\b/.test(text)) score += 7
  else if (/flash|lightning/.test(text)) score += 3

  if (/nano|bolt|e4b|\bxs\b|\blite\b|\btiny\b|\bsmall\b|\bmini\b/.test(text)) score -= 4
  if (/guard|safety|translate|calibration|embed/.test(text)) score -= 25

  const released = Number(model.time?.released ?? 0)
  if (released > 0) {
    const ageDays = (Date.now() - released) / 86_400_000
    if (ageDays <= 45) score += 5
    else if (ageDays <= 180) score += 3
    else if (ageDays > 700) score -= 2
  }

  const variants = Array.isArray(model.variants) ? model.variants : []
  if (variants.some((variant: any) => /high|max|xhigh|thinking/i.test(String(variant?.id ?? "")))) score += 3
  if (Number(model.limit?.context ?? 0) >= 1_000_000) score += 1
  if (model.experimental?.speed?.faster) score += 2

  return score
}

const codingRules: Array<[RegExp, number]> = [
  [/kimi-k3\.1-pro|deepseek-v4\.1-flash|step-5/, 16],
  [/inkling-2-small|qwen4|glm-5\.3(?!-flash)/, 13],
  [/inkling-2-mini|glm-5\.3-flash|minimax-m3\.1-flash|muse-ember/, 11],
  [/nemotron-3\.5-super-vl|nemotron-3\.5-lightning|nemotron-3-ultra/, 9],
  [/nemotron-3\.5-bolt|hy4-flash|flint|iceman|big-pickle|subq-savant|mimo/, 6],
  [/nemotron-3-nano-omni/, 5],
  [/laguna-xs/, 2],
]

const codingScore = (model: AnyModel): number => {
  const text = modelText(model)
  const direct = firstRule(text, codingRules)
  if (direct) return direct
  if (/coder|code-|code\b/.test(text)) return 8
  if (/\bpro\b|\bultra\b/.test(text)) return 4
  return 0
}

const reasoningRules: Array<[RegExp, number]> = [
  [/step-5|kimi-k3\.1-pro|inkling-2-mini|subq-savant|muse-ember/, 15],
  [/inkling-2-small|nemotron-3-ultra|nemotron-3\.5-super-vl|glm-5\.3(?!-flash)|deepseek-v4\.1-flash/, 12],
  [/glm-5\.3-flash|qwen4|minimax-m3\.1-flash|nemotron-3\.5-lightning|nemotron-3-nano-omni/, 8],
  [/hy4-flash|mimo|flint|iceman|big-pickle|nemotron-3\.5-bolt/, 4],
]

const reasoningScore = (model: AnyModel): number => firstRule(modelText(model), reasoningRules)

const visionRules: Array<[RegExp, number]> = [
  [/nemotron-3\.5-super-vl|step-5|qwen4|kimi-k3\.1-pro/, 12],
  [/muse-ember|inkling-2-small|glm-5\.3-flash|minimax-m3\.1-flash/, 9],
  [/nemotron-3-nano-omni/, 6],
  [/hy4-flash|deepseek-v4\.1-flash|mimo/, 5],
]

const visionScore = (model: AnyModel): number => firstRule(modelText(model), visionRules)

const speedScore = (model: AnyModel): number => {
  const text = modelText(model)
  let score = 0
  if (/lightning|bolt|flash|fast/.test(text)) score += 8
  if (/\bmini\b|\bsmall\b|\bnano\b|e4b|\bxs\b|\blite\b|\bair\b|30b|20b|4b/.test(text)) score += 5
  if (/\bpro\b|\bultra\b|550b|120b|\bopus\b/.test(text)) score -= 7
  if (model.experimental?.speed?.faster) score += 6
  return score
}

const IMAGE_EXT = new Set(["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "avif", "heic", "heif", "tiff", "tif", "ico"])
const AUDIO_EXT = new Set(["mp3", "wav", "m4a", "ogg", "oga", "flac", "aac", "opus", "wma", "aiff"])
const VIDEO_EXT = new Set(["mp4", "mov", "webm", "mkv", "avi", "m4v", "mpg", "mpeg", "wmv", "3gp"])
const TEXT_EXT = new Set([
  "txt", "md", "markdown", "json", "jsonc", "yaml", "yml", "toml", "xml", "csv", "tsv", "ini", "cfg", "conf", "log", "diff", "patch", "rst", "tex",
])
const CODE_EXT = new Set([
  "html", "htm", "css", "scss", "sass", "less", "js", "jsx", "ts", "tsx", "mjs", "cjs", "py", "rb", "go", "rs", "java", "kt", "kts", "swift",
  "c", "h", "cc", "cpp", "cxx", "hpp", "cs", "php", "sh", "bash", "zsh", "fish", "ps1", "sql", "graphql", "gql", "vue", "svelte", "astro",
  "lock", "env", "dockerfile", "makefile", "gradle", "lua", "r", "dart", "scala", "ex", "exs", "erl", "hs", "clj", "zig", "nim", "v",
])

const extensionOf = (value: string): string => {
  const clean = value.split("?")[0].split("#")[0].toLowerCase()
  const base = clean.split(/[\\/]/).pop() ?? clean
  if (base === "dockerfile" || base === "makefile") return base
  const dot = base.lastIndexOf(".")
  if (dot === -1 || dot === base.length - 1) return ""
  return base.slice(dot + 1)
}

const classifyUri = (uri: string, name: string): { modality: string; code: boolean; text: boolean } => {
  const rawUri = String(uri || "")
  const rawName = String(name || "")
  let mime = ""

  if (rawUri.startsWith("data:")) {
    const comma = rawUri.indexOf(",")
    const header = rawUri.slice(5, comma === -1 ? Math.min(rawUri.length, 200) : Math.min(comma, 200))
    mime = header.split(";")[0].toLowerCase()
  }

  let ext = extensionOf(rawName)
  if (!ext && !rawUri.startsWith("data:")) {
    let candidate = rawUri
    try {
      if (rawUri.startsWith("file://")) candidate = fileURLToPath(rawUri.split("?")[0])
      else if (rawUri.startsWith("http://") || rawUri.startsWith("https://")) candidate = new URL(rawUri).pathname
    } catch {}
    ext = extensionOf(candidate)
  }

  if (mime.startsWith("image/") || IMAGE_EXT.has(ext)) return { modality: "image", code: false, text: false }
  if (mime === "application/pdf" || ext === "pdf") return { modality: "pdf", code: false, text: false }
  if (mime.startsWith("audio/") || AUDIO_EXT.has(ext)) return { modality: "audio", code: false, text: false }
  if (mime.startsWith("video/") || VIDEO_EXT.has(ext)) return { modality: "video", code: false, text: false }
  if (CODE_EXT.has(ext) || /(?:javascript|typescript|python|rust|go|java|kotlin|swift|c\+\+|c#|ruby|php|shell|sql)/.test(mime))
    return { modality: "text", code: true, text: true }
  if (TEXT_EXT.has(ext) || mime.startsWith("text/")) return { modality: "text", code: false, text: true }
  return { modality: "", code: false, text: false }
}

const detectModalities = (files: any[] | undefined) => {
  const modalities = new Set<string>()
  let hasCodeFile = false
  for (const file of files ?? []) {
    const kind = classifyUri(String(file?.uri ?? ""), String(file?.name ?? ""))
    if (kind.modality) modalities.add(kind.modality)
    if (kind.code) hasCodeFile = true
  }
  return { modalities, hasCodeFile }
}

const CODE_KEYWORDS =
  /\b(code|coding|bug|bugs|debug|error|errors|exception|stack\s?trace|refactor|function|functions|class|classes|method|methods|implement|implementation|fix|test|tests|unit\s?test|compile|build|typescript|javascript|python|rust|golang|java|kotlin|swift|sql|docker|kubernetes|git|regex|api|endpoint|component|repo|repository|script|program|programming|lint|deploy|algorithm|html|css|json|yaml|bash|shell|npm|bun|node|nodejs|react|svelte|vue|database|schema|migration|commit|patch|diff|module|import|export|async|await|snippet|source\s?code|developer)\b/i

const CODE_SYMBOL =
  /```|`[^`\n]+\(|(?:^|\s)(?:const|let|var|function|class|import|export|def|return|async|await|public|private|SELECT|INSERT|UPDATE|CREATE\s+TABLE)\s|=>|::|\w+\.(?:ts|tsx|js|jsx|py|rs|go|java|json|ya?ml|toml|sql|sh|css|html)\b|\[\d+\]\s*$|at\s+\S+:\d+:\d+/i

const REASONING_KEYWORDS =
  /\b(prove|proof|derive|derivation|analy[sz]e|analysis|architecture|design|trade[- ]?off|compare|comparison|evaluate|evaluation|why\b|explain|step[- ]by[- ]step|plan|planning|strategy|optimi[sz]e|optimization|complex|root\s?cause|reasoning|reason\s+about|think\s+hard|carefully|math|mathematics|equation|theorem|logic|puzzle|system\s+design|deep\s+dive|investigate|diagnose|hypothesis|benchmark|review|architect|formal)\b/i

const SIMPLE_INTENT =
  /^(?:hi|hello|hey|yo|thanks|thank\s+you|thx|ok|okay|yes|no|sure|cool|nice)\b|\b(?:translate|define|definition\s+of|what\s+does\s+.+\s+mean|spell|proofread|rewrite|rephrase|summari[sz]e|shorten|format|convert|list\s+the|name\s+the|what\s+is\s+the\s+capital|how\s+many)\b/i

const pathOfUri = (uri: string): string => {
  try {
    if (uri.startsWith("file://")) return fileURLToPath(uri.split("?")[0])
  } catch {}
  if (uri.startsWith("/")) return uri.split("?")[0]
  return ""
}

const estimateFileTokens = (uri: string, name: string): number => {
  const rawUri = String(uri || "")
  const rawName = String(name || "")
  const kind = classifyUri(rawUri, rawName)

  if (rawUri.startsWith("data:")) {
    const comma = rawUri.indexOf(",")
    const header = comma === -1 ? rawUri.slice(0, 200) : rawUri.slice(0, Math.min(comma, 200))
    const isBase64 = /;base64/i.test(header)
    const payload = comma === -1 ? 0 : rawUri.length - comma - 1
    if (kind.modality === "image") return 1500
    if (kind.modality === "pdf") return 2500
    if (kind.modality === "audio" || kind.modality === "video") return 2000
    const bytes = isBase64 ? (payload * 3) / 4 : payload
    return Math.ceil(Math.min(bytes, 2_000_000) / 4)
  }

  let bytes = 0
  const filePath = pathOfUri(rawUri)
  if (filePath) {
    try {
      const stat = statSync(filePath)
      if (stat.isFile()) bytes = stat.size
    } catch {}
  }

  if (kind.modality === "image") return 1500
  if (kind.modality === "pdf") return 2500
  if (kind.modality === "audio" || kind.modality === "video") return 2000
  if (kind.text || kind.code) return Math.ceil(Math.min(bytes || 2000, 2_000_000) / 4)
  return bytes > 0 ? Math.ceil(Math.min(bytes, 2_000_000) / 4) : 300
}

export default Plugin.define({
  id: "auto-free-router",
  async setup(ctx) {
    const cooldowns = new Map<string, number>()
    const autoSessions = new Set<string>()
    const routes = new Map<string, RouteState>()
    const expectedSwitches = new Map<string, Map<string, number>>()
    const registrations: Array<{ dispose?: () => Promise<void> | void }> = []
    let cachedModels: AnyModel[] = []

    const fetchModels = async (): Promise<AnyModel[]> => {
      const result = await ctx.model.list()
      const models = listModels(result)
      cachedModels = models
      return models
    }

    // Read the effective default model selection from the local registry.
    // Previously this fetched http://localhost:4096/api/config, but the service
    // listens on a dynamic port and requires auth, so the read always failed and
    // sessions inheriting the config default (model: null) were never detected.
    const fetchDefaultModel = async (): Promise<{ providerID: string; model: string } | undefined> => {
      try {
        // The client wraps the result as { location, data: Model.Info | null }.
        const selected: any = await ctx.model.default()
        const info = selected?.data ?? selected
        debugLog("default read", selected?.location?.directory ?? ctx.location?.directory, info?.providerID, info?.modelID)
        if (!info) return undefined
        const providerID = String(info.providerID ?? "")
        const model = String(info.modelID ?? info.id ?? "")
        if (!providerID || !model) return undefined
        return { providerID, model }
      } catch (error) {
        debugLog("default model read failed", String(error))
        return undefined
      }
    }

    let cachedDefaultModel: { providerID: string; model: string } | undefined

    const refreshDefaultModel = async () => {
      cachedDefaultModel = await fetchDefaultModel()
      debugLog("default model", cachedDefaultModel)
    }

    const defaultIsAuto = (): boolean =>
      cachedDefaultModel?.providerID === PROVIDER_ID && cachedDefaultModel.model === AUTO_ID

    // A session is managed when it explicitly uses "auto", inherits the config
    // default which is "auto", or sits on a model the plugin itself routed it to
    // (a persisted route mark). Any other model — including a free model the
    // user picked manually in /models — is a manual selection and is left
    // untouched until the user changes it.
    const sessionUsesAuto = (sessionID: string, session: any): boolean => {
      if (isAuto(session.model)) return true
      if (!session.model) return defaultIsAuto()
      return hasRouteMark(sessionID, session.model)
    }

    const isCooling = (model: AnyModel, now: number): boolean => (cooldowns.get(keyOf(model)) ?? 0) > now

    const markCooldown = (model: AnyModel, error: any) => {
      const now = Date.now()
      const status = Number(error?.status ?? 0)
      const type = String(error?.type ?? "")
      const message = String(error?.message ?? "")
      const retryAfter = Number(error?.retryAfterMs ?? 0)
      let duration = MINUTE

      if (retryAfter > 0) duration = retryAfter + 1000
      else if (type.includes("free-limit") || status === 429) duration = 10 * MINUTE
      else if (status === 401 || status === 403 || type.includes("auth")) duration = 15 * MINUTE
      else if (status === 404 || type.includes("invalid-request") || /model (?:is )?unavailable/i.test(message)) duration = 30 * MINUTE
      else if (status >= 500 || type.includes("transport") || type.includes("timeout") || type.includes("unavailable")) duration = 2 * MINUTE

      duration = Math.max(5_000, Math.min(duration, 24 * HOUR))
      cooldowns.set(keyOf(model), now + duration)
      debugLog("cooldown", keyOf(model), duration, type, status)
    }

    const expectSwitch = (sessionID: string, ref: AnyRef) => {
      let map = expectedSwitches.get(sessionID)
      if (!map) {
        map = new Map()
        expectedSwitches.set(sessionID, map)
      }
      map.set(keyOf(ref), Date.now())
    }

    const forgetExpected = (sessionID: string, ref: AnyRef) => {
      const map = expectedSwitches.get(sessionID)
      if (!map) return
      map.delete(keyOf(ref))
      if (map.size === 0) expectedSwitches.delete(sessionID)
    }

    const consumeExpected = (sessionID: string, key: string): boolean => {
      const map = expectedSwitches.get(sessionID)
      if (!map) return false
      const at = map.get(key)
      if (at === undefined) return false
      map.delete(key)
      if (map.size === 0) expectedSwitches.delete(sessionID)
      return Date.now() - at < 15_000
    }

    const switchTo = async (sessionID: string, ref: AnyRef) => {
      expectSwitch(sessionID, ref)
      // Publish the expectation to the shared state file BEFORE the switch so
      // other plugin instances recognise the resulting event as the plugin's
      // own instead of a manual pick.
      setExpectedSwitch(sessionID, keyOf(ref))
      try {
        await ctx.session.switchModel({ sessionID, model: { providerID: ref.providerID, id: ref.id } })
        // Persist the routing decision so the session stays managed across
        // restarts; restoring to auto clears the mark.
        if (isAuto(ref)) clearRouteMark(sessionID)
        else setRouteMark(sessionID, keyOf(ref))
      } catch (error) {
        forgetExpected(sessionID, ref)
        throw error
      }
    }

    // A session is "new" when its history holds no assistant message yet,
    // i.e. the incoming prompt is its first one. Fail-safe: on any error the
    // session counts as established and is left alone.
    const isNewSession = async (sessionID: string): Promise<boolean> => {
      try {
        const result: any = await ctx.session.context({ sessionID })
        const messages = Array.isArray(result) ? result : result?.data ?? []
        return !messages.some((m: any) => m?.type === "assistant")
      } catch {
        return false
      }
    }

    const estimateContextTokens = async (sessionID: string, prompt: any): Promise<number> => {
      let tokens = Math.ceil(String(prompt?.text ?? "").length / 4)
      for (const file of prompt?.files ?? []) {
        tokens += estimateFileTokens(String(file?.uri ?? ""), String(file?.name ?? ""))
      }
      try {
        const result: any = await ctx.session.context({ sessionID })
        const messages = Array.isArray(result) ? result : result?.data ?? []
        for (let i = messages.length - 1; i >= 0; i--) {
          const message = messages[i]
          if (message?.type === "assistant") {
            if (message.tokens) {
              const used = Number(message.tokens.input ?? 0) + Number(message.tokens.output ?? 0)
              if (used > 0) return tokens + used
            }
            break
          }
        }
      } catch {}
      return tokens
    }

    const rankCandidates = async (event: any, session: any): Promise<AnyModel[]> => {
      const models = await fetchModels()
      const candidates = models.filter(isFreeCandidate)
      if (candidates.length === 0) return []

      const prompt = event.prompt ?? {}
      const text = String(prompt.text ?? "")
      const { modalities, hasCodeFile } = detectModalities(prompt.files)

      const coding = hasCodeFile || CODE_KEYWORDS.test(text) || CODE_SYMBOL.test(text)
      let reasoning = REASONING_KEYWORDS.test(text)
      if (text.length > 4000) reasoning = true

      const textOnly = Array.from(modalities).every((modality) => modality === "text")
      const fast =
        !coding &&
        !reasoning &&
        textOnly &&
        (text.length <= 160 || (text.length <= 420 && SIMPLE_INTENT.test(text)))

      const neededTokens = await estimateContextTokens(session.id, prompt)
      const requiredModalities = Array.from(modalities).filter((modality) => modality !== "text")
      const now = Date.now()

      const scored = candidates.map((model) => {
        const inputs = Array.isArray(model.capabilities?.input) ? model.capabilities.input : ["text"]
        const missingModalities = requiredModalities.filter((modality) => !inputs.includes(modality)).length
        const contextLimit = Number(model.limit?.context ?? 0)

        let score = qualityScore(model)
        if (coding) score += codingScore(model)
        if (reasoning) score += reasoningScore(model)
        if (fast) score += speedScore(model) * 1.8
        if (!coding && !reasoning && !fast) score += speedScore(model) * 0.5
        if (requiredModalities.includes("image")) score += visionScore(model)
        if (requiredModalities.length > 0) score -= missingModalities * 500

        if (neededTokens > 32_000) {
          if (contextLimit >= neededTokens) score += 50
          else score -= 60
        }
        if (isCooling(model, now)) score -= 1000

        return { model, score }
      })

      scored.sort(
        (a, b) =>
          b.score - a.score ||
          a.model.providerID.localeCompare(b.model.providerID) ||
          a.model.id.localeCompare(b.model.id),
      )

      const ranked = scored.map((entry) => entry.model)
      debugLog("rank", {
        sessionID: session?.id,
        text: text.slice(0, 160),
        coding,
        reasoning,
        fast,
        modalities: Array.from(modalities),
        neededTokens,
        top: scored.slice(0, 5).map((entry) => ({ key: keyOf(entry.model), score: Math.round(entry.score * 10) / 10 })),
      })
      return ranked
    }

    const pickAuxiliary = (kind: string): AnyModel | null => {
      const pool = cachedModels.filter((model) => model.providerID === PROVIDER_ID && isFreeCandidate(model))
      if (pool.length === 0) return null
      const now = Date.now()
      const available = pool.filter((model) => !isCooling(model, now))
      const list = available.length > 0 ? available : pool
      const scored = list.map((model) => {
        let score = 0
        if (kind === "title" || kind === "generate") {
          score = speedScore(model) * 3 + qualityScore(model)
        } else if (kind === "compaction") {
          score = Math.log2(Math.max(1, Number(model.limit?.context ?? 1))) * 6 + qualityScore(model) * 0.25
        } else {
          score = qualityScore(model) + codingScore(model) * 0.7 + reasoningScore(model) * 0.3
        }
        return { model, score }
      })
      scored.sort((a, b) => b.score - a.score || a.model.id.localeCompare(b.model.id))
      return scored[0]?.model ?? null
    }

    // Add the selectable "Auto (free)" pseudo-model under the OpenCode provider.
    try {
      registrations.push(
        await ctx.model.transform((editor: any) => {
          editor.update(PROVIDER_ID, AUTO_ID, (model: any) => {
            model.name = "Auto (free)"
            model.family = "auto"
            model.type = "chat"
            model.capabilities.tools = true
            model.capabilities.input = ["text", "image", "pdf", "audio", "video"]
            model.capabilities.output = ["text"]
            model.limit.context = 4_194_304
            model.limit.output = 262_144
            model.enabled = true
            model.status = "active"
            model.variants = []
            model.cost = [{ input: 0, output: 0, cache: { read: 0, write: 0 } }]
            model.time = { ...(model.time ?? {}), released: 0 }
          })
        }),
      )
    } catch (error) {
      debugLog("model transform failed", String(error))
    }

    try {
      await fetchModels()
    } catch (error) {
      debugLog("initial model fetch failed", String(error))
    }

    // Read the default model selection so sessions inheriting it are detected
    await refreshDefaultModel()

    registrations.push(
      await ctx.session.hook("prompt", async (event: any) => {
        try {
          const sessionID = String(event.sessionID)
          const session = await ctx.session.get({ sessionID })

          // Sessions without an explicit model inherit the config default, which
          // can change; re-read it so detection is always fresh.
          if (!session.model) await refreshDefaultModel()

          // Check if this session is auto-managed (explicit auto, config default,
          // or a model the plugin routed it to)
          const isAutoSession = sessionUsesAuto(sessionID, session)

          if (isAutoSession) {
            autoSessions.add(sessionID)
          } else if (autoSessions.has(sessionID)) {
            const state = routes.get(sessionID)
            if (!state || state.currentKey !== keyOf(session.model)) {
              autoSessions.delete(sessionID)
              routes.delete(sessionID)
              return
            }
          }

          // The TUI's /new copies this machine's most recent model pick into
          // new sessions in the create payload, which fires no
          // session.model.selected event — so an inherited model looks like a
          // deliberate one. For a brand-new top-level session whose model
          // matches that recent pick and was never deliberately chosen for
          // the session, treat it as inherited and take over routing, so
          // every new session behaves like an auto-default one. Models set
          // explicitly elsewhere (CLI --model, API) that don't match the
          // recent pick are left alone.
          if (
            !autoSessions.has(sessionID) &&
            session.model &&
            !isAuto(session.model) &&
            !hasRouteMark(sessionID, session.model) &&
            !hasSelection(sessionID) &&
            !session.parentID &&
            recentPickKey() === keyOf(session.model) &&
            (await isNewSession(sessionID))
          ) {
            autoSessions.add(sessionID)
            debugLog("new session: inherited model, taking over", sessionID, keyOf(session.model))
          }

          if (!autoSessions.has(sessionID)) return

          const ranked = await rankCandidates(event, session)
          if (ranked.length === 0) {
            debugLog("no free candidates available")
            return
          }

          const best = ranked[0]
          routes.set(sessionID, {
            candidates: ranked,
            tried: new Set([keyOf(best)]),
            currentKey: keyOf(best),
            active: true,
          })

          if (!sameModel(session.model, best)) {
            await switchTo(sessionID, best)
          }
          debugLog("route", sessionID, keyOf(best))
        } catch (error) {
          debugLog("prompt hook error", String(error))
        }
      }),
    )

    registrations.push(
      await ctx.session.hook(
        "retry",
        async (event: any) => {
          try {
            const sessionID = String(event.sessionID)
            const session = await ctx.session.get({ sessionID })

            // Sessions without an explicit model inherit the config default, which
            // can change; re-read it so detection is always fresh.
            if (!session.model) await refreshDefaultModel()

            // Check if this is an auto session. In-memory tracking counts too:
            // after a cross-provider switch the session model is no longer an
            // OpenCode model, but the session is still auto-managed.
            const isAutoSession = autoSessions.has(sessionID) || sessionUsesAuto(sessionID, session)

            if (!isAutoSession) return

            // If not in autoSessions yet, add it and set up routing. The failed
            // model becomes the current key so the mismatch check below still
            // matches when the request used a different model than the ranked
            // best (e.g. the model.resolve hook re-picked for this request).
            if (!autoSessions.has(sessionID)) {
              autoSessions.add(sessionID)
              const failedKey = keyOf(event.model)
              const ranked = await rankCandidates(event, session)
              if (ranked.length > 0) {
                routes.set(sessionID, {
                  candidates: ranked,
                  tried: new Set([failedKey]),
                  currentKey: failedKey,
                  active: true,
                })
                debugLog("retry: initialized auto session", sessionID, failedKey)
              }
            }

            const state = routes.get(sessionID)
            if (!state || !state.active) return

            const agent = String(event.agent ?? "")
            if (agent === "title" || agent === "compaction" || agent === "summary") return

            const error = event.error ?? {}
            const type = String(error.type ?? "")
            const message = String(error.message ?? "")
            if (
              type.includes("context") ||
              /context (?:length|window)|too many tokens|overflow/i.test(message) ||
              type.includes("abort") ||
              type.includes("cancel")
            ) {
              return
            }

            const failedKey = keyOf(event.model)
            if (state.currentKey !== failedKey) {
              // The request may have used a different model than the route state
              // (e.g. model.resolve re-picked for this request). Adopt it when it
              // is a known candidate so the fallback chain keeps working.
              if (!state.candidates.some((model) => keyOf(model) === failedKey)) return
              state.currentKey = failedKey
            }

            markCooldown(event.model, error)
            state.tried.add(failedKey)

            const now = Date.now()
            const next =
              state.candidates.find((model) => !state.tried.has(keyOf(model)) && !isCooling(model, now)) ??
              state.candidates.find((model) => !state.tried.has(keyOf(model)))

            if (!next) {
              event.decision = { retry: false }
              debugLog("no fallback left", sessionID, failedKey)
              return
            }

            state.tried.add(keyOf(next))
            state.currentKey = keyOf(next)
            await switchTo(sessionID, next)
            event.decision = { retry: true, delay: 0 }
            debugLog("fallback", sessionID, failedKey, "->", keyOf(next), type, error.status)
          } catch (error) {
            debugLog("retry hook error", String(error))
          }
        },
      ),
    )

    registrations.push(
      await ctx.session.hook(
        "experimental.model.resolve",
        async (event: any) => {
          try {
            // Only redirect requests for auto sessions or models the plugin
            // routed; a manually selected model is used as-is.
            if (!isAuto(event.model) && !hasRouteMark(String(event.sessionID), event.model)) return
            if (cachedModels.length === 0) {
              try {
                await fetchModels()
              } catch {}
            }
            const pick = pickAuxiliary(String(event.kind ?? ""))
            if (!pick) return
            event.model = { providerID: pick.providerID, id: pick.id }
            debugLog("resolve", event.sessionID, event.kind, keyOf(pick))
          } catch (error) {
            debugLog("model resolve hook error", String(error))
          }
        },
        { providerID: PROVIDER_ID },
      ),
    )

    const controller = new AbortController()
    const eventTypes = [
      "session.model.selected",
      "session.execution.succeeded",
      "session.execution.failed",
      "session.execution.interrupted",
      "model.updated",
      "provider.updated",
      "models-dev.refreshed",
      "config.updated",
    ]

    const handleEvent = async (event: any) => {
      const data: any = event?.data ?? {}
      const sessionID = String(data.sessionID ?? "")

      if (
        event.type === "model.updated" ||
        event.type === "provider.updated" ||
        event.type === "models-dev.refreshed" ||
        event.type === "config.updated"
      ) {
        try {
          await fetchModels()
        } catch {}
        try {
          await refreshDefaultModel()
        } catch {}
        return
      }

      if (event.type === "session.model.selected") {
        if (!sessionID) return
        const key = keyOf(data.model)
        // The owning instance consumes its in-memory expectation; every other
        // instance sees the shared one and stays out of the way.
        if (consumeExpected(sessionID, key) || isExpectedSwitchFresh(sessionID, key)) return
        if (isAuto(data.model)) {
          autoSessions.add(sessionID)
          debugLog("auto selected", sessionID)
        } else {
          // The user (or another client) picked a model: respect it until they
          // change it. Record the deliberate selection (persisted, ungated so
          // every instance sees it) so the inherited-model rule never
          // overrides a pick the user made for this session. Also drop the
          // persisted route mark so the plugin never re-manages the session;
          // only the instance that was managing it clears the mark, so
          // instances cannot erase marks written by another instance's switch.
          recordSelection(sessionID, key)
          const managed = autoSessions.has(sessionID) || routes.has(sessionID)
          autoSessions.delete(sessionID)
          routes.delete(sessionID)
          if (managed) clearRouteMark(sessionID)
          debugLog("auto disabled (manual switch)", sessionID, key)
        }
        return
      }

      if (
        event.type === "session.execution.succeeded" ||
        event.type === "session.execution.failed" ||
        event.type === "session.execution.interrupted"
      ) {
        if (!sessionID) return
        const state = routes.get(sessionID)
        if (!state || !state.active) return
        state.active = false
        routes.delete(sessionID)
        if (!autoSessions.has(sessionID)) return
        try {
          const session = await ctx.session.get({ sessionID })
          if (isAuto(session.model)) return
          await switchTo(sessionID, AUTO_REF)
          debugLog("restored auto", sessionID)
        } catch (error) {
          debugLog("restore auto failed", String(error))
        }
      }
    }

    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ types: eventTypes, signal: controller.signal })) {
          try {
            await handleEvent(event)
          } catch (error) {
            debugLog("event handler error", String(error))
          }
        }
      } catch (error) {
        if (!controller.signal.aborted) debugLog("event stream ended", String(error))
      }
    })()

    return async () => {
      controller.abort()
      for (const registration of registrations.reverse()) {
        try {
          await registration?.dispose?.()
        } catch {}
      }
    }
  },
})
PLUGIN_EOF

# 3. Ensure the plugin entry and default model exist in the config.
#    Only "plugins" and "model" are touched; every other setting is
#    preserved. If both are already in place the file is not modified.
log "Checking config at $CONFIG_FILE"

cat >/tmp/opencode-merge-config.mjs <<'NODE_EOF'
import fs from "fs";

// Minimal config updater for the auto-router plugin.
//
// It touches exactly two keys and nothing else:
//   1. "plugins" — ensures the "./auto-router" entry exists
//   2. "model"   — ensures the default is "opencode/auto"
//
// Comments, formatting, key order, and every other setting are preserved.
// When both keys are already in place the file is not touched at all. When
// automatic editing is not safe (unparseable or unexpected config), the file
// is left untouched and manual instructions are printed instead.

const configPath = process.argv[2];
const pluginEntry = "./auto-router";
const MODEL_TARGET = "opencode/auto";

// Strip // and /* */ comments (string-aware) so the result can be parsed.
function stripComments(raw) {
  let stripped = "";
  let inString = false;
  let stringChar = "";
  let inLineComment = false;
  let inBlockComment = false;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    const next = raw[i + 1];

    if (inLineComment) {
      if (ch === "\n") inLineComment = false;
      continue;
    }
    if (inBlockComment) {
      if (ch === "*" && next === "/") { inBlockComment = false; i++; }
      continue;
    }
    if (inString) {
      stripped += ch;
      if (ch === stringChar && raw[i - 1] !== "\\") inString = false;
      continue;
    }
    if (ch === '"' || ch === "'" || ch === "`") {
      inString = true;
      stringChar = ch;
      stripped += ch;
      continue;
    }
    if (ch === "/" && next === "/") { inLineComment = true; i++; continue; }
    if (ch === "/" && next === "*") { inBlockComment = true; i++; continue; }
    stripped += ch;
  }
  return stripped;
}

// Locate the root "{" and the top-level "plugins" array / "model" value in
// the raw text, ignoring comments and strings. Positions are offsets into
// `raw`. Also reports whether the root object already has any keys.
function scanConfig(raw) {
  const result = { firstBrace: -1, pluginsOpen: -1, pluginsClose: -1, modelKeyFound: false, modelValue: null, rootKeySeen: false };
  let inLine = false, inBlock = false;
  let braceDepth = 0, arrDepth = 0, markArr = false;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i], next = raw[i + 1];
    if (inLine) { if (ch === "\n") inLine = false; continue; }
    if (inBlock) { if (ch === "*" && next === "/") { inBlock = false; i++; } continue; }
    if (ch === '"' || ch === "'" || ch === "`") {
      // Read the whole quoted token; if it is a root-level key followed by
      // ":", locate its value.
      const start = i;
      let j = i + 1;
      while (j < raw.length) {
        const c2 = raw[j];
        if (c2 === "\\") { j += 2; continue; }
        if (c2 === ch) break;
        j++;
      }
      let k = j + 1;
      while (k < raw.length && /\s/.test(raw[k])) k++;
      if (raw[k] === ":" && braceDepth === 1) {
        const str = raw.slice(start + 1, j);
        if (str === "plugins" && result.pluginsOpen < 0) {
          let v = k + 1;
          while (v < raw.length && /\s/.test(raw[v])) v++;
          if (raw[v] === "[") result.pluginsOpen = v;
        } else if (str === "model" && !result.modelKeyFound) {
          result.modelKeyFound = true;
          let v = k + 1;
          while (v < raw.length && /\s/.test(raw[v])) v++;
          if (raw[v] === '"') {
            let e = v + 1;
            while (e < raw.length) {
              const c3 = raw[e];
              if (c3 === "\\") { e += 2; continue; }
              if (c3 === '"') break;
              e++;
            }
            if (e < raw.length) result.modelValue = { start: v, end: e };
          }
        }
        result.rootKeySeen = true;
      }
      i = j;
      continue;
    }
    if (ch === "/" && next === "/") { inLine = true; i++; continue; }
    if (ch === "/" && next === "*") { inBlock = true; i++; continue; }
    if (ch === "{") {
      braceDepth++;
      if (result.firstBrace < 0 && braceDepth === 1) result.firstBrace = i;
    } else if (ch === "}") braceDepth--;
    else if (ch === "[") {
      if (result.pluginsOpen === i) markArr = true;
      arrDepth++;
    } else if (ch === "]") {
      if (markArr && arrDepth === 1) { result.pluginsClose = i; markArr = false; }
      arrDepth--;
    }
  }
  return result;
}

// Insert a new top-level key right after the root opening brace.
function insertKeyAfterBrace(raw, scan, key, valueJson) {
  if (scan.firstBrace < 0) return null;
  const after = raw.slice(scan.firstBrace + 1);
  const comma = scan.rootKeySeen ? "," : "";
  const m = after.match(/\n([ \t]*)\S/);
  const indent = m ? m[1] : "  ";
  const line = `${indent}"${key}": ${valueJson}${comma}`;
  return raw.slice(0, scan.firstBrace + 1) + "\n" + line + after;
}

// Ensure the plugin entry exists in the "plugins" array.
function editPlugins(raw) {
  const scan = scanConfig(raw);
  const json = JSON.stringify(pluginEntry);
  if (scan.pluginsOpen >= 0 && scan.pluginsClose > scan.pluginsOpen) {
    const open = scan.pluginsOpen, close = scan.pluginsClose;
    const inner = raw.slice(open + 1, close);
    if (!inner.trim()) {
      // Empty array: [ -> ["./auto-router"]
      return raw.slice(0, open + 1) + json + raw.slice(close);
    }
    const trailing = inner.match(/\s*$/)[0];
    const body = inner.slice(0, inner.length - trailing.length);
    if (body.includes("\n")) {
      // Multi-line array: append a new line matching the item indentation.
      const lines = body.split("\n");
      const indent = (lines[lines.length - 1].match(/^[ \t]*/) || ["  "])[0];
      const newBody = body.replace(/\s*$/, "") + ",\n" + indent + json;
      return raw.slice(0, open + 1) + newBody + trailing + raw.slice(close);
    }
    // Single-line array: append inline.
    return raw.slice(0, open + 1) + body.replace(/\s*$/, "") + ", " + json + trailing + raw.slice(close);
  }
  // No plugins key: add one.
  return insertKeyAfterBrace(raw, scan, "plugins", `[${json}]`);
}

// Ensure the default model is "opencode/auto".
function editModel(raw, existing) {
  if (existing.model === MODEL_TARGET) return { text: raw, changed: false };
  const scan = scanConfig(raw);
  if (scan.modelValue) {
    // Replace the existing string value in place.
    const text =
      raw.slice(0, scan.modelValue.start) +
      JSON.stringify(MODEL_TARGET) +
      raw.slice(scan.modelValue.end + 1);
    return { text, changed: true };
  }
  if (scan.modelKeyFound) return null; // non-string model value: do not touch
  const text = insertKeyAfterBrace(raw, scan, "model", JSON.stringify(MODEL_TARGET));
  return text === null ? null : { text, changed: true };
}

// The edited text must parse and differ from the original only in plugins
// and model.
function validate(updatedRaw, existing) {
  try {
    const parsed = JSON.parse(stripComments(updatedRaw.replace(/^\uFEFF/, "")));
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return false;
    if (!Array.isArray(parsed.plugins) || !parsed.plugins.includes(pluginEntry)) return false;
    if (parsed.model !== MODEL_TARGET) return false;
    for (const key of Object.keys(existing)) {
      if (key === "plugins" || key === "model") continue;
      if (JSON.stringify(parsed[key]) !== JSON.stringify(existing[key])) return false;
    }
    let expected = Object.keys(existing).length;
    if (!Object.prototype.hasOwnProperty.call(existing, "plugins")) expected++;
    if (!Object.prototype.hasOwnProperty.call(existing, "model")) expected++;
    if (Object.keys(parsed).length !== expected) return false;
    return true;
  } catch {
    return false;
  }
}

function manualHelp() {
  console.warn("Could not update the config automatically; it was left untouched.");
  console.warn(`Add "${pluginEntry}" to the "plugins" array and set "model" to "${MODEL_TARGET}" manually.`);
}

if (!fs.existsSync(configPath)) {
  fs.writeFileSync(
    configPath,
    JSON.stringify({ model: MODEL_TARGET, plugins: [pluginEntry] }, null, 2) + "\n",
  );
  console.log(`Created config with the plugin entry and default model "${MODEL_TARGET}":`, configPath);
  process.exit(0);
}

const raw = fs.readFileSync(configPath, "utf8");
let existing;
try {
  existing = JSON.parse(stripComments(raw.replace(/^\uFEFF/, "")));
} catch (e) {
  console.warn(`Could not parse the existing config (${e.message}); it was left untouched.`);
  manualHelp();
  process.exit(0);
}
if (!existing || typeof existing !== "object" || Array.isArray(existing)) {
  console.warn("Unexpected config shape; it was left untouched.");
  manualHelp();
  process.exit(0);
}
if (Object.prototype.hasOwnProperty.call(existing, "plugins") && !Array.isArray(existing.plugins)) {
  console.warn('"plugins" is not an array; the config was left untouched.');
  manualHelp();
  process.exit(0);
}
if (Object.prototype.hasOwnProperty.call(existing, "model") && typeof existing.model !== "string") {
  console.warn('"model" is not a string; the config was left untouched.');
  manualHelp();
  process.exit(0);
}

const plugins = Array.isArray(existing.plugins) ? existing.plugins : [];
const needPlugins = !plugins.includes(pluginEntry);
const needModel = existing.model !== MODEL_TARGET;

if (!needPlugins && !needModel) {
  console.log("Plugin entry and default model already in place; config left untouched.");
  process.exit(0);
}

let text = raw;
if (needModel) {
  const result = editModel(text, existing);
  if (result === null) {
    console.warn('Could not set the default model safely; the config was left untouched.');
    manualHelp();
    process.exit(0);
  }
  text = result.text;
}
if (needPlugins) {
  const updated = editPlugins(text);
  if (updated === null) {
    console.warn("Could not add the plugin entry safely; the config was left untouched.");
    manualHelp();
    process.exit(0);
  }
  text = updated;
}

if (!validate(text, existing)) {
  console.warn("Could not edit the config safely; it was left untouched.");
  manualHelp();
  process.exit(0);
}

fs.writeFileSync(configPath, text);
if (needModel) {
  const was = existing.model === undefined ? "(not set)" : existing.model;
  console.log(`Default model set to ${MODEL_TARGET} (was: ${was})`);
}
if (needPlugins) console.log(`Plugin entry "${pluginEntry}" added to "plugins"`);
console.log("All other settings preserved:", configPath);
NODE_EOF

node /tmp/opencode-merge-config.mjs "$CONFIG_FILE"

# 4. Verify
log "Verifying installation..."
if command -v opencode >/dev/null 2>&1; then
  opencode plugin list 2>/dev/null | grep -q "auto-free-router" && log "Plugin registered ✓" || warn "Plugin not listed yet (may need restart)"
  opencode models 2>/dev/null | grep -q "opencode/auto" && log "Auto model visible ✓" || warn "Auto model not visible yet (may need restart)"
else
  warn "opencode CLI not in PATH; restart shell or run 'opencode plugin list' manually"
fi
cat <<'HOWTO'

======================================================================
 Auto (free) router — what was set up and how it works
======================================================================
 * "Auto (free)" was added to /models and set as the default model,
   so every new session uses it automatically.

 * Each prompt is routed to the best available zero-cost model across
   all connected providers (ranked for coding, reasoning, speed,
   vision, and context size).

 * If a model hits a rate limit or errors, the session automatically
   falls back to the next best free model and continues.

 * After each turn, an auto session switches back to "Auto (free)".

 * Models you pick manually from /models are respected: the plugin
   never switches or resets them until you change the selection.

 * Change the default: edit "model" in
   ~/.config/opencode/opencode.jsonc (any "provider/model" value).

 * Disable the router: remove "./auto-router" from "plugins" and set
   "model" back to the default you want.

 * Debug routing: start OpenCode with OPENCODE_AUTO_ROUTER_DEBUG=1;
   logs go to /tmp/opencode/auto-router.log
======================================================================

HOWTO
log "Done. Restart OpenCode to activate the plugin."
