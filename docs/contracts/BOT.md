# Prism Bot 运行、验证与接续

1.3.0-dev 配套服务的 Runtime 修订，2026-12-27 UTC。保留 1.1.0-dev 的部署协议和独立执行器。数据接口见 [Bot 与应用](BOT-CONTRACT.md)，宿主领域见 [应用协议](CONTRACT.md)。此实现不需要安装 Orca、连接 Orca 或提供 Orca 身份。

## 启用与停用

**已部署的 Oracle 实例**使用 VPS 原有 Codex 0.180.0 的模型配置和授权，同版本独立执行器已通过主对话测试。经仅内部网络、专用 Unix 套接字和本机代理访问 Sub2API，无需新的密钥。配置更新由该主机的部署工具显式同步。下面的独立安装、网络和密钥说明针对默认 Compose。

先按部署说明初始化主库、删除记录和备份密钥。下列命令从 generation 目录执行，适用于已经加载 ARM64 镜像的用户。把为这台服务单独准备的 OpenAI API 密钥写入受保护的 .secrets/model，文件没有多余的引号，不要写进命令历史、镜像或 Git。确认该密钥授权的模型可用，显式设置 PRISM_CODEX_MODEL。用户允许的手记和聊天原文可能随请求发给所选模型服务并计费。

```sh
export PRISM_RUNNER_URL=http://codex-runner:8321
export PRISM_CODEX_MODEL='在此填写已获准的模型名'
docker compose --profile agent up -d --no-build
curl -fsS http://127.0.0.1:7421/healthz
```

健康接口的 bot 为真表示内部执行器可达且已提供密钥。第一次实际回答才会验证模型权限、网络和计费。密钥更换后重建 codex-runner 容器。健康暂时失败时，消息保留在主库。模型拒绝或推理失败时，可从对话的工作面板继续或停止。停止计算不撤回已经生效的操作，请从活动核对回执及可撤销范围。

停用前可先在对话里停止不想继续的工作。运行下列命令使主服务不再连接执行器，之后无需模型即可记录、阅读和同步。此前已排队的请求会保留，重新启用执行器后继续。若 .env 中有相同变量，也应更新它。

```sh
docker compose --profile agent stop codex-runner
PRISM_RUNNER_URL='' docker compose up -d --no-build core
```

## 组成与隔离

| 路径 | 职责 |
|---|---|
| bot/work.mjs | 用户写入同一事务登记工作。会话序号、版本、改口、暂停与答复、时间和事件等待、自动化期次、租约回收。等待保留条件后释放计算。 |
| bot/runtime.mjs | 交互优先，默认至多两项运行、一项后台。每次调用和最终发布重新检查工作版本、租约、来源和策略。操作号由宿主产生。待答、已生效变更与最后回答分别落库。 |
| bot/context.mjs | 常驻身份、可改的 Soul 和精简工具声明。每轮重算当前页面、工作、有效记忆、选段和表述时间。工具、技能和插件按需发现。清单按版本比较，只有发布时推进送达状态。 |
| bot/receipts.mjs、bot/delivery.mjs | 归集工作回执，核对写入日志及目标修订。区分对话回复、成果、等待和静默维护。 |
| bot/handoff.mjs、bot/recall.mjs | 交接原话位置、目标、否定、改口和待交付项。按相关度、线索、反例和时间选择检索材料。 |
| core/visibility.mjs、core/projections.mjs | 每次读取前核对来源与权限。提交后更新活动工作、委托期次和对象类型索引，重开后从主库重建。 |
| bot/client.mjs、bot/runner.mjs | 核心通过内部 HTTP 发送回合。执行器返回 NDJSON 文本、一次性工具请求句柄和最终结果，核心主动回传工具结果，执行器没有数据库连接、设备密钥或核心管理令牌。 |
| bot/codex.mjs | 以固定的 Codex CLI 0.180.0 运行 app-server，标准输入输出协议。要求 thread/start 回报 isolatedDynamicTools=true 且接收方匹配才送入资料。临时线程无环境、无默认工具、无用户目录挂载。 |
| core/gateway.mjs、core/decision.mjs | 同一领域层过滤和提交。只凭模型文字不能写入本人决定。可执行计算放入无主机回调的 QuickJS 环境，按版本描述和调用。 |
| core/search.mjs | 可选公开查询独立投递，查词和确切网址留活动记录。外部材料会在当前及后续话题交接中打标，限制持久记忆、技能和执行。若未配置搜索则不给模型开放这一能力。 |

