# codex-commander

[English](./README.md) | **简体中文**

一个面向 **Antigravity**（以及兼容 Agent Skills 标准的其他 AI 编程代理）的技能包：让主 Agent 担任**统帅 / 架构师**负责理解需求、拆解方案与验收，把具体编码、测试、批量自动化与部署交给本地 **Codex CLI**（`gpt-6.3-astra`）执行，并通过 **Cockpit Tools** 自动轮换可用的 ChatGPT Plus 账号。

---

## 为什么采用「统帅 + 执行兵」模式？

| 角色 | 核心职责 |
| --- | --- |
| **统帅 Agent**（如 Antigravity） | 理解模糊需求与报错截图、只读排查定位根因、澄清关键决策、拆分成可验证的迭代批次、监控后台任务、自动切号与断点续跑、核验结果并向用户汇报。 |
| **执行工程师**（本地 Codex CLI） | 读写与重构代码、在隔离临时副本中跑全量回归测试、执行本地浏览器/API 批量任务、完成远端备份、原子部署与服务核验。 |

这样既能发挥主 Agent 的需求理解与统筹能力、保持主对话轻量省 Token，又能让本地 Codex 拿到清晰无歧义的工程任务书，并在多账号轮换下稳定完成长链路开发。

---

## 核心特性

- **清晰的角色边界**：统帅负责规划与验收，Codex 负责具体改代码、跑测试与上线，不越权、不混乱。
- **Windows PowerShell 5.1 避坑内建**：UTF-8 管道防中文乱码、`--skip-git-repo-check`、`resume` 参数顺序铁律，以及避开 Windows `workspace-write` 错误 `1223` 的标准调用模板。
- **动态标签过滤选号**：每次从 Cockpit Tools 实时拉取账号与标签（零硬编码账号列表），默认严格拦截 `收回`、`风控`、`直冲`、`半价直冲` 标签及 `API_KEY` 账号（支持通过环境变量自定义禁标）。
- **运行态健康体检（`scripts/inspect-codex-log.ps1`）**：自动判定 Codex 日志状态（`ACTIVE` / `RUNNING_TESTS` / `STALLED_RECONNECT` / `LIMIT_HIT` / `REVOKED` / `CAPACITY` / `COMPLETED`），秒杀真卡死分片、绝不误杀正在跑全量回归的进程。
- **实战故障恢复 SOP**：覆盖 5h `usage limit` 耗尽（含临门一脚零浪费收尾）、`401 token_revoked`、WebSocket `Reconnecting...` 分片卡顿、`at capacity` 容量拥堵、`resume` vs 新开短会话决策树、孤儿进程清理与宿主重启中断。
- **可移植切号脚本**：`scripts/rotate-codex.ps1` 自动探测 Cockpit Tools 路径、IPC 未启动时自动拉起桌面端，并采用 Unicode 编码兼容任意 PowerShell 代码页。

---

## 目录结构

```text
codex-commander/
├── SKILL.md                   # Skill 主规范（English）
├── SKILL.zh-CN.md             # Skill 完整中文手册（简体中文）
├── README.md                  # 仓库说明（English）
├── README.zh-CN.md            # 仓库说明（简体中文）
├── LICENSE                    # MIT 开源协议
└── scripts/
    ├── rotate-codex.ps1       # 通用 Cockpit Tools 查号 / 查额 / 切号脚本
    └── inspect-codex-log.ps1  # Codex 运行态日志体检与故障判定脚本
```

---

## 安装方式

### 方式一：安装为全局 Skill（推荐）

将仓库克隆到 `~/.agents/skills/codex-commander`：

```powershell
git clone https://github.com/Fluxive/codex-commander-skill.git "$HOME\.agents\skills\codex-commander"
```

### 方式二：安装为项目级 Skill

将本仓库放到 `<你的项目>/.agents/skills/codex-commander/` 目录下即可。

---

## 环境要求与可选配置

1. **Codex CLI**：`@openai/codex`（使用 `gpt-6.3-astra` 需 `>= 0.177.3`）。
2. **Cockpit Tools**：桌面端及内置 CLI（`cockpit-cli-bundled.exe` v1.5.9+）。
3. **可选环境变量**（无需修改脚本源码）：
   - `COCKPIT_CLI_PATH`：手动指定 `cockpit-cli-bundled.exe` 路径（留空则自动探测常见目录和 `PATH`）。
   - `COCKPIT_GUI_PATH`：手动指定 `cockpit-tools.exe` 路径（留空则自动在 CLI 同目录查找）。
   - `CODEX_FORBIDDEN_TAGS`：逗号分隔的禁用标签关键词（默认：`收回,风控,直冲,半价直冲`）。

---

## 快速使用

### 在 Agent 对话中触发
直接对反重力说：
> 「用 codex-commander 指挥本地 codex 把这个需求拆批改完、跑全量回归并上线，额度不够自动切号。」

### 直接运行切号辅助脚本

```powershell
# 查看所有账号及其自动过滤结果（allowed = True/False）
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action list

# 刷新并查询指定账号的 5h / 周剩余额度
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action quota -AccountId "<account_id>"

# 自动切换到下一个 5h 剩余 >= 70% 的健康可用号（可排除当前卡顿或失效号）
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action rotate -MinHourly 70 -Exclude "<stalled_or_revoked_id>"

# 一键体检运行中或异常退出的 Codex 任务日志，输出健康判定与建议动作
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/inspect-codex-log.ps1" -LogPath "<task_log_path>"
```

---

## 开源协议

[MIT](./LICENSE)
