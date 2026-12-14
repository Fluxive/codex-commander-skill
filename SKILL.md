---
name: codex-commander
description: >-
  Orchestrate local Codex CLI as the execution engineer while a commander agent
  (Antigravity, Claude Code, etc.) handles requirement analysis, planning,
  review, and ChatGPT Plus account rotation via Cockpit Tools. Covers role
  boundaries, Windows PowerShell UTF-8 invocation, dynamic tag-based account
  filtering, proactive quota rotation, and recovery from usage limits, 401
  token_revoked, capacity stalls, or WebSocket Reconnecting loops. Use whenever
  directing local Codex CLI to implement, test, automate, or deploy tasks, or
  managing multi-account Codex rotation with Cockpit Tools.
---

# Codex Commander

**English** | [简体中文](./SKILL.zh-CN.md)

Use a high-level **Commander Agent** (understanding, planning, diagnostics, acceptance) to direct a local **Codex CLI** worker (coding, testing, batch automation, deployment), paired with **Cockpit Tools** for safe multi-account ChatGPT Plus rotation.

---

## 1. Role Boundaries

### Commander Agent (Architect & Dispatcher)
- **Clarify & specify**: Translate ambiguous requests or screenshots into decision-complete engineering specs with explicit acceptance criteria and safety guardrails.
- **Read-only recon**: Inspect key files, logs, or production snapshots to locate root causes before writing prompts.
- **Batch & sequence**: Split large initiatives into cohesive batches (e.g., Batch A → B → C → D) so every batch ends with a green test suite.
- **Supervise & rotate**: Monitor background Codex tasks; handle rate limits, `401 token_revoked`, stalls, and restarts by rotating accounts and resuming from checkpoints.
- **Verify & report**: Audit test counts, syntax checks, data file SHA-256 integrity, and service health; report concise verified outcomes.
- **Boundary**: Do **not** directly edit project source code when operating in commander mode unless the user explicitly authorizes taking over.

### Local Codex CLI (Execution Engineer)
- **Implement & refactor**: Edit backend/frontend code, modularize large files, run linters/syntax checks (`node --check`, `python -m py_compile`).
- **Isolated testing**: Write new unit/integration/Playwright tests and run full regression suites in isolated temporary copies so production/local real data files are never mutated.
- **Batch automation**: Execute repeatable local browser/API workflows with per-item checkpointing and CSV audit exports.
- **Atomic deployment**: Back up remote files, upload atomically, verify SHA-256 parity and compilation, restart services, and run end-to-end health checks.

---

## 2. Codex CLI Invocation Standard (Windows PowerShell)

1. **Pin the target model**: Always pass `-m <model>` explicitly (default: `gpt-6.3-astra`, or the model requested by the user). **Never silently downgrade or swap models** when facing congestion—report the block and ask the user instead. Ensure `@openai/codex` CLI is up to date if the model is rejected as unsupported.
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
   <Focused spec: goals, non-negotiable guardrails, test plan, acceptance criteria>
   '@
   $prompt | codex exec -C "<WORKDIR>" --skip-git-repo-check -m gpt-6.3-astra -c 'model_reasoning_effort="medium"' -c 'approval_policy="never"' -s danger-full-access -
   ```
5. **Resume argument order**: Global flags (`-C`, `--skip-git-repo-check`, `-m`, `-c`, `-s`) **must come before** `resume <SESSION_ID> -`:
   ```powershell
   $prompt | codex exec -C "<WORKDIR>" --skip-git-repo-check -m gpt-6.3-astra -c 'model_reasoning_effort="medium"' -c 'approval_policy="never"' -s danger-full-access resume <SESSION_ID> -
   ```
6. **Async execution**: Launch long Codex runs asynchronously with a generous notification timeout (360–600s) and wait for completion notifications instead of busy-polling.

---

## 3. Account Selection & Rotation (Cockpit Tools)

### Discovery & Safety Rules
- **Dynamic discovery only**: Always query `cockpit-cli-bundled.exe account list codex --json` live (strip UTF-8 BOM `\ufeff` before parsing JSON). Never hardcode account IDs.
- **Auto-start GUI**: Cockpit CLI talks to the desktop app over local IPC. If IPC returns `os error 10061`, launch `cockpit-tools.exe`, wait 5s, and retry.
- **Strictly excluded accounts** (configurable via `CODEX_FORBIDDEN_TAGS` or `-ForbiddenTags`):
  - Tags containing `收回` (reclaimed), `风控` (risk-flagged), `直冲` / `半价直冲` (personal direct-subscription accounts)
  - Any `API_KEY` account (ID contains `apikey` or email starts with `api-key-`)
  - Any account that returned `401 Unauthorized` / `token_revoked` in the current session
- **Eligible accounts**: Regular ChatGPT Plus accounts without forbidden tags and with refreshed 5h quota `hourly.remainingPercent >= 50` (prefer `>= 70` before starting a large batch).
- **Proactive rotation**: Before starting a new batch, check the current account's 5h quota; if `< 35%` (or `< 45%` for heavy tasks), rotate upfront.

### Bundled Helper Script
Use [scripts/rotate-codex.ps1](./scripts/rotate-codex.ps1) (supports `COCKPIT_CLI_PATH`, `COCKPIT_GUI_PATH`, and `CODEX_FORBIDDEN_TAGS` environment variables, with automatic discovery of common Cockpit Tools install paths):

```powershell
# List all accounts with live allow/deny filtering
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action list

