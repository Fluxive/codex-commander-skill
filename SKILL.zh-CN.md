# Codex Commander（中文手册）

[English](./SKILL.md) | **简体中文**

> 注：本文件为 [SKILL.md](./SKILL.md) 的简体中文完整对照版，供人工查阅与协作参考；Agent 运行时默认自动加载根目录的 `SKILL.md`。

用**统帅 Agent（如 Antigravity）负责理解需求、拆解设计、运行态监控与验收**，用**本地 Codex CLI（默认固定 `gpt-6.3-astra`）负责具体编码、测试、批量自动化与部署**，并通过 **Cockpit Tools** 自动轮换安全的 ChatGPT Plus 账号。

---

## 一、角色分工（严格边界）

### 统帅 Agent（架构师 & 调度官）做什么
- **需求理解与澄清**：把口语化需求、截图报错转化为清晰无歧义的工程规格；遇到多方案取舍或高风险写操作时，先向用户确认。
- **只读侦察定位**：快速查阅核心代码片段、日志或线上快照以定位根因，再编写精准任务书。
- **分批规划**：复杂需求拆成多个高内聚批次（如 Batch A → B → C → D），确保每批都以全套测试通过收尾。
- **运行态监控与切号运维**：结合日志体检脚本监控后台 Codex 任务；遇到 5h 额度耗尽、`401 token_revoked`、分片卡顿或宿主重启时自动切号并从精确断点续跑。
- **主动进度播报**：每次超时唤醒核完状态或单批收尾时，用 1~2 句向用户汇报真实进展（改完文件数、回归跑到第几项、是否切号），拒绝黑盒干等。
- **验收与汇报**：核对测试通过数、静态语法检查、关键数据文件 SHA-256 及线上健康状态，向用户简洁汇报。
- **核心边界**：在统帅模式下，**不要越权直接手改项目业务代码**，除非用户明确授权临时接手。

### 本地 Codex CLI（执行工程师）做什么
- **具体编码与重构**：修改前后端源码、拆分臃肿模块、执行语法校验（`node --check`、`python -m py_compile`）。
- **先小测后全量、隔离测试**：开发微调阶段先跑 5~15 秒的定向单测，确认通过后再在隔离临时副本中跑一次全量回归，绝不污染真实数据。
- **批量自动化执行**：通过持久浏览器/API 顺序执行批量任务，并逐条原子落盘断点进度与核验 CSV。
- **原子部署与核验**：远端备份旧文件 → 原子上传替换 → 逐文件核对 SHA-256 与编译 → 重启服务与采集任务 → 端到端健康校验。

---

## 二、Codex CLI 调用规范（Windows PowerShell 5.1）

1. **锁定目标模型**：必须显式传入 `-m gpt-6.3-astra`（或用户指定的模型），**严禁私自切换或降级其他模型**。若旧版 CLI 报模型不支持，先升级 `@openai/codex` 至 `>= 0.177.3`。
2. **UTF-8 防乱码**：PowerShell 5.1 通过管道传入中文 Prompt 前必须先设置 UTF-8：
   ```powershell
   $utf8 = [System.Text.UTF8Encoding]::new($false)
   $OutputEncoding = $utf8
   [Console]::OutputEncoding = $utf8
   ```
3. **推荐参数组合**：
   - `-C "<项目根目录>"`
   - `--skip-git-repo-check`（兼容非 Git 目录）
   - `-m gpt-6.3-astra`
   - `-c 'model_reasoning_effort="medium"'`（推荐默认 `medium`，减少超长静默思考导致 WebSocket 断流；极复杂推理再按需调 `high`）
   - `-c 'approval_policy="never"' -s danger-full-access`（避开 Windows 下 `-s workspace-write` 常见的 UAC 沙箱错误 `1223`）
4. **新开会话模板**：
   ```powershell
   $utf8 = [System.Text.UTF8Encoding]::new($false); $OutputEncoding = $utf8; [Console]::OutputEncoding = $utf8
   $prompt = @'
   <聚焦的工程任务书：改动目标、安全红线、先小测后全量测试计划、验收标准>
   '@
   $prompt | codex exec -C "<WORKDIR>" --skip-git-repo-check -m gpt-6.3-astra -c 'model_reasoning_effort="medium"' -c 'approval_policy="never"' -s danger-full-access -
   ```
