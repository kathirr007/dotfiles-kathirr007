# Global instructions

## Winget Timeout

When running `winget` commands to install, upgrade, or download applications, always set the command timeout to at least **1800000 milliseconds** (30 minutes). Winget downloads can take several minutes and will fail if killed at a shorter default timeout. Never use the default timeout for `winget install`, `winget upgrade`, or `winget download` operations.

## Web Access (never stop at a quota error)

The built-in `websearch` API frequently hits quota (HTTP 402/429, monthly caps).
A quota/rate-limit/cap error is never a final answer: switch to the next tier in
the same turn, without asking the user. Only report "could not fetch" after every
tier below has been tried, and then name which tiers failed.

1. Known URL: if the exact page is known (docs, product/manufacturer page), `webfetch` it directly. No search quota is used.
2. TinyFish MCP (`search`, then `fetch_content`) via Code Mode `tools.tinyfish.*`, server `https://agent.tinyfish.ai/mcp`, authenticated with the stored API key (no browser sign-in). Search/fetch are free within the daily allowance (12,000 searches/day, resets 00:00 UTC); verified working 2026-12-13. Prefer it over native websearch/webfetch when it is connected.
3. Built-in `websearch` tool (configured as provider `"random"` in `opencode.json`, so OpenCode auto-fails-over when a provider is rate-limited/quota-exhausted). Try it once.
4. Parallel MCP (`web_search`, then `web_fetch`) via Code Mode `tools.parallel.*`, server `https://mcp.parallel.ai/mcp`. Anonymous and free: no API key or account needed (lower rate limits, nothing billed past the limit); verified working 2026-12-13. Signing in / adding `PARALLEL_API_KEY` only raises limits and unlocks `web_research`.
5. Exa MCP (`web_search_exa`, `web_fetch_exa`, plus authed `agent_run`/`agent_run_status`) via Code Mode `tools.exa.*`, server `https://mcp.exa.ai/mcp`. Authenticated via `x-api-key` header referencing `{file:secrets/exa-api-key}` (same key also stored in User env `EXA_API_KEY`); usage draws on the free Starter $10/mo credits. Verified working 2026-12-13.
6. Tavily MCP (`tavily_search`, then `tavily_extract` to read pages) via Code Mode `tools.tavily.*`, server `https://mcp.tavily.com/mcp/`. Authenticated via OAuth (signed in through `/mcps`); usage draws on the Tavily account's credits. An authenticated Tavily CLI (`tvly search|extract|map|crawl|research` via shell, OAuth token in `~/.tavily/config.json`) and global `tavily-*` skills are also installed.
7. Quota-free fallback (no API key): `webfetch` a Bing results page, `https://www.bing.com/search?q=<URL-encoded query>`, then `webfetch` the actual result pages to confirm. Bing result links are redirect wrappers; the real URL is in the displayed result and in the `u=a1<base64url>` parameter. Use distinctive/quoted query terms, and rephrase/retry once if results are irrelevant (Bing locale quirks).
8. Last resort: fetch the Bing results page (or a known source URL) with a shell HTTP request (`curl` / PowerShell `Invoke-WebRequest`) and parse the links, if the fetch tools are unavailable.

Endpoints verified dead for automated fetch on 2026-12-13 (bot challenges/blocks) — skip them, do not waste turns: DuckDuckGo HTML, Mojeek, Brave Search (429), Ecosia (403), Yahoo Search, Yandex, public SearXNG instances.

- Always confirm facts on the fetched source page itself, not search snippets alone. Cite the sources used.
- For prices, deals, availability, stock status, or product listings: fetch live data with the tiers above before answering. Do not rely on training data or cached snippets.
- Verify: live price, currency, in-stock vs out-of-stock, seller, and date checked. If a prior snippet conflicts with live page data, trust the live page and state the discrepancy.
- For AliExpress/Amazon/PrimeABGB style listings: select the exact capacity/variant, note that search-list prices often show the cheapest variant, and report $/TB or Rs./TB where relevant.