runner 容器使用普通用户、只读根文件系统、受限 tmpfs 和最小启动变量。推理使用 Responses 协议，凭据由 OPENAI_API_KEY_FILE 提供。默认接收方为 OpenAI。自管路由可在 runner 容器显式设置 PRISM_CODEX_BASE_URL、PRISM_CODEX_REASONING_EFFORT。只接受 HTTPS 或本机回环地址，拒绝内嵌凭据、参数和片段，错误时不切换接收方。PRISM_RUNNER_SECRET_FILE 由两个服务共享，至少 32 字符。8321 仅绑定容器内部网络，切勿公开。模型会话没有直接上网、终端或 MCP 通道。默认 Compose 的执行器有模型网络出口，Oracle 用专用套接字替代该出口。

空闲会话在执行器内存保留约十分钟，最多四个。撤权、过期来源、压缩或不兼容线程触发丢弃。采用不落盘的动态工具专用临时线程，因此无需从磁盘 thread/resume。重启或线程丢失时从主库重建：本人原话与改口、已钉住的引用、近期必要前文、等待条件和回执。默认第 24 回合后换线程；旧原件可继续检索。上下文只带相关材料，工具页、片段和记忆索引各自控制大小，未设置 Token 硬上限。用量按 Codex 报告的线程累计值作差，未报告时记为未知，不能从次数推算费用。

日常追加按会话排队。改口先在主库推进工作版本，旧运行失效并中断，从带有原话和改口的新快照重算。执行器也实现带 expectedTurnId 的 turn/steer，协议验证覆盖有效和过期编号。产品里的改口采用安全重算，避免旧写请求借用新授权。每个工作绑定一次执行尝试，租约初值 45 秒。若在副作用提交后失联，恢复时保留回执并暂停核对。等待一次消费。每天、每周的委托用原时区当地钟点去重，错过五分钟启动窗口不补跑。探索和记忆整理每次最多十分钟。

手记入库后默认延迟 20 秒静默探索。本人选择「禁止助手读取」的原件不参与分析。探索只开放有限的检索、原文、关系和候选提交能力。必须在同一运行读两端原文才能提交呼应，拒绝按无向端点抑制。凌晨 03:00 UTC 这一小时内，若有活跃 Bot 记忆，会触发当天一次无工具整理。模型只可提议合并、归档或下沉，宿主核验来源、作者、版本和权限，不改写原话。整理的时间、窗口、页数和线程轮次仍属测量初值。

### 交付与恢复

工作进入下一状态时，在同一事务从执行租约转存已提交操作号。改变要求保留此前回执，原稿不会自动满足新的交付条件。对话没有可发布的回复或相应成果时暂停。对明确的多项交付逐项核对工作号、操作日志、目标修订、可见范围和成果类型。本人手改或撤销后，旧回执仍是历史记录。新建请求保护原有同类成果。自然语言识别采用有限的中英文词句规则，调用方也可在本人消息中传入结构化要求。校验涵盖是否交付指定种类和有效版本，内容质量仍须本人判断。

领域变更和活动记录在同一事务提交。执行器未收到工具答复时，按原操作号查已确认结果。网关明确报告结果未知会进入 reconciling，停止请求立即阻断后续动作，核对操作号和工作归属后暂停或结束。当前没有接入通用外部写入服务，模拟对账不代表外部服务已具备撤回能力。恢复备份时先取出已确认回执，再清理模型缓存。失效的等待目标暂停，已过截止时间的等待结束。委托错过有效窗口会记录最近一次错过的期次，队列积压也会在领取前重查时效。

