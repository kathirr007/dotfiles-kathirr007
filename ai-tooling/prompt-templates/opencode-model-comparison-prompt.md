# OpenCode Model Comparison Prompt

**Ready-to-copy prompt** that inventories every **free** chat model available in your OpenCode
setup — across **all** configured providers, including external ones — and returns a ranked
comparison by context window, capability, response quality and value.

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

Tweak the request after pasting if needed, e.g. `Weight coding 50% and speed 0%.` or
`Only providers: openrouter, ollama.`

> Run it in the environment you care about: a model available on one machine may not be
> configured on another.

---

## The Complete Prompt

Copy everything inside the code block below:

```text
You are a model-selection analyst working inside this OpenCode environment.

GOAL: Inventory every FREE chat model available here across ALL configured
providers (including external/remote providers), then produce a ranked, sorted
comparison by context window, capability, response quality and value.

STEP 1 - ENUMERATE (do not skip any)
1. Call the `models` tool in the `opencode` namespace with no provider filter to
   get every model from every configured provider. If it needs a filter, call it
   once per provider you find in opencode.json / auth, and once with
   type: "chat".
2. Group the results by provider. Include sub-providers, free tiers and anything
   added via `opencode auth login` or opencode.json.
3. Keep ONLY free models: zero input and output price, or explicitly marked
   free. Drop paid models. If a model's pricing is unknown, list it in a
   separate "unknown pricing" footnote instead of assuming it is free.
4. If no free chat models exist, say so and stop.

STEP 2 - COLLECT FACTS PER MODEL
Context window, max output tokens, confirm each is free ($0 input and output),
tool calling, reasoning/thinking, vision/image input, file attachments,
structured output, and release generation if shown.
Use the `models` tool output as the source of truth - never your memory.

STEP 3 - CAPABILITY & QUALITY RATINGS
For each model rate 1-10: general response quality, coding, reasoning,
long-context reliability, tool use, speed. Base this on model family and
release generation, and mark anything you are unsure about as "estimated"
instead of inventing specs.

STEP 4 - SCORE AND RANK
State your weights (default: quality 40%, coding 30%, context 20%, speed 10%;
adjust if I say so - cost-efficiency is omitted since every model is free),
compute a weighted score, and output:
A. Overall ranked table: Rank | Model | Provider | Context | Quality | Tools
   | Best use case
B. Short "winner" lists: best for coding, best for long documents, largest
   context, best tool use, fastest.
C. Caveats: which numbers are verified vs estimated, and which models are
   unknown to you.

RULES
- Only list models that actually exist in this environment AND are free.
- Mark unverifiable fields as "unknown".
- If two entries are the same model under different providers, say so and keep
  both entries.
```

---

## Short version

One-liner variant for quick pastes:

```text
List every FREE model available in this OpenCode environment across all
providers (the `models` tool in the `opencode` namespace is the source of truth;
zero price only), then rate each 1-10 on quality, coding, reasoning, long-context
and speed, and give me one ranked table sorted by a weighted score plus separate
winners for coding, long documents, largest context and fastest. Mark estimated
numbers as estimated.
```

---

## Notes

- The `models` tool is the source of truth for what is installed; the prompt is written
  to prevent the agent from padding the list with models it remembers from training data.
- "Free" means the `models` tool reports $0 input and output pricing (or marks the model
  free). Models with unknown pricing go into a footnote, not the ranked table.
- "External providers" means any provider added through `opencode auth login` or
  `opencode.json` (OpenRouter, Anthropic, Groq, local Ollama, etc.) — included
  automatically because Step 1 enumerates all providers.
- Quality ratings are the agent's judgement based on model family/generation, so treat
  them as estimates unless the agent has live benchmark data.

---

## License

Part of [dotfiles-kathirr007](https://github.com/kathirr007/dotfiles-kathirr007) — MIT License
