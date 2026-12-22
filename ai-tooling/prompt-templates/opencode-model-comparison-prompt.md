# OpenCode Model Comparison Prompt

**Ready-to-copy prompt** that inventories every chat model available in your OpenCode
setup — across **all** configured providers, including external ones and free variants —
and returns a ranked comparison by context window, capability, response quality and value.

---

## Usage

```bash
# Run inside a project/session where your providers are configured
opencode run "$(cat ~/dotfiles-kathirr007/ai-tooling/prompt-templates/opencode-model-comparison-prompt.md)"

# ...or straight from GitHub, no clone needed
opencode run "$(curl -fsSL https://raw.githubusercontent.com/kathirr007/dotfiles-kathirr007/main/ai-tooling/prompt-templates/opencode-model-comparison-prompt.md)"

# 1. The agent enumerates models with the `models` tool (all providers, no filter)
# 2. It collects context window, pricing and capabilities per model
# 3. You get a weighted ranked table + "winner" lists (coding, long docs, free, value, fastest)
```

Tweak the request after pasting if needed, e.g. `Only consider free models.` or
`Weight coding 50% and cost 0%.`

> Run it in the environment you care about: a model available on one machine may not be
> configured on another.

---

## The Complete Prompt

Copy everything inside the code block below:

```text
You are a model-selection analyst working inside this OpenCode environment.

GOAL: Inventory every chat model available here across ALL configured providers
(including external/remote providers and free variants), then produce a ranked,
sorted comparison by context window, capability, response quality and value.

STEP 1 - ENUMERATE (do not skip any)
1. Call the `models` tool in the `opencode` namespace with no provider filter to
   get every model from every configured provider. If it needs a filter, call it
   once per provider you find in opencode.json / auth, and once with
   type: "chat".
2. Group the results by provider. Include sub-providers, free tiers and anything
   added via `opencode auth login` or opencode.json.
3. Exclude image/video/embedding models from the main table, but list them in a
   short "non-chat models" footnote if present.

STEP 2 - COLLECT FACTS PER MODEL
Context window, max output tokens, price per 1M input/output tokens (mark
free ones), tool calling, reasoning/thinking, vision/image input, file
attachments, structured output, and release generation if shown.
Use the `models` tool output as the source of truth - never your memory.

STEP 3 - CAPABILITY & QUALITY RATINGS
For each model rate 1-10: general response quality, coding, reasoning,
long-context reliability, tool use, speed. Base this on model family and
release generation, and mark anything you are unsure about as "estimated"
instead of inventing specs.

STEP 4 - SCORE AND RANK
State your weights (default: quality 35%, coding 25%, context 20%,
cost-efficiency 15%, speed 5%; adjust if I say so), compute a weighted score,
and output:
A. Overall ranked table: Rank | Model | Provider | Context | $/1M in | $/1M out
   | Quality | Best use case
B. Short "winner" lists: best for coding, best for long documents, best free,
   best value, fastest.
C. Caveats: which numbers are verified vs estimated, and which models are
   unknown to you.

RULES
- Only list models that actually exist in this environment.
- Mark unverifiable fields as "unknown".
- If two entries are the same model under different providers, say so and keep
  both prices.
```

---

## Short version

One-liner variant for quick pastes:

```text
List every model available in this OpenCode environment across all providers
(the `models` tool in the `opencode` namespace is the source of truth), then
rate each 1-10 on quality, coding, reasoning, long-context and value, and give
me one ranked table sorted by a weighted score plus separate winners for
coding, long documents, free and cheapest. Mark estimated numbers as estimated.
```

---

## Notes

- The `models` tool is the source of truth for what is installed; the prompt is written
  to prevent the agent from padding the list with models it remembers from training data.
- "External providers" means any provider added through `opencode auth login` or
  `opencode.json` (OpenRouter, Anthropic, Groq, local Ollama, etc.) — included
  automatically because Step 1 enumerates all providers.
- Quality ratings are the agent's judgement based on model family/generation, so treat
  them as estimates unless the agent has live benchmark data.

---

## License

Part of [dotfiles-kathirr007](https://github.com/kathirr007/dotfiles-kathirr007) — MIT License