5. **`resume` 断点续跑参数顺序铁律**：所有全局参数必须放在 `resume <SESSION_ID> -` **之前**：
   ```powershell
   $prompt | codex exec -C "<WORKDIR>" --skip-git-repo-check -m gpt-6.3-astra -c 'model_reasoning_effort="medium"' -c 'approval_policy="never"' -s danger-full-access resume <SESSION_ID> -
   ```
6. **异步后台运行**：长耗时 Codex 任务使用异步后台执行（`WaitMsBeforeAsync: 500`、`NotificationTimeoutSeconds: 360~600`），靠系统事件唤醒，不做死循环轮询。

---

## 三、运行态监控与健康判定

**既不盲目死等假死流，也不误杀正在正常跑全量测试的任务。** 收到超时提醒或发现耗时异常时，先用配套脚本 [scripts/inspect-codex-log.ps1](./scripts/inspect-codex-log.ps1) 做一键体检：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/inspect-codex-log.ps1" -LogPath "<任务日志路径>"
# 可加 -Json 输出结构化结果，或 -StallSeconds 180 调整卡顿阈值
```

### 「真卡死」vs「正常跑测试」判活铁律
- **正常跑测试（`RUNNING_TESTS` / `ACTIVE` → `WAIT_WITH_WATCHDOG`）**：若日志尾停在 `unittest`/`pytest`/Playwright，且本机 `python`/`msedge` 测试子进程活跃或临时测试日志仍在增长，**绝不误杀**——哪怕主日志 3~5 分钟没输出，向用户播报一句真实进度继续等待即可。
- **超时后必挂复检看门狗（严禁裸等！）**：后台命令的 `NotificationTimeoutSeconds` **只会触发一次**。只要体检返回 `WAIT_WITH_WATCHDOG`（`ACTIVE`、`RUNNING_TESTS` 或刚出现重连的 `RECONNECTING`），**必须立刻挂一个一次性复检定时器**（时长取 `inspect-codex-log.ps1` 返回的 `watchdogSeconds`，通常 `180 秒`，并设置 `TimerCondition="<taskId>"` 以便任务提前结束时自动取消）。如果不挂看门狗，Codex 在测试跑完后才撞上 `ERROR: Reconnecting... 1/5` 时就会静默死等直到用户发现。
- **确认假死（`STALLED_RECONNECT` / `CAPACITY`）**：若日志尾停在 `ERROR: Reconnecting...` 且静默 `>= 150 秒`、无活跃测试子进程，**立刻杀进程并秒切号**（若此时 `testsOk = True`，走下方临门一脚收尾，不必整轮重跑）。
- **临门一脚收尾（`LIMIT_HIT` 或 `STALLED_RECONNECT` 且 `testsOk = True`）**：若 Codex 已经改完代码、跑完 100% 全量回归，仅在最后切流部署或打印总结时撞限额或断流，**绝不从头重跑**——只读盘点现状后精准补完最后一步，直接省下整轮 10 分钟和 10 万 Token。

---

## 四、Cockpit Tools 选号与切号规则

### 发现与安全准入
- **永远动态拉取**：每次选号必须实时调用 `cockpit-cli-bundled.exe account list codex --json`（解析前剥离 UTF-8 BOM `\ufeff`），绝不写死账号清单。
- **桌面端 IPC 自动拉起**：Cockpit CLI 通过本地 IPC 通信，若遇 `os error 10061` 自动启动 `cockpit-tools.exe` 等待 5 秒后重试。
- **绝对禁止使用的账号**（支持通过 `CODEX_FORBIDDEN_TAGS` 或 `-ForbiddenTags` 自定义）：
  - 标签包含 **`收回`**、**`风控`**、**`直冲`** 或 **`半价直冲`**
  - 任何 **`API_KEY`** 类型账号（ID 含 `apikey` 或邮箱以 `api-key-` 开头）
  - 当前会话中已出现 `401 Unauthorized` / `token_revoked` 的账号
- **优先选用账号**：无禁用标签的常规 ChatGPT Plus 账号，实时刷新额度后 `hourly.remainingPercent >= 50`（大批量任务前优先 `>= 70`）。
- **主动预切号**：开启新一轮任务前先查当前号 5h 余额，若低于 `35%`（重型任务低于 `45%`），提前切满血号再发车。

### 配套切号脚本
直接调用 [scripts/rotate-codex.ps1](./scripts/rotate-codex.ps1)（支持环境变量 `COCKPIT_CLI_PATH`、`COCKPIT_GUI_PATH`、`CODEX_FORBIDDEN_TAGS`，留空自动探测）：

```powershell
# 查看全部账号及允许/拦截状态
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action list

