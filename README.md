# codex-commander

**English** | [简体中文](./README.zh-CN.md)

An Agent Skill for **Antigravity** (and compatible skill-aware coding agents) that turns your primary agent into a **Commander / Architect** directing local **Codex CLI** (`gpt-6.3-astra`) as the execution engineer, with automated **Cockpit Tools** ChatGPT Plus account rotation and failure recovery.

---

## Why This Workflow?

| Role | Responsibility |
| --- | --- |
| **Commander Agent** (e.g. Antigravity) | Understands ambiguous requirements, inspects root causes read-only, clarifies decisions, splits work into testable batches, monitors tasks, rotates accounts, verifies outcomes. |
| **Execution Worker** (Local Codex CLI) | Writes & refactors code, runs isolated full regression suites, performs local browser/API batch automation, handles atomic remote backups & deployments. |

This separation keeps your main conversation concise and token-efficient while giving Codex crystal-clear specs and automatic multi-account resilience.

---

## Features

- **Strict Role Separation**: Commander plans & verifies; Codex executes all code edits, tests, and deployments.
- **Windows PowerShell 5.1 Safe**: UTF-8 pipe handling, `--skip-git-repo-check`, `resume` flag ordering, and sandbox flags that avoid Windows UAC error `1223`.
- **Dynamic Tag-Based Account Filtering**: Queries Cockpit Tools live (zero hardcoded account lists) and blocks forbidden tags (`收回`, `风控`, `直冲`, `半价直冲` by default, customizable via env var) as well as `API_KEY` accounts.
- **Runtime Health Monitoring (`scripts/inspect-codex-log.ps1`)**: Classifies live Codex task logs (`ACTIVE`, `RUNNING_TESTS`, `STALLED_RECONNECT`, `LIMIT_HIT`, `REVOKED`, `CAPACITY`, `COMPLETED`) so the commander kills dead streams immediately without interrupting active regression suites.
- **Battle-Tested Recovery Playbook**: Concrete SOP for 5h `usage limit` exhaustion (including near-completion fast wrap-up), `401 token_revoked`, WebSocket `Reconnecting...` shard stalls, `at capacity` spikes, `resume`-vs-fresh-session decisions, orphan cleanup, and host restarts.
- **Portable Helper Script**: `scripts/rotate-codex.ps1` auto-discovers Cockpit Tools, auto-starts the GUI if IPC is closed, and works under any PowerShell codepage.

---

## Directory Layout

```text
codex-commander/
├── SKILL.md                   # Core Agent Skill instructions (English)
├── SKILL.zh-CN.md             # Core Agent Skill instructions (简体中文)
├── README.md                  # Repository documentation (English)
├── README.zh-CN.md            # Repository documentation (简体中文)
├── LICENSE                    # MIT License
└── scripts/
    ├── rotate-codex.ps1       # Portable Cockpit Tools account list / quota / rotate helper
    └── inspect-codex-log.ps1  # Live Codex task log health inspector & verdict classifier
```

---

## Installation

### Option 1: Copy into your global Agent Skills directory

Copy the `codex-commander` folder into `~/.agents/skills/codex-commander`:

```powershell
git clone https://github.com/Fluxive/codex-commander-skill.git "$HOME\.agents\skills\codex-commander"
```

### Option 2: Project-local Skill

Place `codex-commander/` under `<your-project>/.agents/skills/codex-commander/`.

---

## Prerequisites & Configuration

1. **Codex CLI**: `@openai/codex` (`>= 0.177.3` for `gpt-6.3-astra`).
2. **Cockpit Tools**: Desktop app with bundled CLI (`cockpit-cli-bundled.exe` v1.5.9+).
3. **Optional Environment Variables** (no code edits needed):
   - `COCKPIT_CLI_PATH`: Explicit path to `cockpit-cli-bundled.exe` (auto-discovered if omitted).
   - `COCKPIT_GUI_PATH`: Explicit path to `cockpit-tools.exe` (auto-discovered next to CLI if omitted).
   - `CODEX_FORBIDDEN_TAGS`: Comma-separated tag substrings to exclude (defaults to `收回,风控,直冲,半价直冲`).

---

## Quick Usage

### Trigger via Agent Chat
Just tell your agent:
> "Use codex-commander to refactor module X, run full tests, and deploy."
> "指挥本地 codex 把这个需求拆批改完上线，额度不够自动切号。"

### Run the Rotation Helper Directly

```powershell
# List all accounts and see which ones pass the safety filter
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action list

# Check refreshed 5h/weekly quota for a specific account
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action quota -AccountId "<account_id>"

# Rotate to the next eligible Plus account with >= 70% 5h remaining
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action rotate -MinHourly 70 -Exclude "<stalled_or_revoked_id>"

# Inspect a running or failed Codex task log for stall / limit / 401 / active test verdict
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/inspect-codex-log.ps1" -LogPath "<task_log_path>"
```

---

## License

[MIT](./LICENSE)
