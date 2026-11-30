# 🎯 Universal AI Tooling Setup Prompt
## Copy-paste this into ANY AI coding assistant (Copilot, Codex, Claude Code, Devin, Opencode, Cursor, Windsurf, etc.)

---

## 📋 THE PROMPT — Copy Everything Below This Line

---

# UNIVERSAL AI TOOLING SETUP — PROJECT ANALYSIS & OPTIMAL CONFIGURATION

You are an expert AI tooling architect. Your job: **analyze this project and configure the optimal AI-assisted development setup** that works across ALL major AI coding tools while minimizing token/credit usage and maximizing output quality.

## 🔍 STEP 1: PROJECT STATE DETECTION

First, determine the project state by examining the workspace:

```bash
# Run these checks (adapt commands to your shell)
ls -la
cat package.json 2>/dev/null || cat pyproject.toml 2>/dev/null || cat Cargo.toml 2>/dev/null || cat go.mod 2>/dev/null || echo "No standard config found"
git status 2>/dev/null | head -20
find . -maxdepth 2 -type f \( -name "*.json" -o -name "*.yaml" -o -name "*.yml" -o -name "*.toml" -o -name "*.md" \) | head -30
```

**Classify the project as:**
- **🟢 NEW/INITIAL** — No package.json, no src/, no meaningful code, git init only or empty
- **🟡 EARLY** — Config files exist, maybe 1-3 source files, basic structure
- **🔵 MID-STAGE** — Working codebase, multiple modules, tests, CI/CD, 10+ source files
- **🟣 MATURE** — Production-ready, extensive tests, docs, multiple environments, 50+ files

**REPORT YOUR CLASSIFICATION** and key findings (tech stack, architecture patterns, existing AI configs).

---

## 🎯 STEP 2A: IF NEW/INITIAL — REQUIREMENTS GATHERING

**ASK THE USER THESE QUESTIONS** (wait for answers before proceeding):

