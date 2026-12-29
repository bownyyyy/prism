# Prism 1.3.0-dev 协议

ESM，import {store} from './store.js'。await store.init() 后 store.subscribe(()=>...) 返回注销函数，每次持久变化（含流）通知，勿打断输入。store.list(type?)、store.get(id)、store.history(id) 同步，list 按 updated 倒序，history 版本降序。对象 {id,type,v,data,created,updated,author:'user'|'bot'|'system',local?:true,deleted?:true,refs?:[{id,v,start?,end?}]}。ISO UTC 时间字符串（date 单独 YYYY-MM-DD，zone IANA）。id 允许英文数字 : _ . -。手记为 record。所有变更方法 async 失败 throw Error 中文，保存返回对象。数据完整替换，编辑时保留不认识字段。

- store.save(type,data,id?,{local?,expected?,refs?}?)，store.batch([{type,data,id?,expected?,local?,refs?}]) 原子操作返回对象数组，store.remove(id)，store.purge(id) 彻底删除，store.undo(operationId)，store.activities() 同步返回 [{id,operationId,at,operation,trigger,result,author,targetId,type,before,after,workId?,runId?,usage?,undoable}] 版本均数字。
- store.draft(key) 同步读取草稿；await store.setDraft(key,value) null 删除。store.status 同步 {connected,paired,url,pending,deviceId,error,bot:boolean,conflicts:[{id,local,remote}]}，store.resolve(id,'local'|'remote'|data)，store.pair(url,code,name), store.sync(), store.devices() 异步返回 [{id,name,revoked}], store.revoke(id), store.invite() 返回一次性字符串。store.export() 同步返回可序列化个人数据（不含密钥）。原生桥 ./native.js 由 native 负责。
- record {text,title?,photo?:dataURL,photos?:dataURL[],just?:boolean,occurred?,expressed?,zone?,quote?,source?} 首次写自动解析明确安排。action {title,start?,end?,deadline?,zone?,done?:boolean,completed?,fixed?,directionId?,preparationFor?,widget?:boolean,sourceClause?}，direction {title,text?,photo?,widget?}，stage {directionId,title,text?,start?,end?}。store.remind(id,at) 预约 ISO 时间；store.cancelReminder(reminderId)；reminder {targetId,deviceId,at,status}。store.plan(date) 同步返回从现在重排的 [{id,v,title,start,end}]，store.adopt(slots) 确认采用。
- relation {from,to,kind:'related_to'|'answers'|'supports'|'contradicts'|'references'|...,status:'candidate'|'accepted'|'rejected',reason?,refs?:[{id,v,start?,end?}]} from to 字符串 id，拒绝改 status。topic {title,text?,members?:id[]}，wiki/claim/memory {title,text,topicId?,exception?,refs:[{id,v}],status?}，question/answer/experience/method/understanding {title?,text,refs?,questionId?}，soul 单例 id=soul {text,name?}，称呼限 24 个 Unicode 码点，不接受换行和控制字符。policy 单例 id=policy {background?:boolean,disabledTools?:string[],rules:[{id?:对象id,type?:类型,collectionId?,from?,to?,mode:'denied'|'no_analysis'|'read_only'}]}。store.timeline(dimension,from?,to?,type?) 返回 [{at,object}] 维度 created/updated/occurred/expressed/start/deadline/completed/validFrom。
- schema {title,fields:[{id,label,type:'text'|'number'|'date'|'boolean'|'enum'|'ref'|'media',required?,options?:string[]}]}，实例 type=entry {schemaId,schemaVersion,values:{字段id:值},title?,photo?}。collection {title,members?:id[],schemaId?,query?:{type?,where?:{字段:值},sort?,desc?},color?}。view {title,collectionId,kind:'list'|'table'|'gallery'|'timeline'|'calendar'|'board'|'map'|'graph'|'document'|'compare'|'chart'|'form',fields?:string[],group?,color?}。store.query(collectionId) 同步返回对象数组。所有扩展 schema/collection/view/skill/tool/plugin/automation 均有可选 status:'active'|'disabled'|'archived'，默认 active，可查看、保存新版本，store.rollback(id,v)。
- conversation {title}，message {conversationId,role:'user'|'assistant',text,refs?,photo?,zone?}，store.streams 同步 {会话id:字符串}。控制通过 store.save('control',{workId,action:'pause'|'resume'|'cancel'|'reply'|'amend',text?,expected})，其余见 BOT-CONTRACT.md。artifact {conversationId,workId?,title,text,kind:'document'|'plan'|'view',slots?:[{title,start,end,id?,v?}],viewId?,refs?,status?}。store.adopt(slots,artifactId?)。