日常对话默认 180 秒无有效进展即暂停。非空文本增量或首次成功的不同工具请求可推进计时，续租、重复请求和拒绝不会。执行器忽略取消时释放本地运行位置，旧回合的文字与写入仍须通过版本校验。结束与中止活动保存 queueMs、firstResultMs、firstDeltaMs、elapsedMs、denials 和 duplicates，未观测到的首段时间保留为空。计时不记录正文。

### 交接与检索

换线程时附上有效的历史原话片段、固定资料、未完成工作和部分近期回执。交接索引按类别保存至多 21 个片段的位置，每个片段展示最多 200 个 Unicode 码点。分类只帮助回看，不能授予行动权限。旧模型输出、引文和导入内容不足以独立支持本人事实。停用记忆同时退出常驻材料、工具、关联、集合与间接引用，仍保留给本人查看。

检索先过滤权限，再按标题、正文、反例、词频、中文双字片段、获准线索与语义候选排序。静默探索的 16 个位置先给线索与语义候选各至多 4 个，其余兼顾字词、近期、跨月、未答问题和相反经历。关系和线索只指向仍有效的原件版本。只有模型实际读取两端原件并通过网关检查，才可登记待本人核对的关系。

### E1 自管语义索引

[可选编排](deploy/embedding.yaml) 为 PostgreSQL 核心设置 `PRISM_LOCAL_EMBEDDING=e1`。E1 单独运行在内部网络，只读挂载已校验的 Qwen3-Embedding-0.6B-Q8_0.gguf。它不持有个人库口令、设备令牌或模型密钥。获准的纯文本片段和主动查询会进入本机 E1。聊天模型仍可接收按原权限选中的材料。E1 不处理照片、文件本体、聊天全文或本机草稿。

- 资料分块最多 460 字节，优先在句末截断，切分时相邻片段重叠 18 个码点。每条最多 32 段。超长正文从首段到末段等距取样，未选中的段落仍可按文字查找。每个片段验证 1024 维、归一化、返回次序和数值，再以独立比例量化为 int8。持久键为 `vector/<id>`，保存模型与格式标识、版本、文本摘要、偏移和量化向量。未同步这些派生行。
- 重开时逐行解码落盘的向量。索引正式可用前核验模型、版本、摘要和当前授权，只复用仍有效的片段。新资料优先，连续三条后推进旧库回填。交互查询优先于下一段后台计算，默认等待 3.5 秒，超时或故障退回文字与线索。失败后退避，正常退出等待在途片段。模型计算不能持有写队列。
- 精确扫描获准的当前向量，按每份资料最相似的片段计分。达到 512 条后，主动检索在事务外分批计算文字特征和向量相似度。最后复核版本、过滤范围与权限。原件顺序或身份有变化时不复用原分数。只给前 32 个通过阈值的语义候选加权，现有文字和线索结果仍可翻页。精确文字出现在未取样的长文中段时，优先给出原词附近最多 180 个码点的片段，避免语义近邻指向同篇其他位置。相似不保证相关，也不保证内容真实。索引尚未完成或没有命中，不能推断本人未记录过。
- 关闭后台整理或 search_memory、限制来源、停用记忆、改写或删除时，在原事务清除失效向量。重新授权按当前状态补建。旧备份仍可能含旧向量，和正文使用同样的备份与恢复保护。自管模型的选择不会改变对聊天执行器或公开检索的授权。

服务将 QuickJS 纯计算放在独立工作线程里。服务只传入函数与参数，计算前后的短事务分别校验授权、工作和定义版本。校验过程若发生冲突，丢弃未提交写入。脚本限时 120 毫秒，单次输入和输出各至多 64 KiB。生产服务以外的同步领域单测可直接调用隔离计算。

### 手记与执行依据