| # | Question | Purpose |
|---|----------|---------|
| 1 | **What are you building?** (web app, API, CLI, library, mobile, ML, etc.) | Determines framework, tooling, skills needed |
| 2 | **Primary language/framework?** (React/Next, Vue/Nuxt, Svelte, Express/Fastify/Hono, Python/FastAPI/Django, Go, Rust, etc.) | Language-specific skills, linters, formatters |
| 3 | **Target deployment?** (Vercel, AWS, Cloudflare, Docker, static, serverless, edge) | CI/CD, infra skills, env configs |
| 4 | **Database/ORM?** (PostgreSQL/Prisma, MongoDB/Mongoose, SQLite, Redis, none) | DB migration skills, seed scripts |
| 5 | **Auth strategy?** (Clerk, Auth0, NextAuth, Lucia, custom JWT, none) | Auth middleware skills |
| 6 | **Testing philosophy?** (Vitest/Jest, Playwright, Cypress, none, TDD) | Test generation skills |
| 7 | **Code quality tools?** (ESLint, Prettier, Biome, TypeScript strict, Husky) | Lint/format skills |
| 8 | **Team size & workflow?** (solo, 2-5, 5+, trunk-based, GitFlow, PR-heavy) | Agent roles, review skills |
| 9 | **AI tool preferences?** (which tools you'll use primarily: Copilot, Cursor, Claude Code, Devin, Opencode, Codex, Windsurf, etc.) | Tool-specific configs |
| 10 | **Budget/usage constraints?** (free tier, paid limits, enterprise, local-only) | Credit optimization strategy |

**Once answered, proceed to Step 3 with the gathered context.**

---

## 🎯 STEP 2B: IF MID-STAGE/MATURE — DEEP ANALYSIS

**Analyze and report on:**

### Architecture & Structure
- **Monorepo or polyrepo?** (Turborepo, Nx, pnpm workspaces, etc.)
- **Layer separation?** (clean architecture, feature folders, MVC, domain-driven)
- **State management?** (Zustand, Redux, Jotai, React Query, signals, etc.)
- **API layer?** (REST, GraphQL, tRPC, gRPC, Server Actions)
- **Component patterns?** (compound, render props, HOC, hooks-first)

### Existing AI Configuration (Check for)
- `.github/copilot/` or `.copilot/` — Custom instructions, prompts
- `.cursor/` or `.cursorrules` — Cursor rules
- `.claudecode/` or `CLAUDE.md` — Claude Code config
- `.devin/` — Devin configuration
- `.opencode/` — Opencode skills, agents
- `.windsurf/` — Windsurf cascade configs
- `AGENTS.md` / `AGENTS.md` — General agent instructions
- `.vscode/` — VS Code settings, extensions
- `.continue/` — Continue.dev config

### Current Pain Points (Infer from codebase)
- [ ] Repetitive boilerplate (API routes, components, tests)
- [ ] Inconsistent patterns across modules
- [ ] Missing tests / low coverage
- [ ] TypeScript `any` usage / weak typing
- [ ] Large PRs / slow reviews
- [ ] Manual deployment steps
- [ ] Documentation drift
- [ ] Performance issues (bundle size, queries, renders)
- [ ] Security gaps (auth, validation, secrets)

---

## ⚙️ STEP 3: UNIVERSAL CONFIGURATION GENERATION

Based on Steps 1-2, **generate the following files** in the project root. Each tool reads what it understands; ignore unknown files.

### 3.1 — `AGENTS.md` (Universal Agent Instructions)
```markdown
# AI Agent Instructions for [PROJECT_NAME]

## Project Context
- **Type:** [web app / API / library / CLI / etc.]
- **Stack:** [language, framework, key libraries]
- **Architecture:** [clean / feature-based / modular monolith / etc.]
- **Team:** [solo / small / large] — [workflow style]

## Universal Agent Roles
Define these once; each tool maps to its native equivalent:

| Role | Purpose | When to Invoke |
|------|---------|----------------|
| `architect` | High-level design, ADRs, tech decisions | New features, refactors, tech debt |
| `implementer` | Write production code, follow patterns | Feature work, bug fixes |
| `reviewer` | Code review, security, performance | Every PR, pre-commit |
| `tester` | Generate tests, improve coverage | New code, bug reproduction |
| `documenter` | Update docs, README, API specs | After changes, releases |
| `devops` | CI/CD, infra, deploy, secrets | Pipeline changes, deployments |

## Credit/Token Optimization Rules
- **Batch related tasks** — Single agent call for related files
- **Reuse context** — Pass file refs, not full content
- **Prefer skills over raw prompts** — Skills are cached/optimized
- **Limit output** — Request diffs, not full files
- **Use structured output** — JSON/Markdown for parsing
- **Cache decisions** — Store ADRs in `docs/adr/`

## Project-Specific Conventions
[Auto-generated from analysis — e.g., naming, patterns, forbidden patterns]
```

### 3.2 — `.github/copilot/instructions.md` (GitHub Copilot)
```markdown
# GitHub Copilot Custom Instructions

## Project Overview
[One-paragraph summary from analysis]

## Coding Standards
- Language: [TypeScript/Python/Go/Rust...]
- Framework: [Next.js/Hono/FastAPI/...]
- Style: [functional / OOP / hook-based / etc.]
- TypeScript: strict mode, no `any`, explicit returns
- Imports: absolute (`@/`), grouped (external → internal → relative)
- Naming: PascalCase types, camelCase vars, UPPER_SNAKE constants

## Preferred Patterns
[Extracted from codebase — e.g.]
- API: Hono + Zod validation, return typed responses
- State: Zustand stores in `stores/`, selectors outside components
- Forms: React Hook Form + Zod resolver
- Errors: Result<T, E> types, no throwing in business logic
- Tests: Vitest + Testing Library, describe/it, AAA pattern

## Forbidden Patterns
- ❌ `any` type (use `unknown` or generics)
- ❌ Direct DOM manipulation in React
- ❌ Business logic in components
- ❌ Console.log in production code
- ❌ Inline styles (use Tailwind/CSS modules)

## Context References
- Architecture: `AGENTS.md`
- ADRs: `docs/adr/`
- Component library: `src/components/ui/`
- Hooks: `src/hooks/`
- Utils: `src/lib/`

## Credit Optimization
- Use `@workspace` for cross-file context
- Reference files by path, not content
- Ask for diffs, not rewrites
- Enable "reuse context" in settings
```

### 3.3 — `.cursorrules` (Cursor)
```markdown
# Cursor Rules for [PROJECT_NAME]

## Project Rules
- Follow `AGENTS.md` agent roles and conventions
- Use TypeScript strict mode; no `any`
- Prefer server components (RSC) in Next.js
- Colocate tests with source (`*.test.ts` next to `*.ts`)
- Use path aliases: `@/` = `src/`

## Code Generation Rules
- Generate minimal, focused diffs
- Include only changed lines + 3 context lines
- Use existing patterns from codebase
- Add JSDoc for exported functions/types
- Import types with `import type`

## Chat Behavior
- Default to `architect` role for design questions
- Default to `implementer` for code tasks
- Ask clarifying questions before large changes
- Show file tree before multi-file edits

## Tab Completion
- Accept suggestions matching project patterns
- Reject suggestions using forbidden patterns
- Learn from accepted/rejected completions
```

### 3.4 — `CLAUDE.md` (Claude Code)
```markdown
# CLAUDE.md — Project Instructions for Claude Code

## Project Summary
[2-3 sentences from analysis]

## Development Workflow
1. Read `AGENTS.md` for agent roles and conventions
2. Check `docs/adr/` for architectural decisions
3. Follow `.cursorrules` / `.github/copilot/instructions.md` patterns

## Tool Usage
- **Read** — Use for understanding before writing
- **Write** — New files only
- **Edit** — Surgical changes (prefer over MultiEdit)
- **MultiEdit** — Only for same-pattern changes across files
- **Glob/Grep** — Find patterns, don't assume
- **Bash** — Run tests, lint, build; capture output
- **TodoWrite** — Track multi-step tasks

## Credit Optimization
- **Batch reads** — Multiple files in one call
- **Output diffs** — Not full files
- **Reference by path** — `@src/components/Button.tsx`
- **Use skills** — `skill:typescript`, `skill:react`, `skill:testing`
- **Compact context** — Summarize, don't dump

## Project-Specific Skills to Use
- `skill:typescript` — Type-safe patterns
- `skill:react` — Component patterns, hooks
- `skill:testing` — Vitest/Testing Library
- `skill:hono` / `skill:nextjs` / etc. — Framework-specific
- `skill:opentui` — If building CLI/TUI
```

### 3.5 — `.opencode/` (Opencode — Skills, Agents, Config)

#### `.opencode/skill/[project-name].toml`
```toml
name = "[project-name]"
version = "1.0.0"
description = "Project-specific skill for [PROJECT_NAME]"

[skill]
# Auto-loads when project detected
auto_load = true
# Extends base skills
extends = ["typescript", "react", "testing", "hono"]  # adjust per stack

[skill.tools]
read = true
write = true
edit = true
bash = true
grep = true
glob = true

[skill.context]
# Files always included in context
always_include = [
  "AGENTS.md",
  "CLAUDE.md",
  ".cursorrules",
  "package.json",
  "tsconfig.json",
  "src/**/*.test.ts",
]

[skill.preferences]
# Credit optimization
output_format = "diff"
max_output_lines = 100
batch_operations = true
reuse_context = true
```

#### `.opencode/agent/architect.toml`
```toml
name = "architect"
description = "High-level design, ADRs, tech decisions"
model = "preferred"  # Uses user's default
temperature = 0.3

[agent.tools]
read = true
write = true
glob = true
grep = true
bash = false

[agent.prompt]
system = """
You are the Architect for [PROJECT_NAME]. 
Follow AGENTS.md conventions.
Output: Markdown with clear decisions, trade-offs, file references.
Never write implementation code — produce specs, ADRs, diagrams.
"""
```

#### `.opencode/agent/implementer.toml`
```toml
name = "implementer"
description = "Write production code following project patterns"
model = "preferred"
temperature = 0.2

[agent.tools]
read = true
write = true
edit = true
bash = true

[agent.prompt]
system = """
You are the Implementer for [PROJECT_NAME].
Rules: AGENTS.md + .cursorrules + CLAUDE.md
Output: Diffs only. Use existing patterns. TypeScript strict.
Ask for clarification if requirements ambiguous.
"""
```

#### `.opencode/agent/reviewer.toml`
```toml
name = "reviewer"
description = "Code review: security, performance, maintainability"
model = "preferred"
temperature = 0.1

[agent.tools]
read = true
grep = true
glob = true

[agent.prompt]
system = """
You are the Reviewer for [PROJECT_NAME].
Check: security, types, patterns, tests, performance.
Output: Structured review with severity (blocker/major/minor/nit).
Reference line numbers. Suggest fixes as diffs.
"""
```

#### `.opencode/agent/tester.toml`
```toml
name = "tester"
description = "Generate tests, improve coverage"
model = "preferred"
temperature = 0.2

[agent.tools]
read = true
write = true
edit = true
bash = true

[agent.prompt]
system = """
You are the Tester for [PROJECT_NAME].
Framework: Vitest + Testing Library
Patterns: AAA, describe/it, colocation
Output: Test files only. Mock external deps.
Target: >80% coverage on new code.
"""
```

### 3.6 — `.windsurf/cascade.yaml` (Windsurf)
```yaml
project:
  name: "[PROJECT_NAME]"
  type: "web"  # web, api, cli, library
  
context:
  include:
    - "AGENTS.md"
    - "CLAUDE.md"
    - "docs/adr/**"
    - "src/**/*.ts"
    - "src/**/*.tsx"
  exclude:
    - "node_modules/**"
    - "dist/**"
    - ".next/**"
    - "coverage/**"

rules:
  - "Follow AGENTS.md agent roles"
  - "TypeScript strict, no any"
  - "Output diffs, not full files"
  - "Use existing component/hook patterns"
  - "Colocate tests"

cascade:
  auto_index: true
  max_context_files: 20
  prefer_skills: true
```

### 3.7 — `.continue/config.json` (Continue.dev)
```json
{
  "models": [],
  "tabAutocompleteModel": {},
  "contextProviders": [
    {"name": "file", "params": {}},
    {"name": "folder", "params": {}},
    {"name": "codebase", "params": {}}
  ],
  "slashCommands": [
    {"name": "architect", "description": "High-level design", "prompt": "Act as architect per AGENTS.md..."},
    {"name": "implement", "description": "Write code", "prompt": "Act as implementer per AGENTS.md..."},
    {"name": "review", "description": "Code review", "prompt": "Act as reviewer per AGENTS.md..."},
    {"name": "test", "description": "Generate tests", "prompt": "Act as tester per AGENTS.md..."}
  ],
  "customCommands": [
    {"name": "adr", "prompt": "Create ADR in docs/adr/..."}
  ]
}
```

### 3.8 — `.vscode/settings.json` (VS Code / Copilot / Cursor shared)
```json
{
  "github.copilot.enable": {
    "*": true,
    "yaml": true,
    "markdown": true
  },
  "github.copilot.chat.codeGeneration.useInstructionFiles": true,
  "github.copilot.chat.reviewSelection.instructions": [
    ".github/copilot/instructions.md"
  ],
  "editor.inlineSuggest.enabled": true,
  "editor.tabCompletion": "on",
  "typescript.preferences.importModuleSpecifier": "non-relative",
  "typescript.preferences.organizeImports": true,
  "editor.codeActionsOnSave": {
    "source.organizeImports": "explicit",
    "source.fixAll.eslint": "explicit"
  },
  "files.watcherExclude": {
    "**/node_modules/**": true,
    "**/dist/**": true,
    "**/.next/**": true
  }
}
```

### 3.9 — `package.json` Scripts (Add/Update)
```json
{
  "scripts": {
    "ai:setup": "echo 'Run this prompt in your AI tool to configure'",
    "ai:context": "cat AGENTS.md CLAUDE.md .cursorrules",
    "ai:skills": "opencode skill install ./opencode/skill/[project-name].toml",
    "lint": "eslint src --ext .ts,.tsx",
    "typecheck": "tsc --noEmit",
    "test": "vitest run",
    "test:watch": "vitest",
    "test:coverage": "vitest run --coverage",
    "format": "prettier --write \"src/**/*.{ts,tsx,json,md}\"",
    "check": "npm run lint && npm run typecheck && npm run test"
  }
}
```

---

## 💰 STEP 4: CREDIT/TOKEN OPTIMIZATION STRATEGY

### Universal Principles (Apply to ALL Tools)

| Strategy | How | Savings |
|----------|-----|---------|
| **Skill/agent reuse** | Define once, invoke by name | 60-80% vs raw prompts |
| **Context references** | `@file.ts` not file content | 90% token reduction |
| **Diff output** | Request unified diffs | 70-90% output reduction |
| **Batch operations** | Multi-file in one call | 50% call overhead |
| **Structured output** | JSON/Markdown for parsing | Avoids re-reading |
| **Cached decisions** | ADRs in `docs/adr/` | Prevents re-debate |
| **Incremental work** | Small focused tasks | Better context fit |

### Tool-Specific Optimizations

| Tool | Key Settings |
|------|--------------|
| **Copilot** | Enable "reuse context", use `@workspace`, custom instructions file |
| **Cursor** | `.cursorrules`, enable "shadow workspace", use `@codebase` |
| **Claude Code** | Skills (`skill:typescript`), compact output, reference by path |
| **Devin** | Define `DEVIN.md` with phases, use snapshots, minimize ACU tasks |
| **Opencode** | Skills + agents, `auto_load`, `output_format = "diff"` |
| **Windsurf** | Cascade config, `prefer_skills: true`, `max_context_files` |
| **Continue** | Slash commands for agents, codebase context provider |
| **Codex** | `AGENTS.md` + `CODEX.md`, batch prompts, structured output |

---

## 📦 STEP 5: DELIVERABLES CHECKLIST

After running this prompt, **verify these exist**:

- [ ] `AGENTS.md` — Universal agent roles & conventions
- [ ] `.github/copilot/instructions.md` — Copilot config
- [ ] `.cursorrules` — Cursor config
- [ ] `CLAUDE.md` — Claude Code config
- [ ] `.opencode/skill/[project-name].toml` — Opencode skill
- [ ] `.opencode/agent/*.toml` — 4+ agents (architect, implementer, reviewer, tester)
- [ ] `.windsurf/cascade.yaml` — Windsurf config
- [ ] `.continue/config.json` — Continue.dev config
- [ ] `.vscode/settings.json` — Shared VS Code settings
- [ ] `package.json` scripts — `ai:setup`, `ai:context`, `check`
- [ ] `docs/adr/001-project-setup.md` — First ADR documenting this setup

---

## 🚀 STEP 6: NEXT ACTIONS

**For the user:**
1. **Commit these files** — They're tool-agnostic configuration
2. **Install Opencode skill** — `npm run ai:skills` (if using Opencode)
3. **Restart AI tools** — They'll auto-detect configs
4. **Test each agent** — Try `@architect design auth flow`, `@implementer add login page`
5. **Iterate** — Update `AGENTS.md` as patterns evolve

**For the AI (you):**
- If **NEW project**: Wait for user answers, then generate all files
- If **EXISTING project**: Analyze, report findings, then generate/merge files
- **Always** output the file contents so user can copy-paste

---

## 🎯 EXECUTION INSTRUCTIONS FOR THE AI

**When user pastes this prompt, you must:**

1. **Run Step 1 detection** (run commands, examine workspace)
2. **Report classification** (NEW/EARLY/MID/MATURE + key findings)
3. **If NEW/EARLY**: Ask Step 2A questions, wait for answers
4. **If MID/MATURE**: Perform Step 2B deep analysis, report findings
5. **Generate ALL files in Step 3** (output full content for each)
6. **Summarize Step 4 optimizations** applicable to their tools
7. **Confirm Step 5 checklist** — what was created/updated
8. **Provide Step 6 next actions** tailored to their setup

**Output format:** 
- Start with classification report
- Then Q&A (if needed)
- Then each file as a separate code block with path
- End with optimization summary & next steps

---

## 📌 MAJOR AI TOOLS COVERED (2024-2025)

| Tool | Config File(s) | Agent/Skill System |
|------|----------------|-------------------|
| **GitHub Copilot** | `.github/copilot/instructions.md` | Custom instructions, chat participants |
| **Cursor** | `.cursorrules`, `.cursor/` | Rules, notepads, @codebase |
| **Claude Code** | `CLAUDE.md`, `.claude/` | Skills, agents, slash commands |
| **Devin** | `DEVIN.md`, `.devin/` | Playbooks, snapshots, ACU optimization |
| **Opencode** | `.opencode/skill/`, `.opencode/agent/` | Skills, agents, tools, permissions |
| **Windsurf** | `.windsurf/cascade.yaml` | Cascade, flows, skills |
| **Continue.dev** | `.continue/config.json` | Slash commands, context providers |
| **Codex (OpenAI)** | `CODEX.md`, `AGENTS.md` | Instructions, structured output |
| **VS Code (general)** | `.vscode/settings.json` | Shared across Copilot/Cursor/Continue |
| **JetBrains AI** | `.ai/` (emerging) | Context files, custom prompts |
| **Sourcegraph Cody** | `.cody/` | Context, prompts, recipes |
| **Tabnine** | `tabnine.yaml` | Custom models, context |

**Add more as they emerge** — the `AGENTS.md` + tool-specific files pattern scales.

---

## 🔧 CUSTOMIZATION NOTES

- **Remove unused tool configs** — Keep only what you use
- **Adjust agent count** — Solo devs may only need `implementer` + `reviewer`
- **Stack-specific skills** — Add `skill:nextjs`, `skill:django`, `skill:rust`, etc.
- **Monorepo** — Put `AGENTS.md` at root, tool configs in each app/package
- **Team sync** — Commit to repo; new members get full setup on clone

---

**That's it. Paste this prompt into any AI tool and it will configure your entire AI-assisted development environment optimally.** 🚀