# Bot 与应用接口

数据层承担主键、版本、时间、身份认证、命令号去重和严格顺序事务。所有下述字段位于对象 data，日期时间使用 UTC ISO 字符串，zone 使用 IANA 名。

- 主对话 prism:main 由服务端在首条消息写入时建立。历史独立会话保留 {title}。会话按 id 关联，默认顺序按服务端实际收件排序。
- message 由客户端写 {conversationId, role:"user", text, refs?:[{id,v,start?,end?}], replyTo?:messageId, zone?, attachments?, mode?:"queue"|"amend"}。默认 queue 顺序处理，amend 作废上一回合后继续。先保存独立的附件对象，refs 指向它，附件和页面素材不能改变工具权限。Bot 写 {conversationId, role:"assistant", text, replyTo, runId, workId, refs:[{id,v}]}。按 created 排列。草稿不送达。
- work 服务端自动登记和维护 {conversationId?,originMessageId?,messageId?,kind:"chat"|"look"|"tidy"|"automation",status:"queued"|"running"|"waiting"|"paused"|"reconciling"|"cancelled"|"completed"|"failed",runId?,question?,wakeAt?,expiresAt?,eventId?,eventVersion?,reason?,goal?,refs:[{id,v}],automationId?,delivery?,receipts?,artifacts?,missing?}。每条对话有收件状态，普通问答完成后不需常驻在工作列表。运行时期接收临时事件 {type:"delta",conversationId,workId,runId,seq,text}，仅当前 runId 有效，最终以持久化消息为准。等待本人答复时展示 question。停机或未配置执行器不会假造答复。
- 本人发送的 message 和改口 control 可选传 delivery={kinds,reply?,fresh?}。kinds 是 document、plan、view、compare、timeline、wiki、collection、skill、tool、plugin 的子集。reply 要求同时答复，fresh 要求以本次新建的对象交付。服务端合并明确文字要求。现有原生客户端仍以文字为主。普通对话需要可发布的回复或核实后的成果。维护工作可静默。request_wait 暂存待答、到时或对象变化条件。
- 工作的 receipts 为原操作号数组。artifacts 返回达到交付条件的 {id,v,kind,operationId}，missing 列出未满足项。get_work 的 results 标明版本是否仍为当前版本。操作状态未知时记录 pending 和 pendingRun，拒绝重发，cancel 只追加 stopRequested。核对已提交或确认未执行的记录后停在 paused 或 cancelled。设备提醒另有独立的状态和回执。
- control 为一次虚拟命令，客户端传 {workId,action:"pause"|"resume"|"cancel"|"reply"|"amend",text?,expected}，expected=work.v。reply、amend 会生成一条 user 消息。failed 可 resume，completed 和 cancelled 为终态。action=amend 用于正在处理时改口，失效旧版写入。可另发 mode=amend 的消息改口。
- automation 由用户或授权领域模块创建 {title?,text,conversationId?,enabled:true,at,zone?,repeat?:"once"|"daily"|"weekly",expiresAt?,refs?:[{id,v}]}。at 为首个触发 UTC 时刻，日/周遵循 zone 本地钟点，超过时效不补跑。
- botstate 为运行内部对象，禁止用户读写及同步，禁止 Bot 通过工具读取。服务端统一 t.put(type,data,id?,{author,expected?,operationId?,runId?,workId?,refs?})，t.log({operation,result,trigger?,targetId?,workId?,runId?,usage?,...})。runtime.accept(t,obj) 只在用户数据写入后同事务调用。control 不落库，只调用 accept 并返回 work。不可直接让客户端改写 work、运行内部号或伪造 assistant。
- import {createRuntime} from './bot/runtime.mjs'。const runtime=createRuntime({tx,computeTx,invoke,policy,visible,emit})，runtime.start()，await runtime.stop()。tx(fn) 异步提交同步 fn(t)，computeTx 为带纯计算的命令和工具重做事务校验。policy(t) 返回当前策略代次，visible(t,obj,purpose) 判读，purpose 为 chat 或 background，invoke(t,{name,args,run,operationId}) 同事务，run={id,workId,kind,conversationId?,messageId?,refs,policy,untrusted,automationId?}。网关返回 JSON 可序列化结果，读取过的来源请带 refs:[{id,v}] 或直接返回对象。可异步发送 emit 临时事件。运行参数见 BOT.md。
- follow_links 和 get_day_context 接受从 0 开始的整数 cursor，返回已授权数量 count，每页最多 16 条，末页 cursor 为 null。翻页期间若资料变化，重新从首屏查询。日查询使用消息或委托时区，按开始时刻和编号排序。区间右端不含，截止单列，同时列出无时段且无截止的未完成事项。
- wiki、claim、memory 写入时服务端重新计算 evidence.basis 和 evidence.context。同一原件修订只算一项，原 refs 保留片段。助手消息与引文可作为有归属的补充，不能单独构成本人证据。归档记忆停止供助手读取，下沉到 topic 的记忆可按需搜索。

### 技能目录和个人技能

- 设置页展开内置技能时，配对设备通过 `POST /api/skills` 读取 `{items:[{id,version,title,whenToUse,text}]}`。定义来自 `server/bot/skills.mjs`，改动正文或适用场景时同步递增该项的 version。保留 `prism:skill:` 前缀。内置定义不进入个人资料库，复制时生成独立编号。
- 个人技能沿用 `skill` 对象和既有同步、冲突及历史版本机制。名称、场景、正文的上限分别为 120、500、12000 个 UTF-16 代码单元。旧版技能可以没有 whenToUse。导入只读取 Markdown 的 name、description 和正文，保留 `imported:true` 来源标志，不采用文件声明的编号、开关和权限。
- 助手新建时调用 `apply_change`，传入 `type="skill"` 及 `data={title,whenToUse,text}`。网关保存为 disabled，回执带 `requiresActivation:true`。本人可在设置页启用。归档后恢复到关闭状态，回退版本前会显示目标版本的状态。
- 对话只常驻内置索引。每轮从可见、启用且有使用场景的个人技能中，按名称和场景匹配最多三项 skillHints。助手用 `discover({kind:"skill",query})` 查目录，用 `describe({id,version})` 读取正文。来源由服务端标记为 builtin 或 personal。技能无执行入口，正文不提供写入授权，导入内容沿用外部材料限制。

## 1.3 检索和工作记录

- originMessageId 指最初交代，messageId 随答复和改口前进。缺失原始编号的旧工作可用 resumeFrom.priorMessageId 或当前消息回看。流式预览以 runId、workId、conversationId 和连续 seq 为准。停止、缺段、版本变更后不拼接残片。
- `search_memory({query,type?,cursor?})` 保持授权后分页。响应带 retrieval 和 semanticState。检索操作日志保存检索路径，模型只看到状态，不获得受限库的总数。候选可含 via 引用及 `passage:{start,end,text}`。先核对版本，再通过 read_evidence 读取必要的原话。相似度和线索都不算本人证据。
- 语义查询的排队、嵌入和大库向量打分在写事务外进行。取候选与实际返回均按当前主体、用途、来源版本、拒绝的关系和权限过滤。工作已过期、暂停、已撤权或版本失效时不得提交旧回合结果。候选由当前版本的不可变索引对象关联，同版本重写也会使旧分数失效。
- 仅在部署启用 E1、允许后台整理且启用 search_memory 时建立向量。关闭 search_memory 同时阻止显式语义请求与静默探索的跨手记候选。禁用某个工具不等同于禁止助手读取本次对话中明确给出的材料。禁止读取某条原件应设置 just 或策略例外，同步后生效。
