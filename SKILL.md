---
name: codex-commander
description: "Orchestrate local Codex CLI as the execution engineer while a commander agent (Antigravity, Claude Code, etc.) handles requirement analysis, planning, runtime health monitoring, review, and ChatGPT Plus account rotation via Cockpit Tools. Covers role boundaries, Windows PowerShell UTF-8 invocation, live log health inspection, distinguishing stalls from active test runs, dynamic tag-based account filtering, proactive quota rotation, near-completion recovery, resume-vs-fresh session strategy, and orphan cleanup. Use whenever directing local Codex CLI to implement, test, automate, or deploy tasks, or managing multi-account Codex rotation with Cockpit Tools."
---

# Codex Commander

**English** | [简体中文](./SKILL.zh-CN.md)

Use a high-level **Commander Agent** (understanding, planning, diagnostics, monitoring, acceptance) to direct a local **Codex CLI** worker (coding, testing, batch automation, deployment), paired with **Cockpit Tools** for safe multi-account ChatGPT Plus rotation.

---

## 1. Role Boundaries

### Commander Agent (Architect & Dispatcher)
- **Clarify & specify**: Translate ambiguous requests or screenshots into decision-complete engineering specs with explicit acceptance criteria and safety guardrails.
- **Read-only recon**: Inspect key files, logs, or production snapshots to locate root causes before writing prompts.
- **Batch & sequence**: Split large initiatives into cohesive batches (e.g., Batch A → B → C → D) so every batch ends with a green test suite.
- **Monitor & rotate**: Supervise background Codex tasks via log health inspection; handle rate limits, `401 token_revoked`, stalls, and restarts by rotating accounts and resuming from exact checkpoints.
- **Report progress**: After each timeout check or batch completion, give the user a 1–2 sentence status update (files edited, tests passed so far, any rotation) so long runs never feel like a black box.
- **Verify & deliver**: Audit test counts, syntax checks, data file SHA-256 integrity, and live service health before declaring completion.
- **Boundary**: Do **not** directly edit project source code when operating in commander mode unless the user explicitly authorizes taking over.

### Local Codex CLI (Execution Engineer)
- **Implement & refactor**: Edit backend/frontend code, modularize large files, run linters/syntax checks (`node --check`, `python -m py_compile`).
- **Targeted-first, isolated testing**: Run fast targeted tests first (5–15s) while iterating, then run the full regression suite once in an isolated temporary copy so real data files are never mutated.
- **Batch automation**: Execute repeatable local browser/API workflows with per-item atomic checkpointing and CSV audit exports.
- **Atomic deployment**: Back up remote files, upload atomically, verify SHA-256 parity and compilation, restart services, and run end-to-end health checks.

---

## 2. Codex CLI Invocation Standard (Windows PowerShell)

1. **Pin the target model**: Always pass `-m <model>` explicitly (default: `gpt-6.3-astra`, or the model requested by the user). **Never silently downgrade or swap models** when facing congestion—report the block and ask the user instead. Ensure `@openai/codex` CLI is up to date (`>= 0.177.3` for `gpt-6.3-astra`).
2. **UTF-8 piping (PowerShell 5.1)**: Always set UTF-8 encoding before piping non-ASCII prompts:
   ```powershell
   $utf8 = [System.Text.UTF8Encoding]::new($false)
   $OutputEncoding = $utf8
   [Console]::OutputEncoding = $utf8
   ```
3. **Recommended flags**:
   - `-C "<project_root>"`
   - `--skip-git-repo-check` (safe for non-Git directories)
   - `-m gpt-6.3-astra`
   - `-c 'model_reasoning_effort="medium"'` (recommended default to minimize long silent reasoning windows that trigger WebSocket idle drops; raise to `"high"` only for hard algorithmic tasks)
   - `-c 'approval_policy="never"' -s danger-full-access` (avoids Windows UAC sandbox helper error `1223` seen with `-s workspace-write`)
4. **New session template**:
   ```powershell
   $utf8 = [System.Text.UTF8Encoding]::new($false); $OutputEncoding = $utf8; [Console]::OutputEncoding = $utf8
   $prompt = @'
   <Focused spec: goals, non-negotiable guardrails, targeted-first test plan, acceptance criteria>
   '@
   $prompt | codex exec -C "<WORKDIR>" --skip-git-repo-check -m gpt-6.3-astra -c 'model_reasoning_effort="medium"' -c 'approval_policy="never"' -s danger-full-access -
   ```