当次写入时，两端都在本机提取明确的日期、时间和行动。服务端的 [clauses.mjs](bot/clauses.mjs) 和 [decision.mjs](core/decision.mjs) 使用与客户端相同的原件号、修订号和 Unicode 码点起止位置。对已登记的时段只核对原事项，手改、取消或删除后不补建。本人明确写成「待办：…」「长期方向：…」等格式时，模型可以选择对应分句。标题按原句提取，模型传入的新标题、时间、提醒等无效。完全未定时间的事项也可经「活动」撤销。来源在修改或清除后按版本校验。

此能力只在最近一天、首版、无外来材料的直接手记中按需声明。当前只接受长度不超过 3000 个 UTF-16 代码单元的输入，保证发给模型的原文足够核对。出现改口、含混语句、引用、补记或历史导入时不授予这种登记依据。可在使用范围中关闭 record_decision，停用 prism:decision、apply_change 或后台整理时也不开放。客户端离线识别由「只记着」和摘录等标志单独控制。这里采用了保守的中文识别规则，模型不能提出任意执行授权。[端到端回归](tests/record-decisions.test.mjs) 用真实 Store、HTTP、SQLite 服务和替身执行器验证去重、手改与撤销。

### 单次计算与外部来源

临时计算可发现 prism:calculate。输入只包含纯函数和 JSON 参数。每次调用使用新的隔离环境，返回结果后释放，不注册扩展，活动中保留调用记录。需要长期复用的工具走带样例的版本化发布。读取过外部材料的会话不允许临时执行新代码。此时公开检索只接受本人当前消息中出现过的连续词句，打开地址仍须与原网址完全一致。普通搜索词仍有可能包含隐私。

## Orca 取舍

本地阅读基线为 stablyai/orca 提交 97104cde7a37b7c92905f702ed5da9472594e28d，版本 1.4.214。保留 MIT 声明 [LICENSE.orca](bot/LICENSE.orca)，版权归 Lovecast Inc.。固定快照与旧试验的来历可读 [上游研究](../docs/research/orca/source.md)。没有运行时或构建时上游依赖。

| 上游路径（src 下） | Prism 决定 |
|---|---|
| shared/concurrency/keyed-serialized-operations.ts | 直接移植 runKeyedSerializedOperation 到 bot/orca.mjs，移除 TS 类型。按运行串行工具回执、按执行器串行短时打开线程。登记消息由数据库短事务和序号负责。 |
| shared/bot-quiet-result.ts | 移植静默整句识别和正则，省略 Markdown 拆块依赖。 |
| main/bots/turns/bot-turn-lists.ts | 移植 listUpdate 及摘要算法，区分空列表与未读取。按记忆、页面、工作分别比较。仅依赖 Node 内建 crypto。 |
| main/codex/structured/prompts/codex-read-only-thread-config.ts | 移植回复专用的关闭项，在临时隔离线程中关闭插件、网络搜索和内置工具。 |
| main/bots/chats/bot-structured-session-wiring.ts、main/codex/structured/threads、main/codex/structured/turns | 复刻握手、线程复用、定向补充、取消和授权复核。去掉桌面宿主、连接器与工作区依赖。 |
| main/bots/turns/bot-preamble.ts、bot-turn-context.ts、main/bots/tool-relay/bot-tool-relay-grants.ts | 复刻分层、投递确认、压缩失效和权限代次。工具以本次运行和一次性请求号限定。 |
| main/automations/automation-trigger-runs.ts、main/bots/automations/bot-waits.ts | 复刻单次触发受理、过期和事件等待。用主库事务、期次和版本代替上游任务服务。 |
| main/bots/look-around/bot-look-around-prompt.ts、main/bots/soul-memory/bot-memory-tidy-up-ops-prompt.ts、bot-memory-readd-guard.ts | 复刻静默探索、拒绝抑制和按编号提交整理差异。本人资料与候选知识由 Prism 自行维护。 |

## 复测与证据

从 generation 目录运行。Windows 上 PRISM_CODEX_BIN 必须指向版本匹配的 npm 包内原生 codex.exe，不能用 .cmd 或 .ps1 包装器。协议测试以临时目录、虚构密钥、仅回环的响应服务运行。真实模型测试单独显式启用，全程只使用随机端口、独立内存库和脚本内合成材料，CLI 读取其自身已有登录，Prism 不读取或复制用户凭据。测试脚本会向你选定的提供方发出计费请求，不接入个人库。