# Check live quota for one account
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action quota -AccountId "<account_id>"

# Switch to the next healthy Plus account with >= 70% 5h quota
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action rotate -MinHourly 70 -Exclude "<bad_id1>,<bad_id2>"
```

---

## 4. Runtime Failure & Recovery Playbook

When a Codex run fails or triggers a timeout notification, inspect its status/tail log first, then act strictly by failure class:

| Symptom / Log Signature | Root Cause | Recovery Action |
|---|---|---|
| `You've hit your usage limit` / 5h remaining `0%` | Current Plus account exhausted its 5h window | Run `rotate-codex.ps1 -Action rotate -MinHourly 70 -Exclude "<current_id>"` → resume with `codex exec ... resume <SESSION_ID> -` (or start a fresh short session referencing the saved checkpoint file if only wrap-up steps remain). |
| `401 Unauthorized` / `token_revoked` | OAuth session revoked on this account | Immediately kill the hung task → add account ID to `-Exclude` for the rest of the session → rotate to a healthy account → inspect partial local/remote state before rerunning so nothing is duplicated. |
| Stuck on `ERROR: Reconnecting... 1/5` with `Last progress > 2–3 min` | Account shard congestion or dropped WebSocket stream | **Kill and rotate immediately.** Different Plus accounts often sit on different backend shards and recover full speed right after switching. Prefer `model_reasoning_effort="medium"` and compact prompts. |
| `Selected model is at capacity` | Upstream model capacity spike | Try rotating to 1–2 other healthy accounts. If multiple clean accounts stall (>5 min even on a tiny probe), **never silently switch models or take over coding unasked**—report transparently and let the user decide (keep queuing / pause / authorize commander takeover). |
| Background task terminated by host restart | Agent host process restarted | Read-only audit local modified files, checkpoint JSON, and remote state first; then resume cleanly from the exact last completed step. |

---

## 5. Quality & Safety Guardrails

1. **Pre-change snapshot**: Back up core source files to a scratch snapshot before major multi-batch refactors.
2. **Real-data immutability**: Record SHA-256 hashes of sensitive local/production data files before and after every Codex run; run all tests inside isolated temporary copies and clean them up afterward.
3. **Turn efficiency**: Instruct Codex to batch file reads, edits, and verification checks into compact commands to save Plus quota and reduce network-stall exposure.
4. **Hands-off boundaries**: Never touch the user's proxy/VPN software, never bypass CAPTCHAs or login challenges, and never print secrets/passwords in logs.
5. **Verification before completion**: Only declare a batch done after confirming passing regression counts, syntax checks, data SHA-256 parity, and live service/health checks (when deployed).