# 查询单个账号实时 5h / 周额度
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action quota -AccountId "<account_id>"

# 自动切换到下一个 5h >= 70% 的干净可用号
powershell -NoProfile -ExecutionPolicy Bypass -File "./scripts/rotate-codex.ps1" -Action rotate -MinHourly 70 -Exclude "<bad_id1>,<bad_id2>"
```

---

## 五、运行时故障恢复与续跑策略

| 体检判定 / 日志特征 | 根因 | 标准处置动作 |
| --- | --- | --- |
| `LIMIT_HIT`（`You've hit your usage limit`） | 当前 Plus 号 5h 窗口耗尽 | 先看是否已跑完测试/临门一脚（直接补收尾）；否则 `rotate -MinHourly 70 -Exclude "<当前号>"` → 按下方决策树选择 `resume` 或开短会话续跑 |
| `REVOKED`（`401 Unauthorized` / `token_revoked`） | 该账号 OAuth 令牌已被吊销 | 立刻终止卡住任务 → 拉黑该号（加入 `-Exclude`）→ 切健康号 → 先只读核对本地/远端已完成进度防重复后再续跑 |
| `STALLED_RECONNECT`（`Reconnecting...` >= 150s） | 当前账号分片拥堵或 WebSocket 静默断流 | **立刻杀掉进程并秒切号！** 不同 Plus 号所在分片拥堵差异极大，切号常能瞬间恢复满速 |
| `CAPACITY`（`Selected model is at capacity`） | 上游模型容量短时拥堵 | 先切 1~2 个健康号验证；若多个干净号均出现全网级拥堵（极简探测也 >5 分钟），**绝不私自换模型或越权改代码**，如实汇报并请用户决定（继续排队 / 暂缓 / 授权统帅临时接手） |
| 宿主机重启导致后台任务中断 | 服务重启杀掉子进程 | 先只读核查本地已改文件、断点 JSON 和远端状态，确认是否半途变更，再从精确断点续跑 |

### `resume` vs 新开短会话决策树
- **用 `codex exec ... resume <SESSION_ID> -`**：同一批任务改代码改到一半、上下文不大（< ~80k tokens）且依赖脑中中间状态时。
- **开全新短会话**（附带落盘断点 JSON 或已修改文件清单）：原会话上下文已膨胀（> 100k tokens）、频繁触发 WebSocket 重连，或仅剩收尾同步/部署/导出 CSV 时。短会话速度翻倍且极少断流。

---

## 六、质量、幂等与残留清理底线

1. **大改前快照备份**：跨批次重构前先把核心源码备份到安全 scratch 目录，确保随时可回滚。
2. **真实数据零污染**：每批任务前后校验关键本地/生产数据文件的 SHA-256 一致；所有测试在隔离临时副本中执行并在结束后清理。
3. **先小测后全量 & 合并轮次**：要求 Codex 合并读文件/批量编辑，开发过程只跑定向单测，定稿后再跑一次全量回归，节省一半 Plus 额度。
4. **外部写入幂等与断点落盘**：凡涉及批量建品、店铺改价、远端部署：
   - 先只读拉取现状建立幂等去重表；
   - 每完成 1 条立即原子落盘断点 JSON（`.tmp` + `os.replace`）；
   - 区分**幂等操作**（读列表、改价、设状态、排序 → 瞬断可安全重试 1 次）与**非幂等操作**（新建商品、追加卡密 → 绝不盲目重试，先回读确认再决定）。
5. **孤儿进程与临时目录清理**：强杀任务、宿主重启或浏览器批量任务结束后，核查并清理残留的专用 Playwright/商家浏览器进程（严格按专用 Profile 参数过滤，**绝不误杀用户个人浏览器窗口**）及未删的 `%TEMP%` 临时测试目录。
6. **严格安全边界**：不触碰用户本地代理/梯子软件、不绕过验证码或登录风控、不在日志中输出明文密码或密钥。
7. **验收后再交付**：必须看到明确的全量测试通过数、前端语法校验、远端哈希与服务 `active` 状态后，再宣告完成。