## 1.3 配对设备接口

以下请求均使用 HTTPS、JSON 和设备 Bearer 令牌。旧端可继续使用原协议。仅管理员凭证不能读取原件或查询资料。未经配对返回 403。设备的助手读取权限和本人查阅本人资料的权限分别判断。

| 请求 | 请求体与语义 | 响应与核对 |
| --- | --- | --- |
| `POST /api/sync` | `{cursor,command?,projection?,activity?,purgeAfter?}`。省略 projection 获取完整历史，`heads-v1` 只取当前修订和活动。可加 `activity:"work-recent-v1"` 保留全部任务记录与游标最新的 64 条活动。 | `{cursor,more,rows,purges,purgeAfter?,morePurges?,bot,semantic,receipt?,conflict?,reason?}`。以响应游标继续，不用行数推算。完整模式每页最多 150 行，当前版本模式最多 600 行。约 3 MiB 后换页，单个大对象可单独返回。 |
| `POST /api/media` | `{id,v}`。必须是本人可见的当前手记、消息、附件或成果。 | `{id,v,photo?,photos?,files?}`。按需取同一修订的全部媒体。当前版本页中的 `deferred:{images,files}` 表示数量，省略的字段不可当作空值写回。过期、移除或版本不一致须重新同步。 |
| `POST /api/recall` | `{query}`。本人主动查询，去空后非空且原输入不超过 1200 个 UTF-16 单元。 | `{items,more,retrieval,semantic}`。最多 32 项 `{id,v,match,passage?:{start,end}}`，match 为 lexical、hint、semantic 或 hybrid。没有正文、向量或附件。more 表示可缩小范围再查询。 |

- 新设备首次传空串 `purgeAfter`，以后原样带回已提交的进度。服务器按当前个人库和删除顺序校验这段前缀。进度未知或不匹配时从头重放，分批发送，每批最多 512 条。省略此参数的旧端始终收到全部标记。该进度只用于减少重传，不是身份凭据或备份删除日志的替代品。
- `morePurges` 为真时先发送删除标记，`rows` 为空，`cursor` 不变，`more` 仍为真。客户端将标记、清理、进度、数据和游标放入同一本地事务，继续使用响应进度收取剩余各页。全部收完再上传离线队列。重新配对或接到旧服务器未带进度的完整列表时重置进度。手机收到未处理的删除且先前持有远端资料时，先清空旧投影，再从正文游标 0 重新同步，删除进度保留。
- 检索按当前权限和当前版本选手记。客户端再次核对编号与版本，仅在本机打开同版原件。片段按 Unicode 码点左闭右开。纯文字匹配也可以带位置。能在正文定位查询原词时优先使用该处，长文中未选入语义索引的段落仍然参与文字查找。retrieval 为 hybrid 表示本次确实取得查询向量，单条结果可能来自文字或已有线索。lexical 表示本次只用文字和线索。输入框的普通过滤留在设备。
- semantic 包含 state、ready、total、partial。状态可为 disabled、indexing、ready、partial 或 unavailable。数量按可建索引的对象计，partial 是 ready 里仅覆盖部分正文的对象数。后台更新不推进用户同步游标。关闭后台整理或 search_memory 后清除相应向量。
- `edit_record_text` 是同步命令中的虚拟类型。需传目标 id、expected、operationId 和 `data:{text,just}`。服务端核对版本，原样保留其余字段及附件，正常生成 record 新版。服务器拒绝此命令时不得降级成缺少媒体的整条替换。手机另限制本地普通活动缓存为最近 64 条，活动页展示最近 40 条，任务回执单独保留。手机当前版本投影不提供完整历史和离线旧附件，切换到完整投影时应从头重取。
- 主对话键为 `prism:main`。任务控制的 expected 使用 work.v，提交中的同一任务不可重复控制。答复与改口按任务、版本、动作分别保存本机草稿。新版问题不会自动填入旧版回答。过期提交保留在本机，用户可自行核对并移除。回执只在工作、操作号、对象编号、版本和已提交记录相符时作为当前成果展示。

