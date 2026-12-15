#!/usr/bin/env node
/**
 * Multi-Tool Search Provider Setup — standalone, cross-platform
 * -------------------------------------------------------------
 * Configures the four web-search MCP servers (Exa, TinyFish, Tavily, Parallel)
 * in any combination of popular AI coding tools. No chezmoi, no repo template,
 * no dependency on this dotfiles repo. Works on Windows / Linux / macOS / Termux.
 *
 * Supported tools:
 *   opencode        ~/.config/opencode/opencode.json          mcp.servers
 *   claude-code     ~/.claude.json                            mcpServers
 *   claude-desktop  <config>/Claude/claude_desktop_config.json
 *   cursor          ~/.cursor/mcp.json                        mcpServers
 *   copilot-cli     ~/.copilot/mcp-config.json                mcpServers
 *   copilot-vscode  <user data>/Code/User/mcp.json            servers
 *   codex           ~/.codex/config.toml                      [mcp_servers.<id>]
 *   kiro-cli        ~/.kiro/settings/mcp.json                 mcpServers
 *   antigravity     ~/.gemini/config/mcp_config.json          mcpServers
 *   gemini-cli      ~/.gemini/settings.json                   mcpServers
 *   windsurf        ~/.codeium/windsurf/mcp_config.json       mcpServers
 *   cline           ~/.cline/data/settings/cline_mcp_settings.json
 *
 * Flow:
 *   1. Multiselect which AI tools to configure
 *   2. Multiselect which search providers to configure
 *   3. For each provider, optionally supply an API key by pasting inline,
 *      reading a file, an environment variable, a password-manager CLI,
 *      keeping the existing entry, or going keyless (OAuth / free tier)
 *   4. Back up every touched config, merge only the four server entries,
 *      write manifest references where supported and literal keys elsewhere,
 *      then verify
 *
 * Run through the launchers (they install Node.js 16+ if missing):
 *   ./scripts/setup-search-configs.sh           # Linux / macOS / Termux
 *   .\scripts\setup-search-configs.ps1          # Windows PowerShell
 *   scripts\setup-search-configs.bat            # Windows double-click
 * Or directly: node scripts/setup-search-configs.js [options]
 *
 * Options:
 *   -h, --help               Show this help
 *   --list-tools             List supported tools and their config paths
 *   --tools a,b,c            Tools to configure (ids from --list-tools)
 *   --only a,b,c             Providers: exa,tinyfish,tavily,parallel
 *   --source p=mode[:arg]    Key source (repeatable):
 *                              inline:<key> | file:<path> | env:<VAR> |
 *                              pw:<ref> | none | keep
 *   --key-dir <path>         Central secret store (default ~/.config/ai-search-setup/secrets)
 *   --tool-config t=<path>   Override a tool's config file path (repeatable)
 *   --no-backup              Do not back up existing configs
 *   --persist-env            Persist env: values into your shell profile / user env
 *   -y, --yes                Non-interactive: select all tools/providers, no prompts
 */

'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const readline = require('readline');
const { spawnSync } = require('child_process');

// ---------------------------------------------------------------------------
// Search providers
// ---------------------------------------------------------------------------
const PROVIDERS = [
  {
    id: 'exa',
    name: 'Exa',
    url: 'https://mcp.exa.ai/mcp',
    header: 'x-api-key',
    secretName: 'exa-api-key',
    envVar: 'EXA_API_KEY',
    noKeyHint: 'Keyless free tier works; use OAuth with `/mcp` / `opencode mcp auth exa` if needed.',
  },
  {
    id: 'tinyfish',
    name: 'TinyFish',
    url: 'https://agent.tinyfish.ai/mcp',
    header: 'X-API-Key',
    secretName: 'tinyfish-api-key',
    envVar: 'TINYFISH_API_KEY',
    noKeyHint: 'If keyless auth fails, authenticate the server in your tool.',
  },
  {
    id: 'tavily',
    name: 'Tavily',
    url: 'https://mcp.tavily.com/mcp/',
    header: 'Authorization',
    prefix: 'Bearer ',
    secretName: 'tavily-api-key',
    envVar: 'TAVILY_API_KEY',
    bearer: true,
    noKeyHint: 'Tavily supports OAuth — sign in through your tool (/mcps in OpenCode).',
  },
  {
    id: 'parallel',
    name: 'Parallel',
    url: 'https://mcp.parallel.ai/mcp',
    header: 'Authorization',
    prefix: 'Bearer ',
    secretName: 'parallel-api-key',
    envVar: 'PARALLEL_API_KEY',
    bearer: true,
    noKeyHint: 'Keyless free tier works; a key raises limits and unlocks research tools.',
  },
];
const PROVIDER_IDS = PROVIDERS.map((p) => p.id);
const PROVIDER_BY_ID = Object.fromEntries(PROVIDERS.map((p) => [p.id, p]));

// ---------------------------------------------------------------------------
// AI tools and their config formats
// ---------------------------------------------------------------------------
const HOME = os.homedir();
const XDG = process.env.XDG_CONFIG_HOME || path.join(HOME, '.config');
const APPDATA = process.env.APPDATA || path.join(HOME, 'AppData', 'Roaming');
const LOCALAPPDATA = process.env.LOCALAPPDATA || path.join(HOME, 'AppData', 'Local');