5. **Resume argument order**: Global flags (`-C`, `--skip-git-repo-check`, `-m`, `-c`, `-s`) **must come before** `resume <SESSION_ID> -`:
   ```powershell
   $prompt | codex exec -C "<WORKDIR>" --skip-git-repo-check -m gpt-6.3-astra -c 'model_reasoning_effort="medium"' -c 'approval_policy="never"' -s danger-full-access resume <SESSION_ID> -
   ```
6. **Async execution**: Launch long Codex runs asynchronously (`WaitMsBeforeAsync: 500`, `NotificationTimeoutSeconds: 360–600`) and wait for completion/timeout notifications instead of busy-polling.

---

## 3. Runtime Monitoring & Health Diagnostics

Do **not** blindly kill slow tasks or blindly wait on dead streams. When a notification arrives or a run exceeds expected duration, inspect both the task status and log using [scripts/inspect-codex-log.ps1](./scripts/inspect-codex-log.ps1):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/inspect-codex-log.ps1" -LogPath "<task_log_path>"
# Add -Json for structured parsing, or -StallSeconds 180 to tune stall threshold
```

### Stall vs. Active Test-Run Decision Rules
- **Active Regression (`RUNNING_TESTS` / `ACTIVE` → `WAIT_WITH_WATCHDOG`)**: If the log tail is inside `unittest`/`pytest`/Playwright and local `python`/`msedge` worker processes are active (or temp test logs are growing), **DO NOT KILL**—even if Codex itself hasn't printed a message for 3–5 minutes. Give the user a 1-sentence progress update and wait.
- **Mandatory Post-Timeout Watchdog (Never Wait Unarmed!)**: A background command's `NotificationTimeoutSeconds` fires **only once**. Whenever an inspection returns `WAIT_WITH_WATCHDOG` (`ACTIVE`, `RUNNING_TESTS`, or early `RECONNECTING`), **always arm a one-shot follow-up timer** (using `watchdogSeconds` from `inspect-codex-log.ps1`, typically `180s`, with `TimerCondition: "<taskId>"` so it auto-cancels if the task finishes early). Without this watchdog, a Codex session that hits `ERROR: Reconnecting... 1/5` *after* finishing tests will hang silently until the user notices.
- **Confirmed Stall (`STALLED_RECONNECT` / `CAPACITY`)**: If the log tail ends in `ERROR: Reconnecting...` and `idleSeconds >= 150` with no active test runner, **kill immediately and rotate** to another clean Plus account (or if `testsOk = True`, audit and finish only the remaining tail step).
- **Near-Completion Recovery (`LIMIT_HIT` or `STALLED_RECONNECT` with `testsOk = True`)**: If Codex hit its 5h usage limit or stalled on `Reconnecting...` *after* all edits and full regression already passed (e.g., right before final cutover or summary), **never rerun the whole batch**—audit the exact remaining step (such as atomic deploy or cleanup) and complete only that tail step.

---

## 4. Account Selection & Rotation (Cockpit Tools)

### Discovery & Safety Rules
- **Dynamic discovery only**: Always query `cockpit-cli-bundled.exe account list codex --json` live (strip UTF-8 BOM `\ufeff` before parsing JSON). Never hardcode account IDs.
- **Auto-start GUI**: Cockpit CLI talks to the desktop app over local IPC. If IPC returns `os error 10061`, launch `cockpit-tools.exe`, wait 5s, and retry.
- **Strictly excluded accounts** (configurable via `CODEX_FORBIDDEN_TAGS` or `-ForbiddenTags`):
  - Tags containing `收回` (reclaimed), `风控` (risk-flagged), `直冲` / `半价直冲` (personal direct-subscription accounts)
  - Any `API_KEY` account (ID contains `apikey` or email starts with `api-key-`)
  - Any account that returned `401 Unauthorized` / `token_revoked` in the current session
- **Eligible accounts**: Regular ChatGPT Plus accounts without forbidden tags and with refreshed 5h quota `hourly.remainingPercent >= 50` (prefer `>= 70` before starting a large batch).
- **Proactive rotation**: Before starting a new batch, check the current account's 5h quota; if `< 35%` (or `< 45%` for heavy tasks), rotate upfront.

### Bundled Rotation Helper
Use [scripts/rotate-codex.ps1](./scripts/rotate-codex.ps1) (supports `COCKPIT_CLI_PATH`, `COCKPIT_GUI_PATH`, and `CODEX_FORBIDDEN_TAGS` environment variables, with automatic discovery of common install paths):

```powershell
# List all accounts with live allow/deny filtering
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action list