```sh
node --test bot-tests/runtime.test.mjs
node bot-tests/protocol.mjs
# 仅在需要验证实际模型时逐条执行，先设置 PRISM_TEST_CLI_PROVIDER 为已授权的 CLI provider id
export PRISM_SYNTHETIC_MODEL_TEST=1
node bot-tests/live.mjs
node bot-tests/live-core.mjs
node bot-tests/live-echo.mjs
node bot-tests/live-wiki.mjs
node bot-tests/live-extension.mjs
```

[证据目录](evidence/bot) 分开记录协议和实际模型结果。实际模型由本机官方 CLI 中已配置的 custom 提供方报告为 gpt-6.3-astra。只有本组合成任务采用该配置。没有用真实个人数据、用户的自托管机器或生产 API 密钥进行验证。直接 OpenAI 登录路径在本机首次测试超时，未据此认定直连畅通。

| 记录 | 实测 |
|---|---|
| windows.jsonl、amd64.jsonl、arm64.jsonl | Windows 与 Docker Linux 两架构的真实 CLI。接收端只看见唯一声明的动态工具，收到回环测试授权，完成随机工具回执、定向 steer、旧编号拒绝、中断和丢弃。ARM64 使用 QEMU，容器断网。Linux CLI 报告 PATH 找不到 bubblewrap，当前动态模式未提供 shell。 |
| live.jsonl | 以中文请求随机编号，工具只返回新生成的随机值。续轮在同一线程答对末三位。 |
| live-core.jsonl | 真实 HTTP 配对、同步、工具与主库。模型自行查找陶艺手记、核对原文和关联，生成一份编号和来源均正确的文档草案、一条答复，没有提醒或日程。 |
| live-echo.jsonl | 三条跨月材料，疑问和后来经历用词不同。唯一候选对应正确，跳过同词书名干扰。保存一条记忆线索，零聊天。本人拒绝后修改经历再次运行，零候选。没有强制这个案例生成 Wiki。 |
| live-wiki-before.jsonl、live-wiki.jsonl | 首轮三篇资料齐全，反例字段缺失。修正工具参数说明和写入校验后复测，Wiki 来源三条均匹配，例外单独落入 exception。 |
| live-extension.jsonl | 自主创建手冲日志类型、集合、表格、记录和计算插件。经宿主隔离验证，模型继续发现、读取和实际调用插件，独立复算 240 ÷ 15 得 16。一次目录调用被拒后自行继续。 |

这些是小样本功能验证。大规模跨期召回率、多日真实使用的打扰率、长历史换线程的决定保留率、物理 ARM64 的耐久性与用量仍待测。1.3 增加本机语义索引，复验方法见 [本轮验收](ASSISTANT-ACCEPTANCE.md)。未声明可收回此前已经发给模型服务商的内容。

### 独立构建

联网构建可用 docker compose --profile agent build codex-runner。离线复现本次交付时，准备 node:24-bookworm-slim 对应平台镜像与 npm 包 @openai/codex@0.180.0-linux-arm64 或 @openai/codex@0.180.0-linux-x64。镜像内 Codex CLI 许可为 Apache-2.0。脚本核验固定包的 SHA-512、仅提取原生 CLI，并在断网容器中跑回环测试。不要挂载个人主目录。

```sh
python bot-tests/build-runner.py arm64 openai-codex-0.180.0-linux-arm64.tgz --export
python bot-tests/build-runner.py amd64 openai-codex-0.180.0-linux-x64.tgz
docker image load -i dist/prism-codex-arm64.tar.gz
```

已打包 ARM64 镜像名 prism-codex:1-dev，AMD64 本地验证标记为 prism-codex:1-dev-amd64。更换 CLI 版本先重新导出 app-server 协议并核验隔离确认与模型工具清单，勿降级到开放宿主工具的运行方式。