function firstExisting(paths, fallbackIndex = paths.length - 1) {
  for (const p of paths) if (p && fs.existsSync(p)) return p;
  return paths[fallbackIndex];
}

const TOOLS = [
  {
    id: 'opencode',
    name: 'OpenCode',
    file: () => path.join(XDG, 'opencode', 'opencode.json'),
    format: 'json',
    root: ['mcp', 'servers'],
    urlField: 'url',
    typeValue: 'remote',
    envSyntax: (v) => `{env:${v}}`,
    supportsFileRef: true,
  },
  {
    id: 'claude-code',
    name: 'Claude Code',
    file: () => path.join(HOME, '.claude.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'url',
    typeValue: 'http',
    envSyntax: (v) => `\${${v}}`,
  },
  {
    id: 'claude-desktop',
    name: 'Claude Desktop',
    file: () =>
      process.platform === 'win32'
        ? path.join(APPDATA, 'Claude', 'claude_desktop_config.json')
        : process.platform === 'darwin'
          ? path.join(HOME, 'Library', 'Application Support', 'Claude', 'claude_desktop_config.json')
          : path.join(XDG, 'Claude', 'claude_desktop_config.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'url',
    typeValue: 'http',
  },
  {
    id: 'cursor',
    name: 'Cursor',
    file: () => path.join(HOME, '.cursor', 'mcp.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'url',
    envSyntax: (v) => `\${env:${v}}`,
  },
  {
    id: 'copilot-cli',
    name: 'GitHub Copilot CLI',
    file: () => path.join(process.env.COPILOT_HOME || path.join(HOME, '.copilot'), 'mcp-config.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'url',
    typeValue: 'http',
    envSyntax: (v) => `\${${v}}`,
  },
  {
    id: 'copilot-vscode',
    name: 'GitHub Copilot (VS Code)',
    file: () =>
      process.platform === 'win32'
        ? firstExisting([path.join(APPDATA, 'Code', 'User', 'mcp.json'), path.join(LOCALAPPDATA, 'Programs', 'Microsoft VS Code', 'data', 'User', 'mcp.json')])
        : process.platform === 'darwin'
          ? path.join(HOME, 'Library', 'Application Support', 'Code', 'User', 'mcp.json')
          : path.join(XDG, 'Code', 'User', 'mcp.json'),
    format: 'json',
    root: ['servers'],
    urlField: 'url',
    typeValue: 'http',
    envSyntax: (v) => `\${${v}}`,
  },
  {
    id: 'codex',
    name: 'OpenAI Codex / ChatGPT',
    file: () => path.join(HOME, '.codex', 'config.toml'),
    format: 'toml',
  },
  {
    id: 'kiro-cli',
    name: 'Kiro CLI / IDE',
    file: () => path.join(HOME, '.kiro', 'settings', 'mcp.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'url',
    typeValue: 'http',
    envSyntax: (v) => `\${${v}}`,
  },
  {
    id: 'antigravity',
    name: 'Google Antigravity',
    file: () =>
      firstExisting(
        [path.join(HOME, '.gemini', 'config', 'mcp_config.json'), path.join(HOME, '.gemini', 'antigravity', 'mcp_config.json')],
        0
      ),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'serverUrl',
    envSyntax: (v) => `\${env:${v}}`,
  },
  {
    id: 'gemini-cli',
    name: 'Gemini CLI',
    file: () => path.join(HOME, '.gemini', 'settings.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'httpUrl',
  },
  {
    id: 'windsurf',
    name: 'Windsurf (Cascade)',
    file: () => path.join(HOME, '.codeium', 'windsurf', 'mcp_config.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'serverUrl',
    envSyntax: (v) => `\${env:${v}}`,
  },
  {
    id: 'cline',
    name: 'Cline',
    file: () => process.env.CLINE_MCP_SETTINGS_PATH || path.join(HOME, '.cline', 'data', 'settings', 'cline_mcp_settings.json'),
    format: 'json',
    root: ['mcpServers'],
    urlField: 'url',
    typeValue: 'streamableHttp',
  },
];
const TOOL_BY_ID = Object.fromEntries(TOOLS.map((t) => [t.id, t]));
const TOOL_IDS = TOOLS.map((t) => t.id);

// ---------------------------------------------------------------------------
// Output helpers
// ---------------------------------------------------------------------------
const COLOR = process.stdout.isTTY && !process.env.NO_COLOR;
const C = {
  red: COLOR ? '\x1b[31m' : '',
  green: COLOR ? '\x1b[32m' : '',
  yellow: COLOR ? '\x1b[33m' : '',
  cyan: COLOR ? '\x1b[36m' : '',
  gray: COLOR ? '\x1b[90m' : '',
  reset: COLOR ? '\x1b[0m' : '',
};
const log = {
  header: (t) => console.log(`\n${C.cyan}=== ${t} ===${C.reset}`),
  step: (t) => console.log(`\n${C.cyan}> ${t}${C.reset}`),
  success: (t) => console.log(`${C.green}+ ${t}${C.reset}`),
  warn: (t) => console.log(`${C.yellow}! ${t}${C.reset}`),
  error: (t) => console.log(`${C.red}x ${t}${C.reset}`),
  info: (t) => console.log(`${C.gray}${t}${C.reset}`),
};
function fail(msg) {
  log.error(msg);
  process.exitCode = 1;
}

// ---------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------
function parseArgs(argv) {
  const o = {
    help: false,
    listTools: false,
    tools: null,
    only: null,
    sources: {},
    keyDir: path.join(XDG, 'ai-search-setup', 'secrets'),
    toolConfig: {},
    noBackup: false,
    persistEnv: false,
    yes: false,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    switch (a) {
      case '-h':
      case '--help':
        o.help = true;
        break;
      case '--list-tools':
        o.listTools = true;
        break;
      case '--tools':
        o.tools = (argv[++i] || '').split(',').map((s) => s.trim().toLowerCase()).filter(Boolean);
        break;
      case '--only':
        o.only = (argv[++i] || '').split(',').map((s) => s.trim().toLowerCase()).filter(Boolean);
        break;
      case '--source': {
        const spec = argv[++i] || '';
        const m = spec.match(/^([a-z]+)=([a-z]+)(?::([\s\S]*))?$/i);
        if (!m) {
          log.warn(`Ignoring invalid --source: ${spec}`);
          break;
        }
        o.sources[m[1].toLowerCase()] = { mode: m[2].toLowerCase(), arg: m[3] || '' };
        break;
      }
      case '--key-dir':
        o.keyDir = path.resolve(expandHome(argv[++i] || o.keyDir));
        break;
      case '--tool-config': {
        const spec = argv[++i] || '';
        const m = spec.match(/^([a-z-]+)=(.*)$/i);
        if (m) o.toolConfig[m[1].toLowerCase()] = path.resolve(expandHome(m[2]));
        else log.warn(`Ignoring invalid --tool-config: ${spec}`);
        break;
      }
      case '--no-backup':
        o.noBackup = true;
        break;
      case '--persist-env':
        o.persistEnv = true;
        break;
      case '-y':
      case '--yes':
        o.yes = true;
        break;
      default:
        log.warn(`Unknown argument: ${a} (ignored)`);
    }
  }
  return o;
}

function usage() {
  console.log(`Multi-Tool Search Provider Setup

Usage:
  node setup-search-configs.js [options]

Options:
  -h, --help               Show this help
  --list-tools             List supported tools and config file paths
  --tools a,b,c            Tools to configure (ids from --list-tools)
  --only a,b,c             Providers: exa,tinyfish,tavily,parallel
  --source p=mode[:arg]    Key source (repeatable):
                             inline:<key> | file:<path> | env:<VAR> |
                             pw:<ref> | none | keep
  --key-dir <path>         Central secret store (default ${path.join(XDG, 'ai-search-setup', 'secrets')})
  --tool-config t=<path>   Override a tool config path (repeatable)
  --no-backup              Skip backups
  --persist-env            Persist env: values into your shell profile / user env
  -y, --yes                Select all tools & providers, no prompts

Interactive selection reads from the terminal even when launched through a pipe
(curl ... | bash / irm ... | iex). At least one option must be selected in both
multiselect steps before the flow continues.

Examples:
  # Fully interactive
  node setup-search-configs.js

  # Configure OpenCode + Claude Code + Cursor non-interactively
  node setup-search-configs.js --tools opencode,claude-code,cursor \\
    --only exa,tavily --source exa=env:EXA_API_KEY --source tavily=none --yes

  # One key from a file, another from the environment, persisted
  node setup-search-configs.js --tools codex,kiro-cli --only exa,tinyfish \\
    --source exa=file:~/keys/exa.key --source tinyfish=env:TINYFISH_API_KEY --persist-env --yes`);
}

function listTools() {
  console.log('Supported tools (use these ids with --tools):\n');
  for (const t of TOOLS) console.log(`  ${t.id.padEnd(16)} ${t.name.padEnd(26)} ${t.file()}`);
}

// ---------------------------------------------------------------------------
// Generic helpers
// ---------------------------------------------------------------------------
function expandHome(p) {
  if (!p) return p;
  if (p === '~') return HOME;
  if (p.startsWith('~/') || p.startsWith('~\\')) return path.join(HOME, p.slice(2));
  return p;
}

function parseJsonc(text) {
  text = text.replace(/^\uFEFF/, '');
  try {
    return JSON.parse(text);
  } catch (_) {
    let out = '';
    let inStr = false;
    let quote = '';
    let i = 0;
    while (i < text.length) {
      const ch = text[i];
      const next = text[i + 1];
      if (inStr) {
        out += ch;
        if (ch === '\\') {
          out += next || '';
          i += 2;
          continue;
        }
        if (ch === quote) inStr = false;
        i++;
        continue;
      }
      if (ch === '"' || ch === "'") {
        inStr = true;
        quote = ch;
        out += ch;
        i++;
        continue;
      }
      if (ch === '/' && next === '/') {
        while (i < text.length && text[i] !== '\n') i++;
        continue;
      }
      if (ch === '/' && next === '*') {
        i += 2;
        while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) i++;
        i += 2;
        continue;
      }
      out += ch;
      i++;
    }
    return JSON.parse(out.replace(/,\s*([}\]])/g, '$1'));
  }
}

function writeJson(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(data, null, 2) + '\n', 'utf8');
  restrict(file);
}

function restrict(file) {
  if (process.platform === 'win32') return;
  try {
    fs.chmodSync(file, 0o600);
  } catch (_) {}
}

function setPath(obj, keys, value) {
  let cur = obj;
  for (let i = 0; i < keys.length - 1; i++) {
    if (!cur[keys[i]] || typeof cur[keys[i]] !== 'object') cur[keys[i]] = {};
    cur = cur[keys[i]];
  }
  cur[keys[keys.length - 1]] = value;
}

function getPath(obj, keys) {
  let cur = obj;
  for (const k of keys) {
    if (!cur || typeof cur !== 'object') return undefined;
    cur = cur[k];
  }
  return cur;
}

// ---------------------------------------------------------------------------
// Interactive prompts
// Under `curl ... | bash` / `irm ... | iex`, stdin is the piped script, not the
// terminal. Always read answers from a real TTY (/dev/tty on Unix) when one is
// available so interactive selection works in piped launches too.
// ---------------------------------------------------------------------------
const tty = require('tty');

function openInput() {
  if (process.stdin.isTTY) return { stream: process.stdin, owned: false };
  if (process.platform !== 'win32') {
    try {
      const fd = fs.openSync('/dev/tty', 'r');
      const stream = new tty.ReadStream(fd);
      stream.isTTY = true;
      return { stream, owned: true, fd };
    } catch (_) {
      /* no controlling terminal - fall through */
    }
  }
  return { stream: process.stdin, owned: false };
}

function closeInput(io) {
  if (!io.owned) return;
  try {
    io.stream.pause();
  } catch (_) {}
  try {
    fs.closeSync(io.fd);
  } catch (_) {}
}

function supportsRaw(io) {
  return !!(io.stream.isTTY && typeof io.stream.setRawMode === 'function');
}

function askOn(io, question) {
  return new Promise((resolve) => {
    let done = false;
    const rl = readline.createInterface({ input: io.stream, output: process.stdout });
    const finish = (value) => {
      if (done) return;
      done = true;
      rl.close();
      resolve(value);
    };
    rl.question(question, (answer) => finish(String(answer).trim()));
    rl.on('close', () => finish(''));
  });
}

async function ask(question) {
  const io = openInput();
  try {
    return await askOn(io, question);
  } finally {
    closeInput(io);
  }
}

async function askHidden(question) {
  const io = openInput();
  if (!supportsRaw(io)) {
    closeInput(io);
    log.warn('No interactive TTY available - the key will be echoed on screen.');
    return ask(question);
  }
  try {
    return await new Promise((resolve) => {
      const out = process.stdout;
      const stream = io.stream;
      let value = '';
      out.write(question);
      readline.emitKeypressEvents(stream);
      stream.resume();
      stream.setRawMode(true);
      const finish = () => {
        try {
          stream.setRawMode(false);
        } catch (_) {}
        stream.pause();
        stream.removeListener('keypress', onKey);
        out.write('\n');
        resolve(value.trim());
      };
      const onKey = (str, key) => {
        if (key && key.ctrl && key.name === 'c') return finish();
        if (key && (key.name === 'return' || key.name === 'enter')) return finish();
        if (key && key.name === 'backspace') {
          value = value.slice(0, -1);
          return;
        }
        if (key && key.ctrl) return;
        if (typeof str === 'string' && str.length > 0) value += str;
      };
      stream.on('keypress', onKey);
    });
  } finally {
    closeInput(io);
  }
}

function rawMultiSelect(io, title, items, preselected) {
  return new Promise((resolve) => {
    const stream = io.stream;
    const out = process.stdout;
    const checked = new Set(preselected);
    let idx = 0;
    let hint = '';
    const lineCount = items.length + 2;
    out.write('\x1b[?25l');
    const render = (first) => {
      if (!first) out.write(`\x1b[${lineCount}A`);
      out.write(`\r\x1b[2K${title}\r\n`);
      items.forEach((it, i) => {
        const mark = checked.has(it.id) ? `${C.green}[x]${C.reset}` : '[ ]';
        const pointer = i === idx ? `${C.cyan}>${C.reset}` : ' ';
        out.write(`\r\x1b[2K  ${pointer} ${mark} ${it.name}  ${C.gray}${it.id}${C.reset}\r\n`);
      });
      out.write(
        `\r\x1b[2K  ${hint || `${C.gray}up/down move · space toggle · a all · enter confirm · esc cancel${C.reset}`}\r\n`
      );
    };
    render(true);
    readline.emitKeypressEvents(stream);
    stream.resume();
    stream.setRawMode(true);
    const finish = (result) => {
      try {
        stream.setRawMode(false);
      } catch (_) {}
      stream.pause();
      stream.removeListener('keypress', onKey);
      out.write('\x1b[?25h\n');
      resolve(result);
    };
    const onKey = (str, key) => {
      if (key && key.ctrl && key.name === 'c') return finish(null);
      if (key && key.name === 'escape') return finish(null);
      if ((key && key.name === 'up') || str === 'k') {
        idx = (idx - 1 + items.length) % items.length;
        return render(false);
      }
      if ((key && key.name === 'down') || str === 'j') {
        idx = (idx + 1) % items.length;
        return render(false);
      }
      if (str === ' ') {
        if (checked.has(items[idx].id)) checked.delete(items[idx].id);
        else checked.add(items[idx].id);
        hint = '';
        return render(false);
      }
      if (str === 'a' || str === 'A') {
        if (checked.size === items.length) checked.clear();
        else items.forEach((it) => checked.add(it.id));
        hint = '';
        return render(false);
      }
      if (key && (key.name === 'return' || key.name === 'enter')) {
        if (!checked.size) {
          hint = `${C.yellow}Select at least one option (space to toggle).${C.reset}`;
          return render(false);
        }
        return finish(items.filter((it) => checked.has(it.id)).map((it) => it.id));
      }
    };
    stream.on('keypress', onKey);
  });
}

async function numberedMultiSelect(io, title, items, preselected) {
  if (!io.stream.isTTY && io.stream === process.stdin) {
    throw new Error('No interactive terminal available. Re-run interactively or pass --tools and --only.');
  }
  console.log(title);
  items.forEach((it, i) => console.log(`  ${i + 1}) ${it.name}  ${C.gray}${it.id}${C.reset}`));
  for (let attempt = 0; attempt < 5; attempt++) {
    const answer = await askOn(io, 'Enter numbers separated by commas (at least one, e.g. 1,3): ');
    if (answer) {
      const nums = new Set(
        answer
          .split(/[,\s]+/)
          .filter(Boolean)
          .map((n) => parseInt(n, 10) - 1)
          .filter((i) => i >= 0 && i < items.length)
      );
      if (nums.size) return items.filter((_, i) => nums.has(i)).map((it) => it.id);
    }
    log.warn('No valid selection. Enter at least one number from the list.');
  }
  throw new Error('Could not get a valid selection. Use --tools/--only for non-interactive setup.');
}

async function multiSelect(title, items, preselected = []) {
  const io = openInput();
  try {
    if (supportsRaw(io)) return await rawMultiSelect(io, title, items, preselected);
    return await numberedMultiSelect(io, title, items, preselected);
  } finally {
    closeInput(io);
  }
}

// ---------------------------------------------------------------------------
// Key acquisition
// ---------------------------------------------------------------------------
function runCapture(cmd, args) {
  const r = spawnSync(cmd, args, { encoding: 'utf8', stdio: ['inherit', 'pipe', 'pipe'] });
  if (r.error || r.status !== 0) {
    log.warn(`Command failed: ${cmd} ${args.join(' ')} ${r.stderr ? `(${r.stderr.trim()})` : ''}`);
    return null;
  }
  return (r.stdout || '').trim() || null;
}

function persistEnvVar(name, value) {
  process.env[name] = value;
  if (process.platform === 'win32') {
    const script = `[Environment]::SetEnvironmentVariable('${name.replace(/'/g, "''")}','${value.replace(/'/g, "''")}','User')`;
    const encoded = Buffer.from(script, 'utf16le').toString('base64');
    const r = spawnSync('powershell', ['-NoProfile', '-NonInteractive', '-EncodedCommand', encoded], { encoding: 'utf8' });
    return r.status === 0 ? 'Windows user environment (restart your terminal)' : null;
  }
  const shell = path.basename(process.env.SHELL || 'bash');
  const file = shell === 'fish' ? path.join(HOME, '.config', 'fish', 'config.fish') : fs.existsSync(path.join(HOME, '.bashrc')) ? path.join(HOME, '.bashrc') : path.join(HOME, '.profile');
  const line = shell === 'fish' ? `set -gx ${name} '${value.replace(/'/g, "'\\''")}'` : `export ${name}='${value.replace(/'/g, "'\\''")}'`;
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const existing = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
    if (!existing.includes(`export ${name}=`) && !existing.includes(`set -gx ${name}`)) fs.appendFileSync(file, `\n${line}\n`, 'utf8');
    return file;
  } catch (e) {
    log.warn(`Could not update shell profile: ${e.message}`);
    return null;
  }
}

async function promptSource(p, existingEntry) {
  const current = existingEntry && (existingEntry[p.header] || (existingEntry.headers && existingEntry.headers[p.header]));
  log.header(`${p.name}  ${C.gray}${p.url}${C.reset}`);
  if (current) log.info(`Current auth: ${current}`);
  console.log('  How should the API key be provided?');
  console.log('    1) Paste it inline now (hidden input)');
  console.log('    2) Read it from a file');
  console.log('    3) Use an environment variable');
  console.log('    4) Retrieve from a password manager CLI (op / bw)');
  if (current) console.log('    5) Keep the existing configuration');
  const last = current ? 6 : 5;
  console.log(`    ${last}) No key (OAuth / free tier)`);
  console.log('    0) Skip this provider');
  const choice = (await ask(`Choose [0-${last}]: `)) || '0';

  switch (choice) {
    case '1': {
      const value = await askHidden(`Paste the ${p.name} API key: `);
      return value ? { mode: 'inline', value } : { mode: 'none' };
    }
    case '2': {
      const file = expandHome(await ask('Path to the file containing the key: '));
      if (!file || !fs.existsSync(file)) {
        log.warn(`File not found: ${file}`);
        return { mode: 'none' };
      }
      const value = fs.readFileSync(file, 'utf8').trim();
      return value ? { mode: 'file', value } : { mode: 'none' };
    }
    case '3': {
      const envVar = (await ask(`Environment variable name [${p.envVar}]: `)) || p.envVar;
      let value = process.env[envVar] || '';
      if (!value && /^y/i.test(await ask('Variable is not set. Store a key in your environment now? (y/N): '))) {
        value = await askHidden('Paste the key to store: ');
        if (value) {
          const where = persistEnvVar(envVar, value);
          if (where) log.success(`Persisted ${envVar} to ${where}`);
        }
      }
      return { mode: 'env', envVar, value };
    }
    case '4': {
      const pm = await ask('Password manager: 1) 1Password (op)  2) Bitwarden (bw): ');
      let value = null;
      if (pm === '1') {
        const ref = await ask('1Password reference (op://vault/item/field): ');
        if (ref) value = runCapture('op', ['read', ref]);
      } else if (pm === '2') {
        const item = await ask('Bitwarden item name/id: ');
        if (item) value = runCapture('bw', ['get', 'password', item]);
      }
      if (!value) {
        const fallback = await askHidden(`Paste the ${p.name} key instead (blank to skip): `);
        return fallback ? { mode: 'inline', value: fallback } : { mode: 'none' };
      }
      return { mode: 'pw', value };
    }
    case '5':
      if (current) return { mode: 'keep' };
      break;
    default:
      break;
  }
  if (choice === String(last)) return { mode: 'none' };
  if (choice === '0') return { mode: 'skip' };
  log.warn('Invalid choice - skipping this provider.');
  return { mode: 'skip' };
}

function planFromSpec(p, spec) {
  switch (spec.mode) {
    case 'inline':
      return spec.arg ? { mode: 'inline', value: spec.arg } : { mode: 'none' };
    case 'file': {
      const file = expandHome(spec.arg);
      if (!file || !fs.existsSync(file)) {
        log.warn(`File not found: ${file} - falling back to no key.`);
        return { mode: 'none' };
      }
      return { mode: 'file', value: fs.readFileSync(file, 'utf8').trim() };
    }
    case 'env': {
      const envVar = spec.arg || p.envVar;
      return { mode: 'env', envVar, value: process.env[envVar] || '' };
    }
    case 'none':
      return { mode: 'none' };
    case 'keep':
      return { mode: 'keep' };
    default:
      return { mode: 'skip' };
  }
}

// ---------------------------------------------------------------------------
// Entry construction
// ---------------------------------------------------------------------------
function authFor(tool, p, plan, keyDir) {
  if (plan.mode === 'none' || plan.mode === 'keep') return { value: null, hasKey: false, plain: false };

  if (plan.mode === 'env') {
    if (tool.format === 'toml') return { value: null, hasKey: true, codexVar: plan.envVar, plain: false };
    if (tool.envSyntax) return { value: (p.prefix || '') + tool.envSyntax(plan.envVar), hasKey: true, plain: false };
    const value = plan.value || process.env[plan.envVar] || '';
    if (!value) return { value: null, hasKey: false, plain: false, missingEnv: plan.envVar };
    return { value: (p.prefix || '') + value, hasKey: true, plain: true };
  }

  // inline / file / pw
  if (tool.supportsFileRef && keyDir) {
    return { value: (p.prefix || '') + `{file:secrets/${p.secretName}}`, hasKey: true, plain: false };
  }
  return { value: (p.prefix || '') + plan.value, hasKey: true, plain: true };
}

function jsonEntry(tool, p, auth) {
  const e = {};
  if (tool.typeValue) e.type = tool.typeValue;
  e[tool.urlField] = p.url;
  if (auth.value !== null) e.headers = { [p.header]: auth.value };
  if (tool.id === 'opencode' && p.id === 'exa' && !auth.hasKey) e.oauth = true;
  return e;
}

function tomlEscape(v) {
  return String(v)
    .replace(/\\/g, '\\\\')
    .replace(/"/g, '\\"')
    .replace(/\n/g, '\\n')
    .replace(/\r/g, '\\r')
    .replace(/\t/g, '\\t');
}

function tomlBlock(p, auth) {
  const lines = [`[mcp_servers.${p.id}]`, `url = "${p.url}"`];
  if (auth.codexVar) {
    if (p.bearer) lines.push(`bearer_token_env_var = "${auth.codexVar}"`);
    else lines.push(`env_http_headers = { "${p.header}" = "${auth.codexVar}" }`);
  } else if (auth.value !== null) {
    const raw = auth.value.startsWith(p.prefix || '\u0000') && p.prefix ? auth.value.slice(p.prefix.length) : auth.value;
    if (p.bearer) lines.push(`http_headers = { Authorization = "${tomlEscape(p.prefix + raw)}" }`);
    else lines.push(`http_headers = { "${p.header}" = "${tomlEscape(raw)}" }`);
  }
  return lines.join('\n');
}

function updateToml(text, ids, blocks) {
  const out = [];
  let skip = false;
  for (const line of text.split(/\r?\n/)) {
    const m = line.match(/^\s*\[([^\]]+)\]/);
    if (m) {
      const name = m[1].trim().replace(/^["']|["']$/g, '');
      skip = ids.some((id) => name === `mcp_servers.${id}` || name.startsWith(`mcp_servers.${id}.`));
      if (skip) continue;
    }
    if (!skip) out.push(line);
  }
  while (out.length && out[out.length - 1].trim() === '') out.pop();
  for (const block of blocks) {
    if (out.length && out[out.length - 1].trim() !== '') out.push('');
    out.push(block);
  }
  return out.join('\n') + '\n';
}

// ---------------------------------------------------------------------------
// Backup
// ---------------------------------------------------------------------------
function backupConfig(file, toolId, root) {
  if (!fs.existsSync(file)) return null;
  const ts = new Date().toISOString().replace(/[:.]/g, '-').replace('T', '-').slice(0, 19);
  const dest = path.join(root, ts, toolId, path.basename(file));
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.copyFileSync(file, dest);
  return dest;
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) return usage();
  if (opts.listTools) return listTools();

  const major = parseInt(process.versions.node.split('.')[0], 10);
  if (major < 16) return fail(`Node.js 16+ required (found ${process.version}). Run the launcher to install Node.js LTS.`);

  log.header('Multi-Tool Search Provider Setup');
  log.info(`Platform: ${process.platform} ${process.arch} · Node ${process.version}`);

  // --- select tools ---------------------------------------------------------
  let selectedTools = [];
  if (opts.tools && opts.tools.length) {
    selectedTools = opts.tools.filter((id) => TOOL_IDS.includes(id));
    opts.tools.filter((id) => !TOOL_IDS.includes(id)).forEach((id) => log.warn(`Unknown tool: ${id}`));
  } else if (opts.yes) {
    selectedTools = [...TOOL_IDS];
  } else {
    let chosen;
    try {
      chosen = await multiSelect('Select the AI tools to configure:', TOOLS);
    } catch (e) {
      return fail(e.message);
    }
    if (chosen === null) return log.warn('Cancelled.');
    selectedTools = chosen;
  }
  if (!selectedTools.length) return log.warn('No tools selected - nothing to do.');
  log.success(`Tools: ${selectedTools.join(', ')}`);

  // --- select providers -----------------------------------------------------
  let selectedProviders = [];
  if (opts.only && opts.only.length) {
    selectedProviders = opts.only.filter((id) => PROVIDER_IDS.includes(id));
    opts.only.filter((id) => !PROVIDER_IDS.includes(id)).forEach((id) => log.warn(`Unknown provider: ${id}`));
  } else if (opts.yes) {
    selectedProviders = [...PROVIDER_IDS];
  } else {
    let chosen;
    try {
      chosen = await multiSelect('Select the search providers to configure:', PROVIDERS);
    } catch (e) {
      return fail(e.message);
    }
    if (chosen === null) return log.warn('Cancelled.');
    selectedProviders = chosen;
  }
  if (!selectedProviders.length) return log.warn('No providers selected - nothing to do.');
  log.success(`Providers: ${selectedProviders.join(', ')}`);

  // --- key plans ------------------------------------------------------------
  log.step('Configuring API keys');
  const plans = {};
  const notes = [];
  const secretFiles = [];
  for (const id of selectedProviders) {
    const p = PROVIDER_BY_ID[id];
    let plan;
    if (opts.sources[id]) plan = planFromSpec(p, opts.sources[id]);
    else if (opts.yes) plan = { mode: 'none' };
    else {
      // Show any existing entry from the first selected tool as context.
      const t = TOOL_BY_ID[selectedTools[0]];
      const file = opts.toolConfig[t.id] || t.file();
      let existing = null;
      if (fs.existsSync(file) && t.format !== 'toml') {
        try {
          const data = parseJsonc(fs.readFileSync(file, 'utf8'));
          existing = (getPath(data, t.root) || {})[id] || null;
        } catch (_) {}
      }
      plan = await promptSource(p, existing);
    }
    if (plan.mode === 'skip') {
      log.info(`Skipping ${p.name}.`);
      continue;
    }
    if (plan.mode === 'keep') {
      log.info(`Keeping existing ${p.name} entries.`);
      continue;
    }
    if ((plan.mode === 'inline' || plan.mode === 'file' || plan.mode === 'pw') && plan.value) {
      fs.mkdirSync(opts.keyDir, { recursive: true });
      const sf = path.join(opts.keyDir, p.secretName);
      fs.writeFileSync(sf, String(plan.value).replace(/\r?\n$/, ''), 'utf8');
      restrict(sf);
      secretFiles.push(sf);
      log.success(`${p.name}: key stored in ${sf}`);
    }
    if (plan.mode === 'env' && opts.persistEnv && plan.value) {
      const where = persistEnvVar(plan.envVar, plan.value);
      if (where) log.success(`${p.name}: persisted ${plan.envVar} to ${where}`);
    }
    if (plan.mode === 'none') notes.push(`${p.name}: ${p.noKeyHint}`);
    plans[id] = plan;
  }
  const active = Object.keys(plans);
  if (!active.length) return log.warn('No providers to configure.');

  // --- back up --------------------------------------------------------------
  const backupRoot = path.join(path.dirname(opts.keyDir), 'backups');
  if (!opts.noBackup) log.step('Backing up existing configs');
  for (const id of selectedTools) {
    const t = TOOL_BY_ID[id];
    const file = opts.toolConfig[id] || t.file();
    if (!opts.noBackup) {
      const b = backupConfig(file, id, backupRoot);
      if (b) log.success(`${t.name}: ${b}`);
    }
  }

  // --- write ----------------------------------------------------------------
  log.step('Writing configurations');
  const touched = [];
  for (const id of selectedTools) {
    const t = TOOL_BY_ID[id];
    const file = opts.toolConfig[id] || t.file();
    try {
      if (t.format === 'toml') {
        const text = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
        const blocks = [];
        for (const pid of active) {
          const p = PROVIDER_BY_ID[pid];
          blocks.push(tomlBlock(p, authFor(t, p, plans[pid], opts.keyDir)));
        }
        fs.mkdirSync(path.dirname(file), { recursive: true });
        fs.writeFileSync(file, updateToml(text, active, blocks), 'utf8');
        restrict(file);
      } else {
        const data = fs.existsSync(file) ? parseJsonc(fs.readFileSync(file, 'utf8')) : {};
        const servers = getPath(data, t.root) || {};
        for (const pid of active) {
          const p = PROVIDER_BY_ID[pid];
          const plan = plans[pid];
          const auth = authFor(t, p, plan, opts.keyDir);
          // Tools with {file:...} support read secrets relative to their config dir.
          if (t.supportsFileRef && auth.value && auth.value.includes('{file:secrets/')) {
            const src = path.join(opts.keyDir, p.secretName);
            const dir = path.join(path.dirname(file), 'secrets');
            if (fs.existsSync(src)) {
              fs.mkdirSync(dir, { recursive: true });
              const dst = path.join(dir, p.secretName);
              fs.copyFileSync(src, dst);
              restrict(dst);
            } else if (plan.value) {
              fs.mkdirSync(dir, { recursive: true });
              const dst = path.join(dir, p.secretName);
              fs.writeFileSync(dst, String(plan.value).replace(/\r?\n$/, ''), 'utf8');
              restrict(dst);
            } else {
              log.warn(`${t.name}: secret file for ${p.name} not found at ${src}`);
            }
          }
          servers[pid] = jsonEntry(t, p, auth);
        }
        setPath(data, t.root, servers);
        writeJson(file, data);
      }
      touched.push({ tool: t, file });
      log.success(`${t.name}: ${file}`);
    } catch (e) {
      log.error(`${t.name}: could not write ${file} (${e.message})`);
    }
  }

  // --- verify ---------------------------------------------------------------
  log.step('Verifying');
  let ok = true;
  for (const { tool, file } of touched) {
    if (!fs.existsSync(file)) {
      log.error(`${tool.name}: file missing after write`);
      ok = false;
      continue;
    }
    try {
      if (tool.format === 'toml') {
        const text = fs.readFileSync(file, 'utf8');
        for (const pid of active) {
          if (!text.includes(`[mcp_servers.${pid}]`)) {
            log.error(`${tool.name}/${pid}: missing block`);
            ok = false;
          }
        }
      } else {
        const data = parseJsonc(fs.readFileSync(file, 'utf8'));
        const servers = getPath(data, tool.root) || {};
        for (const pid of active) {
          if (!servers[pid]) {
            log.error(`${tool.name}/${pid}: missing entry`);
            ok = false;
          }
        }
      }
      if (ok) log.success(`${tool.name}: ${active.length} server(s) verified`);
    } catch (e) {
      log.error(`${tool.name}: verification failed (${e.message})`);
      ok = false;
    }
  }

  // --- summary --------------------------------------------------------------
  log.header('Summary');
  log.info(`Tools: ${touched.map((x) => x.tool.id).join(', ')}`);
  log.info(`Providers: ${active.join(', ')}`);
  if (secretFiles.length) log.info(`Secret store: ${opts.keyDir}`);
  for (const { tool, file } of touched) {
    const hasPlain = active.some((pid) => authFor(tool, PROVIDER_BY_ID[pid], plans[pid], opts.keyDir).plain);
    if (hasPlain && process.platform !== 'win32') notes.push(`Plaintext key(s) written to ${file} (mode 0600).`);
  }
  const missingEnv = [];
  for (const pid of active) {
    const p = PROVIDER_BY_ID[pid];
    if (plans[pid].mode === 'env' && !process.env[plans[pid].envVar]) missingEnv.push(plans[pid].envVar);
  }
  if (missingEnv.length) notes.push(`Set these env vars before restarting your tools: ${[...new Set(missingEnv)].join(', ')}`);
  notes.push('Restart each AI tool, then check its MCP server list (e.g. `opencode mcp list`, `/mcp`, `codex mcp list`).');
  log.header('Next steps / notes');
  [...new Set(notes)].forEach((n) => log.info(`  - ${n}`));
  if (!ok) fail('Some configurations could not be verified.');
}

main().catch((e) => fail(`Unexpected error: ${e && e.stack ? e.stack : e}`));