# Check live quota for one account
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action quota -AccountId "<account_id>"

# Switch to the next healthy Plus account with >= 70% 5h quota
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action rotate -MinHourly 70 -Exclude "<bad_id1>,<bad_id2>"
```

---

## 5. Runtime Failure Recovery & Resume Strategy

| Verdict / Log Signature | Root Cause | Standard Recovery Action |
|---|---|---|
| `LIMIT_HIT` (`You've hit your usage limit`) | Current Plus account exhausted its 5h window | First check if work/tests already finished (near-completion rule). Otherwise `rotate -MinHourly 70 -Exclude "<current_id>"` → resume or open a fresh short session per the decision tree below. |
| `REVOKED` (`401 Unauthorized` / `token_revoked`) | OAuth session revoked on this account | Kill hung task → add account ID to `-Exclude` for the rest of the session → rotate to a healthy account → inspect partial local/remote state before rerunning so nothing is duplicated. |
| `STALLED_RECONNECT` (`Reconnecting...` >= 150s) | Account shard congestion or dropped WebSocket | **Kill and rotate immediately.** Different Plus accounts often sit on different backend shards and recover full speed right after switching. |
| `CAPACITY` (`Selected model is at capacity`) | Upstream model capacity spike | Rotate through 1–2 other healthy accounts. If multiple clean accounts stall (>5 min even on a tiny probe), **never silently switch models or take over coding unasked**—report transparently and let the user decide (keep queuing / pause / authorize commander takeover). |
| Host restart terminated background task | Agent host process restarted | Read-only audit local modified files, checkpoint JSON, and remote state first; then resume cleanly from the exact last completed step. |

### `resume` vs. Fresh Short Session Decision Tree
- **Use `codex exec ... resume <SESSION_ID> -`** when a task stopped mid-implementation and relies on in-flight design context (< ~80k tokens).
- **Start a fresh short session** (passing the saved checkpoint JSON or modified-file list) when the previous session grew huge (> 100k tokens), hit repeated WebSocket reconnects, or only needs a small wrap-up step (sync, deploy, CSV export). Fresh short sessions are much faster and far less prone to idle drops.

---

## 6. Quality, Idempotency & Cleanup Guardrails

1. **Pre-change snapshot**: Back up core source files to a scratch snapshot before major multi-batch refactors.
2. **Real-data immutability**: Record SHA-256 hashes of sensitive local/production data files before and after every Codex run; run all tests inside isolated temporary copies and remove those temp dirs afterward.
3. **Targeted-first testing & batched commands**: Instruct Codex to batch file reads/edits and run targeted tests first before executing a single full regression pass—cuts Plus quota usage in half.
4. **Idempotency & atomic checkpoints for external writes**: For any batch automation (creating listings, updating stores, deploying):
   - Fetch current live state first to skip already-completed items;
   - Write per-item progress atomically (`.tmp` + `os.replace`) after every item;
   - Separate **idempotent ops** (reads, price/status updates, sorting → safe to retry once on transient disconnects) from **non-idempotent ops** (creating items, appending cards → never blindly retry; read back first).
5. **Orphan process & temp cleanup**: After killing a stalled task, host restart, or completing a browser batch, check for orphaned dedicated Playwright/merchant browser processes (filtering strictly by dedicated profile CLI args—**never kill the user's personal browser windows**) and lingering `%TEMP%` test directories.
6. **Hands-off boundaries**: Never touch the user's proxy/VPN software, never bypass CAPTCHAs or login challenges, and never print secrets/passwords in logs.
7. **Verification before completion**: Only declare done after confirming passing regression counts, syntax checks, data SHA-256 parity, and live service/health checks (when deployed).
