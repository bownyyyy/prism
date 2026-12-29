# Prism 2.0 双端客户端技术实施方案（Flutter + 差异化原生外壳）

**文档版本**：2.0.0（可执行规格基线）  
**生效日期**：2026 年 12 月 28 日  
**适用范围**：Windows x64 桌面端 + Android（API 26+）移动端完整客户端重构  
**配套视觉原型**：[`docs/next/redesign-2.0/prototypes/prism-v3-01..08.html`](prototypes/)  
**目标读者**：独立接手开发、测试与验收的工程人员及自主编码 Agent

---

## §0 执行摘要、产品原则与硬性约束

### 0.1 背景与目标

Prism 是一款**单用户自托管**的个人记录、知识整理与持续 AI 助手应用。用户将核心服务（PostgreSQL 18 + Node `prism-core` + 隔离 Codex 执行器 + 自托管 E1 向量服务）部署在自己的 ARM64 服务器上，日常通过 Windows 与 Android 客户端交互，支持**完全离线记录、阅读、按字查找、冲突核对，以及联网后的增量同步与连续 AI 协作**。

1.3 阶段采用「Windows 手写无 XAML 的 C# WPF + 捆绑 `node.exe`」与「Android 手写无 Compose 的 Java Views + 独立 `Library.java`」，导致两大结构性瓶颈：
1. 界面视觉与信息架构缺乏层次感，色彩几乎全绿且不可定制；
2. 双端各自维护界面与数据逻辑，造成严重的跨端功能漂移（Android 缺失附件、日程试排、完整活动撤销、备份导出、设备管理；双端均未实现 12 种声明式动态视图与完整扩展管理）。

**Prism 2.0 重构目标**：
- 以已审核通过的 **8 张 v3 高保真 HTML 原型**为唯一视觉与交互标准，全面升级两端的视觉品质、空间秩序与操作流畅度；
- 采用 **Flutter + 双端差异化原生外壳 + 纯 Dart 本地领域层 + 极薄原生系统桥（Windows C++/Win32 + Android Kotlin）**，以单套渲染内核和单套领域同步引擎彻底终结双端功能漂移，同时保留甚至超越纯原生的启动速度、低内存占用与平台专属体验；
- **服务端零改动**：完全兼容现行线上 `prism-core` 1.3 HTTP + NDJSON 协议；
- **旧数据零丢失**：内置非破坏性旧加密库迁移器，平滑承接现有 Windows `generation-1` DPAPI 库与 Android `Vault.java` 加密库。

### 0.2 不可违背的产品与体验红线（Guardrails）

任何接手实现的 Agent 在任何阶段都**禁止违背**以下 10 条原则：

1. **命名直白克制**：全应用使用自然日常中文——一级导航固定为 **`今日`**、**`笔记库`**、**`知识图谱`**、**`AI 助手`**、**`设置`**；AI 助手子标签固定为 **`任务`**、**`身份与记忆`**、**`权限与工具`**、**`活动记录`**。严禁引入抽象生造词（如「流、库、脉、枢」等）。
2. **禁用 Material 默认皮肤**：全局关闭 Material 水波纹（`NoSplash.splashFactory`）、禁止使用默认紫色/绿色 Material 3 组件外形、禁止将移动端控件硬拉伸到 Windows 桌面。
3. **严格执行 92 / 5 / 3 色彩预算**：92% 中性灰阶承载空间与正文；5% 严格语义状态色仅用于状态与信号；3% 用户强调色仅用于激活指示条、输入焦点环、进度条、柔和强调胶囊与当前时间点——**绝不允许把整页按钮或背景染成强调色**。
4. **安静规则（Quiet Rules）**：
   - 写作时不插话、不自动补全、不抢焦点，保存后不自动点评；
   - 翻读笔记时，页末至多呈现一条有明确出处的历史呼应（无值得说的直接留白）；
   - 「今日」从现在开始，允许空白，过去未完成项折叠收起且**不标红、不计逾期**；
   - 隔几天回来打开时，**没有未读红点轰炸、没有积压清单、不提离开了多久**；
   - 活动记录页不设未读数、不主动推送通知；
   - 锁屏/桌面通知仅显示通用安全文案（如「到了你约好的时间」），绝不暴露私密正文。
5. **语音优先但不越权**：语音是与打字并重的一等入口（移动端任意页面右下角独立语音球一键呼出；桌面端输入框集成听写），识别文本先入框可改可删，必须由用户主动点「发送」或「存笔记」才提交。
6. **主对话连续性**：日常交流统一落入主对话 `prism:main`，不在首页强迫用户新建或管理多个聊天窗口；历史旧会话按需通过 `Ctrl+H` 或右上角时钟查阅。
7. **隐私与「仅本机」隔离**：标为 `local: true`（「仅本机」）的笔记、未发送草稿绝不上传服务器；标为 `just: true`（「仅记录，不分析」）或被权限规则排除的内容绝不发送给助手分析；**桌面与手机小部件仅可读取经明确过滤的今日公开日程快照**。
8. **图谱真实性原则**：知识图谱只呈现有有效来源引用与已确认关系（`status == 'accepted'`）的邻域节点，**严禁根据文本相似度伪造连线**；节点卡片必须采用**完全不透明底色**，禁止底层连线穿透文字。
9. **版本守卫与草稿隔离**：任务控制与答复必须携带 `expected = work.v`；按 `(workId, work.v, action)` 隔离本地草稿，问题更新为新版本时**绝不自动把旧草稿填入新版输入框**。
10. **流式预览临时性**：`/api/events` 收到的 `delta` 文本仅存于内存，严禁写入数据库；发现 `seq` 断号或停止/改口时立即丢弃残片，一切以 `/api/sync` 持久化对象为准。

### 0.3 已锁定的技术栈与工程基线

| 层级 | 选型 | 说明与理由 |
|---|---|---|
| **UI 与应用框架** | **Flutter 3.41+ / Dart 3.11+** | Android 端默认 Impeller 引擎（零着色器卡顿）；Windows 端 Skia + ANGLE/D3D11 硬件加速；单代码库 85%–90% 复用，自带 Widget / Golden 像素级测试 |
| **状态管理** | **Riverpod 2.x (`flutter_riverpod`)** | 强类型、无 BuildContext 耦合、支持细粒度 selector（保障流式 delta 高频刷新不触发整页重绘）、易于单测覆盖 |
| **路由导航** | **GoRouter**（或声明式 `ShellRoute`） | 桌面端左栏持久壳 + 移动端底栏持久壳，支持跨端深链（小部件点「记一句」直达写作/语音输入） |
| **本地数据库** | **`sqlite3`（via `dart:ffi`）+ SQLCipher（AES-256）+ FTS5** | C 级原生读写性能、零 `node.exe` 依赖、原生全文索引（中文 trigram / 分词）、WAL 模式 + 后台 Isolate 解密避免卡顿主线程 |
| **网络与流式传输** | **`dart:io` `HttpClient` / `http`** | 原生支持长连接 HTTPS POST NDJSON 逐行流读取（`utf8.decoder` + `LineSplitter`）、精准超时与取消断开控制 |
| **Windows 原生宿主** | **C++17 / Win32 API（Flutter Windows Runner）** | 原生接管无边框标题栏贴靠（`WM_NCCALCSIZE`/`WM_NCHITTEST`）、DPAPI、单实例 Mutex、DWM 隐私缩略图、任务计划程序 COM、托盘、独立轻量 Win32 桌角小窗 |
| **Android 原生宿主** | **Kotlin（minSdk 26 / targetSdk 35 / compileSdk 36）** | Android Keystore、`AppWidgetProvider`/Glance 桌面小组件、`AlarmManager` 精确闹钟、`SpeechRecognizer`、系统分享接收、`FLAG_SECURE` |
| **设计原型索引** | [`prototypes/prism-v3-01..08.html`](prototypes/) | 8 张高保真交互 HTML 画板，内含精确 CSS Token、布局比例与交互状态 |

---

## §1 整体系统架构

### 1.1 五层分层架构图

```mermaid
flowchart TB
  subgraph L1["L1 · 双端差异化原生外壳 (Adaptive Shell)"]
    WinShell["Windows DesktopShell\n无边框标题栏 · 216↔58px可折侧栏\n多栏拖拽分屏 · 快捷键 · 右键菜单"]
    AndShell["Android MobileShell\nEdge-to-Edge · 悬浮磨砂4标签栏\n右下独立语音球 · 弹簧底表 · IME联动"]
  end

  subgraph L2["L2 · 共享表现层与动态视图内核 (Flutter Widgets)"]
    DS["Prism Design System\n92/5/3 Tokens · 动态换肤 · 排版系统 · 原子组件"]
    Feat["核心业务页面\n今日 · 笔记库 · 集合 · 知识图谱 · AI助手 · 设置"]
    Dyn["12 种声明式动态视图引擎\nList/Table/Gallery/Timeline/Calendar/Board/\nMap/Graph/Document/Compare/Chart/Form"]
  end

  subgraph L3["L3 · 状态与用例编排层 (Riverpod Controllers)"]
    VM["领域 Providers · 流式预览内存槽 · 版本守卫草稿机\n离线队列协调器 · 全局搜索(Ctrl+K)调度器"]
  end

  subgraph L4["L4 · 纯 Dart 本地领域核心 (Background Isolate)"]
    Repo["Repository & Domain Engine\n29类对象投影 · 冲突比对 · 离线日程解析 · 公开日程快照"]
    DB[("加密本地 SQLite\nSQLCipher + FTS5 + 独立附件缓存")]
    Sync["Sync & LiveFeed 引擎\n/api/sync 增量游标 · purgeAfter分批\n/api/events NDJSON流 · /api/media · /api/recall"]
    Mig["LegacyVaultImporter\n一次性无损导入旧 Win/Android 加密库"]
  end

  subgraph L5["L5 · 极薄原生系统桥 (Platform Channels / FFI)"]
    WinNat["Windows C++ Runner\nDPAPI · Win32无边框 · DWM隐私缩略图\nTask Scheduler · 托盘 · 独立Win32桌角小窗"]
    AndNat["Android Kotlin Host\nKeystore · RemoteViews/Glance小组件\nAlarmManager · SpeechRecognizer · Share · FLAG_SECURE"]
  end

  Server["既有自托管 Prism Core Server\nHTTPS JSON + /api/events NDJSON (零改动)"]

  WinShell & AndShell --> Feat
  Feat --> DS & Dyn & VM
  Dyn --> DS
  VM --> Repo
  Repo --> DB & Sync & Mig
  Sync <-->|HTTPS Bearer| Server
  DB & Mig <--> WinNat & AndNat
  Repo -->|仅公开日程快照| WinNat & AndNat
```

### 1.2 线程与 Isolate 并发模型

为保证 Windows 与 Android 在大库（5,000+ 笔记、数百附件）及 AI 高速流式输出下依然保持 **60/120fps 零掉帧**：

1. **UI 主 Isolate**：仅负责 Widget 构建、动画驱动、手势与输入法响应、轻量状态监听。严禁在主 Isolate 执行大 JSON 解析、全库 SQLite 查询、文件 Base64 编解码或加密计算。
2. **Database & Domain Worker Isolate（单常驻后台 Isolate）**：
   - 独占本地 SQLite 写连接（串行事务，消除锁争用）；
   - 承担增量同步合并、`purgeAfter` 批量清理、FTS5 本地检索、离线 Outbox 提交、`LegacyVaultImporter` 导入；
   - 通过强类型 `SendPort` / `ReceivePort` RPC 通道向 UI Isolate 发出增量变更事件（仅推送变更的 `entityIds` 和受影响 `types`，避免全量重查）。
3. **LiveFeed Stream Isolate / Async Reader**：
   - 维护到 `POST /api/events` 的长连接；
   - 收到 `delta` 事件后执行严格序号校验，按 **≤ 33ms（30Hz）节流合并**后推送给 UI 流式预览 Provider，避免逐 Token 触发高频重绘；
   - 收到 `changed` 事件后通知 Sync 引擎拉取增量。
4. **首屏极速启动策略（Progressive Boot）**：
   - 启动第 0–50ms：仅读取轻量的 `app_prefs`（主题、强调色、侧栏折叠态）与未发送草稿 `draft:prism:main`，**立即渲染主壳与可交互输入框**；
   - 启动第 50–250ms：后台 Isolate 异步水合今日日程、主对话最近 30 条消息与未处理任务摘要；
   - 笔记全量列表、图谱邻域与历史活动采用**按页懒加载**，绝不在启动时全量解码历史数据。

---

## §2 目标目录结构与模块划分

### 2.1 工程存放路径

新客户端工程统一创建在仓库内 **`generation/client/`**，与现有 `generation/windows-native/` 和 `generation/android/` 平行隔离，便于对比基准性能与平滑回退。字体直接复用/转换自 `generation/app/fonts/` 及其 OFL 授权文本。

### 2.2 完整目录树规范

```text
generation/client/
├── pubspec.yaml                       # 依赖锁定、字体资源声明、版本 2.0.0-dev
├── analysis_options.yaml              # 严格 Dart Lint 规则（禁止 dynamic 隐式转换）
├── assets/
│   ├── fonts/                         # 从 generation/app/fonts/ 转换的 TTF + OFL 许可
│   │   ├── Gelasio-Italic.ttf
│   │   ├── NotoSerifSC-Medium.ttf
│   │   ├── NotoSerifSC-SemiBold.ttf
│   │   ├── NotoSansSC-Regular.ttf
│   │   ├── NotoSansSC-Medium.ttf
│   │   ├── NotoSansSC-SemiBold.ttf
│   │   └── LICENSES/
│   └── icons/                         # Prism 棱镜几何 SVG 品牌标识
├── lib/
│   ├── main.dart                      # 入口、启动计时埋点、全局错误边界
│   ├── app.dart                       # MaterialApp/WidgetsApp 配置、Theme 装配、Router
│   ├── core/                          # 跨模块基础工具（无 UI 依赖）
│   │   ├── constants.dart             # prism:main、超时、分页阈值、命名常量
│   │   ├── clock.dart                 # 时区(IANA)、UTC ISO 格式化、日光时段划分
│   │   ├── ids.dart                   # 合法 ID 校验([A-Za-z0-9:_.-])、operationId 生成
│   │   └── logger.dart                # 隐私脱敏日志（严禁记录原文/密钥/提示词）
│   ├── design_system/                 # 92/5/3 设计系统（零业务逻辑）
│   │   ├── prism_tokens.dart          # ThemeExtension<PrismTokens> 全量色彩/阴影/圆角令牌
│   │   ├── prism_accents.dart         # 5 套预设强调色 + 自定义 Hex 对比度自适应算法
│   │   ├── prism_typography.dart      # Gelasio / Noto Serif SC / Noto Sans SC / Tabular 排版
│   │   ├── prism_motion.dart          # 动效曲线、时长、弱动画尊重策略
│   │   ├── prism_icons.dart           # 统一 1.65px 线性图标集（CustomPainter/SVG）
│   │   └── components/                # 全局共享原子与复合组件
│   │       ├── prism_pane.dart        # 框架化圆角面板 + 顶栏 + 暗色顶部1px高光
│   │       ├── prism_buttons.dart     # 单色主按钮 / 幽灵按钮 / 柔和胶囊 / 图标按钮
│   │       ├── prism_chips.dart       # 语义状态胶囊 / 筛选标签 / 开关(Switch)
│   │       ├── prism_omnibox.dart     # 语音+发送+存笔记双意图输入器
│   │       ├── daylight_axis.dart     # 垂直/水平日光光谱轴与当前时刻光点
│   │       ├── echo_quote_card.dart   # 暖象牙色历史呼应卡片
│   │       ├── tool_run_summary.dart  # Codex 风格可折叠工具执行摘要条
│   │       ├── schedule_proposal.dart # 虚线草案→实线采纳态日程卡
│   │       └── diff_view.dart         # 并排冲突差异高亮对比器
│   ├── domain/                        # 纯 Dart 领域模型与业务规则（无 Flutter 依赖）
│   │   ├── models/                    # 29 类不可变强类型对象模型 + 保留未知字段(extra)
│   │   │   ├── prism_object.dart      # 基类 {id, type, v, data, extra, created, updated, author, local, deleted, refs}
│   │   │   ├── record.dart            # record / media / deferred
│   │   │   ├── life.dart              # action / direction / stage / reminder / planSlot
│   │   │   ├── knowledge.dart         # relation / topic / wiki / claim / memory / q&a / echo
│   │   │   ├── assistant.dart         # conversation / message / work / artifact / soul / policy / automation
│   │   │   ├── activity.dart          # activity / usage / undoPlan
│   │   │   └── dynamic_ext.dart       # schema / entry / collection / view / skill / tool / plugin
│   │   ├── schedule_parser.dart       # 离线明确安排子句解析（仅时间+动作均明确，源句编号防重）
│   │   ├── schedule_planner.dart      # 本地日程试排计算（从现在起排，保护手改项）
│   │   ├── graph_builder.dart         # 局部邻域构建器（每组≤6近邻、剔除 candidate/rejected/失效版本）
│   │   ├── policy_evaluator.dart      # 客户端本地可见性与只读/禁止分析规则计算
│   │   └── widget_snapshot.dart       # 今日公开日程脱敏快照生成器（最多2项未来安排+1个方向）
│   ├── data/                          # 数据持久化、加密、同步与网络层（运行在 Worker Isolate）
│   │   ├── db/
│   │   │   ├── encrypted_db.dart      # SQLCipher FFI 连接、Schema v2、FTS5 触发器
│   │   │   ├── dao_objects.dart       # 对象头表、历史表、草稿表、Outbox 表、游标表
│   │   │   ├── dao_search.dart        # 本地 FTS5 按字检索 + 匹配片段(Unicode码点偏移)定位
│   │   │   └── media_cache.dart       # 按内容哈希的加密附件文件缓存（LRU 清理）
│   │   ├── migration/
│   │   │   ├── legacy_win_importer.dart  # 读取 generation-1 DPAPI prism.sqlite
│   │   │   └── legacy_and_importer.dart  # 读取 Android Vault.java 分块 AES-GCM prism.sqlite
│   │   ├── network/
│   │   │   ├── api_client.dart        # 9 个 POST /api/* 端点强类型客户端
│   │   │   ├── sync_engine.dart       # 增量游标、purgeAfter分批、edit_record_text、冲突检测
│   │   │   └── live_feed.dart         # /api/events NDJSON 流、seq 校验、断线重连、前台生命周期
│   │   └── worker/
│   │       └── data_worker.dart       # 后台 Isolate 消息总线与状态快照分发
│   ├── platform/                      # 跨平台原生能力抽象接口与通道实现
│   │   ├── platform_bridge.dart       # 统一抽象接口定义
│   │   ├── vault_key_bridge.dart      # DPAPI / Keystore 主密钥封存解封 + 旧库解密回调
│   │   ├── window_bridge.dart         # Windows 窗口控制、单实例唤醒、托盘、DWM 隐私缩略图
│   │   ├── reminder_bridge.dart       # Windows Task Scheduler / Android AlarmManager 提醒登记
│   │   ├── widget_bridge.dart         # 推送公开日程快照给 Win32 桌角小窗 / Android RemoteViews
│   │   └── voice_bridge.dart          # Android SpeechRecognizer / Windows 听写拉起与流式回调
│   ├── shell/                         # 双端自适应外壳与全局浮层
│   │   ├── adaptive_shell.dart        # 按平台与宽度断点选择 DesktopShell / MobileShell
│   │   ├── desktop_shell.dart         # 可折叠左栏(216↔58px) + 框架化工作台 + 标题栏控制
│   │   ├── mobile_shell.dart          # 悬浮磨砂四标签栏 + 独立语音球 + 语音转写底表
│   │   ├── command_palette.dart       # Ctrl+K 全局快速搜索与跳转面板
│   │   └── history_drawer.dart        # Ctrl+H / 顶部时钟 历史会话抽屉
│   └── features/                      # 按业务领域划分的功能页面（共享于双端）
│       ├── today/                     # 01 · 今日（日光时间轴 + 连续助手主对话 + 专注对话切换）
│       ├── notes/                     # 02 · 笔记库（双模检索 + 阅读纸面 + 呼应 + 问助手 + 专注写作）
│       ├── collections/               # 03 · 集合与主题（集合列表、动态表单、扩展管理）
│       ├── dynamic_views/             # 12 种声明式动态视图注册表与组件渲染器
│       │   ├── view_registry.dart     # ViewDefinition 解析、权限/能力校验与降级策略
│       │   └── renderers/             # list/table/gallery/timeline/calendar/board/map/graph/doc/compare/chart/form
│       ├── graph/                     # 04 · 知识图谱（CustomPainter 贝塞尔边 + 不透明节点 + 右侧检查器）
│       ├── assistant/                 # 05 & 06 · AI 助手（任务中心 / 身份与记忆 / 权限与工具 / 活动记录）
│       └── settings/                  # 08 · 设置（外观换肤 / 服务器与设备 / 备份导出 / 同步冲突核对）
├── windows/                           # Flutter C++ Windows 宿主（直接扩展原生能力）
│   └── runner/prism/
│       ├── prism_plugin.h/.cpp        # MethodChannel 注册总入口
│       ├── dpapi_vault.h/.cpp         # CryptProtectData / CryptUnprotectData（支持可选熵）
│       ├── frameless_window.h/.cpp    # WM_NCCALCSIZE / WM_NCHITTEST / Win11 圆角与贴靠
│       ├── privacy_dwm.h/.cpp         # DwmSetIconicThumbnail + 锁屏遮罩
│       ├── single_instance.h/.cpp     # Mutex + open/capture EventWaitHandle
│       ├── task_reminders.h/.cpp      # Task Scheduler COM 封装 + --alarm 轻量托盘气泡模式
│       └── corner_widget.h/.cpp       # 独立极薄 Win32/Direct2D 桌角小窗（<15MB，读公开快照）
├── android/                           # Flutter Kotlin Android 宿主
│   └── app/src/main/kotlin/app/prism/next/
│       ├── MainActivity.kt            # FlutterActivity + MethodChannel + FLAG_SECURE + Share Intent
│       ├── KeystoreBridge.kt          # Keystore AES-GCM 封存 + 兼容读取旧 Vault.java
│       ├── SpeechBridge.kt            # SpeechRecognizer 离线优先听写 + 实时分片回传
│       ├── ReminderAlarm.kt           # AlarmManager 精确闹钟 + 通用文案通知渠道
│       └── AgendaWidgetProvider.kt    # AppWidgetProvider / RemoteViews 桌面小组件
└── test/
    ├── unit/                          # 领域逻辑、协议解析、同步状态机、旧库迁移单测
    ├── widget/                        # 交互行为、版本守卫、安静规则、快捷键测试
    ├── golden/                        # 双主题 × 5 强调色 × 折叠态 × 双端尺寸视觉快照测试
    └── integration/                   # 对接真实 Node prism-core 内存服务的端到端联调测试
```

### 2.3 模块单向依赖约束（强制由 `analysis_options.yaml` 与代码审查把关）

- `design_system/` 只能依赖 `flutter` 与 `core/`，**严禁导入任何 `domain/` 或 `data/`**；
- `domain/` 只能依赖纯 Dart SDK 与 `core/`，**严禁导入 `package:flutter/...`**，确保所有核心业务规则可在毫秒级纯 Dart 单测中验证；
- `features/` 严禁直接实例化 SQLite 或 HTTPClient，所有读写必须经由 Riverpod Controller 调用 `data/worker`；
- `dynamic_views/` 执行的任何写操作必须通过 `CommandDispatcher` 映射为已注册领域命令并携带 `expected_version`，绝不执行服务端下发的任意脚本。

---

## §3 设计系统规范（Design System）

本节所有色值、字阶、圆角与动效均精确提取自已确认的 8 张 v3 原型（[`prototypes/prism-v3-01..08.html`](prototypes/)），实现时须 100% 对齐，**不得擅自改色或替换比例**。

### 3.1 92 / 5 / 3 色彩架构与精确令牌表

#### A. 92% 中性灰阶（表面、文字、分割线与单色主按钮）

| Token 名（Dart 字段） | 浅色模式 (Light) | 深色模式 (Dark) | 用途说明 |
|---|---|---|---|
| `shell` | `#F3F3F1` | `#0B0B0D` | 最底层窗口/左侧边栏/卡片间隙底色 |
| `pane` | `#FFFFFF` | `#131316` | 主工作区圆角框架面板底色（及移动端主底色） |
| `subtle` | `#F7F7F5` | `#1A1A1E` | 次级容器、输入框底色、选中列表项底色 |
| `hover` | `rgba(20, 20, 19, 0.042)` | `rgba(255, 255, 255, 0.055)` | 桌面端悬停反馈底色 |
| `elevated` | `#FFFFFF` | `#1E1E23` | 浮层卡片、日程卡、图谱节点、悬浮底栏（深色叠加顶部 1px 高光） |
| `warm` | `#FAF7F0` | `#1D1A14` | 暖象牙色，专用于「相关旧记录」历史呼应卡片与引文块 |
| `ink1` | `#141413` | `#F2F2F0` | 主文字、标题、重要数值 |
| `ink2` | `#54544F` | `#A1A1A8` | 次要正文、图标默认色、未激活导航文案 |
| `ink3` | `#8C8C86` | `#6C6C75` | 辅助元信息、时间刻度、占位符 |
| `line` | `rgba(20, 20, 19, 0.08)` | `rgba(255, 255, 255, 0.08)` | 默认发丝分割线与面板描边（物理 1px 对齐） |
| `line2` | `rgba(20, 20, 19, 0.15)` | `rgba(255, 255, 255, 0.16)` | 强调边框、输入焦点未激活态、图谱节点边 |
| `primary` | `#171716` | `#F4F4F2` | **单色高对比主按钮**（发送、保存、独立语音球底色） |
| `onPrimary` | `#FAFAFA` | `#111113` | 单色主按钮上的文字与图标 |

> **深色质感细节**：在 Dark 模式下，所有 `pane` 面板顶部叠加 `inset 0 1px 0 rgba(255,255,255,0.04)` 极淡高光边，所有 `elevated` 浮层/节点顶部叠加 `rgba(255,255,255,0.06–0.07)` 镜面微高光，在 Flutter 中使用 `CustomPainter` 或顶边 1px 渐变描边精准复现。

#### B. 5% 严格语义信号色与日光光谱（固定含义，不随用户强调色改变）

| 语义类别 | Token 名 | 浅色主色 / 浅底 / 描边 | 深色主色 / 浅底 / 描边 | 严格适用范围 |
|---|---|---|---|---|
| **需你处理** | `sigNeed` | `#D95F18` / `rgba(217,95,24,.09)` / `rgba(217,95,24,.24)` | `#FB923C` / `rgba(251,146,60,.13)` / `rgba(251,146,60,.28)` | 待答复任务角标、首页顶部待处理横幅、冲突高亮 |
| **进行中** | `sigWork` | `#CA8A04` / `rgba(202,138,4,.10)` | `#FACC15` / `rgba(250,204,21,.13)` | 运行中的后台工作与工具执行脉冲点 |
| **已核验 / 在线** | `sigOk` | `#15803D` / `rgba(21,128,61,.09)` | `#4ADE80` / `rgba(74,222,128,.12)` | 同步在线绿点、已交付核验标识、支持关系边 |
| **等待条件** | `sigWait` | `#4F46E5` / `rgba(79,70,229,.09)` | `#818CF8` / `rgba(129,140,248,.14)` | 定时/事件/设备等待中的任务状态 |
| **矛盾 / 错警** | `sigErr` | `#C23B2B` / **`#FDF3F2`** *(不透明)* / `rgba(194,59,43,.26)` | `#F87171` / **`#241618`** *(不透明)* / `rgba(248,113,113,.30)` | 图谱反例节点（必须不透明底）、权限拒绝标签、错误提示 |
| **引文金线** | `sigQuote` | `#C98C32` | `#DFB063` | 历史呼应与引文左侧 `2px` 竖线、引用关系边 |
| **日光光谱** | `dlDawn / Noon / Gold / Dusk / Night` | `#E5A994` / `#E6D084` / `#E3A54B` / `#D47864` / `#6070A8` | 同左（作为微光点缀，卡片内叠层透明度 ≤ 8%） | 仅用于今日日程日光光轴、品牌棱镜一角与常用集合圆点 |

#### C. 3% 用户可自定义强调色（5 套预设 + 自定义任意 Hex）

| 预设 ID | 中文名 | 浅色 (`acc` / `accSoft` / `accInk`) | 深色 (`acc` / `accSoft` / `accInk`) |
|---|---|---|---|
| `mono` *(默认)* | **默认黑（无彩克制）** | `#18181B` / `rgba(24,24,27,.075)` / `#18181B` | `#E4E4E7` / `rgba(255,255,255,.10)` / `#F4F4F5` |
| `cobalt` | **钴蓝** | `#2563EB` / `rgba(37,99,235,.10)` / `#1D4ED8` | `#60A5FA` / `rgba(96,165,250,.16)` / `#93C5FD` |
| `pine` | **松绿** | `#235C47` / `rgba(35,92,71,.10)` / `#1D4D3B` | `#6FC2A0` / `rgba(111,194,160,.16)` / `#96D7BC` |
| `terra` | **暖橙** | `#B85436` / `rgba(184,84,54,.10)` / `#9A4127` | `#E68A6E` / `rgba(230,138,110,.16)` / `#F0A892` |
| `iris` | **淡紫** | `#6D4FC2` / `rgba(109,79,194,.10)` / `#5B3EB0` | `#A98EF0` / `rgba(169,142,240,.16)` / `#C4B0F7` |

**自定义任意 Hex 颜色推导规则（保证对比度不翻车）**：
- 用户在设置页输入任意 Hex 色值 `baseColor` 时，使用 HSL/HCT 转换生成亮暗双态三元组：
  - **Light**：将亮度钳制在 `L ∈ [0.32, 0.46]` 得到 `acc`，`accInk` 再降 6% 亮度（确保在 `#FFFFFF` 上 WCAG 对比度 `≥ 4.5:1`），`accSoft = acc.withValues(alpha: 0.10)`；
  - **Dark**：将亮度抬升并钳制在 `L ∈ [0.66, 0.76]`、饱和度略微柔和得到 `acc`，`accInk` 再升 8% 亮度（确保在 `#131316` 上对比度 `≥ 4.5:1`），`accSoft = acc.withValues(alpha: 0.16)`。
- **3% 预算白名单（仅允许在以下 7 处使用 `acc` / `accSoft` / `accInk`）**：
  1. 桌面侧边栏激活项左侧 `2.5px` 竖条、移动端底栏激活项底部 `14×2.5px` 指示条；
  2. 输入框与写作光标的激活焦点高亮；
  3. 今日时间轴「现在」时间点圆点与渐隐水平线；
  4. E1 语义索引进度条、语音波形条；
  5. 当前选中筛选胶囊 / 视图切换高亮胶囊（使用 `accSoft + accInk`）；
  6. 知识图谱画布节点悬停描边与「回答」语义连线；
  7. 设置页强调色卡片选中外环。

### 3.2 排版与字体声部规范

| 声部 | 字体族 | 字重 | 规格与用途 | 禁用行为 |
|---|---|---|---|---|
| **品牌字标** | `Gelasio`（斜体） | `400 Italic` | 仅用于 *Prism* 字标（桌面侧栏 `21px`，移动端 `20px`，启动屏 `38px`） | 严禁用于中文或普通正文 |
| **标题与引文** | `Noto Serif SC` | `500 / 600` | 日期主标题 `23px`、阅读页标题 `24px`、专注写作标题 `28px`、卡片小标题 `14–16px`、呼应引文 `16px / 行高 1.75` | **严禁使用 `w300` 极细体**（避免 Windows 100% DPI 灰度抗锯齿发虚） |
| **正文与界面** | `Noto Sans SC` | `400 / 500 / 600` | 阅读正文 **`15–16px / 行高 1.85–1.90`**、写作正文 `16.5px / 行高 1.90`、对话正文 `14–14.5px / 行高 1.72`、导航项 `13.5px`、辅助信息 `11–12px` | 正文行宽桌面端限制 `max-width: 560–650px` 居中阅读 |
| **数字与时间** | `Noto Sans SC` + `FontFeature.tabularFigures()` | `400 / 500 / 600` | 所有时钟、日程时刻、日期序号、Token 用量、索引百分比、列表计数 | 严禁非等宽数字导致时间列抖动 |

> **Windows 100% DPI 清晰度专项规范**：随包转换并内嵌 `generation/app/fonts/` 授权 TTF；所有文字容器对齐整数逻辑像素；正文采用 `#141413` / `#F2F2F0` 高对比色阶并保持至少 `w400`（副标题 `w500`）。

### 3.3 空间网格、圆角、线条与动效令牌

- **框架化间隙**：桌面主工作区面板外边距与分栏间距统一为 **`7px`**（侧边栏与主区之间留 `2px` 缓冲 + 侧栏内边距），面板圆角 **`12px`**。
- **组件圆角体系**：大型面板 `12px`、卡片与输入框 `9–10px`、按钮与小徽章 `7–8px`、胶囊/药丸/语音球 `999px`、图谱节点 `13px`。
- **发丝线实现**：`borderWidth = 1.0 / MediaQuery.devicePixelRatioOf(context)` 在高分屏（≥ 1.5x）可渲染极细真实发丝线，或在 1x 屏保持清晰 `1.0px`（最低不低于 1 物理像素）。
- **图标体系**：全站统一 `16×16`（辅图标 `13.5×13.5`）极简线性图标，线宽 `1.65px`，圆头圆角（`StrokeCap.round`, `StrokeJoin.round`）。Prism 品牌三角棱镜使用自定义矢量绘制（`viewBox="0 0 28 26"`，主面路径 `M14 1 27 25H1z` 填 `ink1`，右下折光切面 `M14 1 27 25H17z` 填 `dlGold`）。
- **桌面默认窗口尺寸**：默认 `min(1220, workAreaWidth * 0.94) × min(800, workAreaHeight * 0.94)`，最小尺寸 `470 × 445`（支持用户拖动记忆并持久化窗口位置与尺寸）。
- **动效规范**：
  - 侧边栏折叠/展开：`220ms`，曲线 `Cubic(0.2, 0.7, 0.2, 1.0)`；
  - 按钮/列表悬停态：`120ms`，`Curves.easeOut`；
  - 移动端底表弹出/语音面板：弹簧物理 `SpringDescription(mass: 1, stiffness: 360, damping: 32)`；
  - 日程草案采纳：虚线边框向实线边框 + 微缩放回弹 `240ms` 过渡；
  - **强制无障碍响应**：当 `MediaQuery.disableAnimationsOf(context) == true` 时，所有非必要入场/切换动效降为 `Duration.zero`。

### 3.4 Dart `ThemeExtension<PrismTokens>` 接口契约

```dart
@immutable
class PrismTokens extends ThemeExtension<PrismTokens> {
  const PrismTokens({
    required this.brightness,
    required this.shell, required this.pane, required this.subtle,
    required this.hover, required this.elevated, required this.warm,
    required this.ink1, required this.ink2, required this.ink3,
    required this.line, required this.line2,
    required this.primary, required this.onPrimary,
    required this.accent, required this.accentSoft, required this.accentInk,
    required this.sigNeed, required this.sigNeedBg, required this.sigNeedBd,
    required this.sigWork, required this.sigWorkBg,
    required this.sigOk, required this.sigOkBg,
    required this.sigWait, required this.sigWaitBg,
    required this.sigErr, required this.sigErrBg, required this.sigErrBd,
    required this.sigQuote,
    required this.dlDawn, required this.dlNoon, required this.dlGold,
    required this.dlDusk, required this.dlNight,
  });
  // 必须提供 copyWith / lerp 与 Context 扩展 `context.prism`
}
```
所有业务 Widget 仅通过 `final t = context.prism;` 取色，**代码审查阶段严禁出现硬编码 `Color(0xFF...)`**。

---

## §4 核心组件规范与 8 大页面详细规格

所有页面必须对照 [`prototypes/`](prototypes/) 中对应的 HTML 原型实现布局层级、视觉密度与交互路径。

### 4.1 全局核心组件规格

| 组件 | 视觉与交互要求 |
|---|---|
| **`PrismOmnibox`（双意图输入器）** | 位于「今日」连续对话底部与移动端语音转写区。左侧/内嵌**语音听写按钮**（高亮麦克风图标）；多行自适应输入框（Enter 换行，桌面 `Ctrl+Enter` 发送到 `prism:main`，`Ctrl+Shift+Enter` 存为笔记）；右下角明确区分次级按钮 **「存笔记」** 与单色主按钮 **「发送」**；支持快捷附加图片/文件与勾选「仅本机」。 |
| **`DaylightAxis`（日光光谱轴）** | 桌面端为 `5px` 宽垂直圆角渐变轴（`noon → gold → dusk → night`），右侧紧邻时间点标签与「现在」指示线（左侧 `9px` 强调色圆点 + 双层光晕环）；移动端收拢为顶部今日胶囊内的 `4px` 水平光谱条。 |
| **`ScheduleProposalCard`（日程草案卡）** | 展示 AI 试排结果或提取的日程草案：未采纳前为 **`1.5px` 虚线描边** + 「修改 / 采纳排期」操作条；点击采纳调用领域提交并收到真实回执后，平滑过渡为**实线常规日程卡**并同步进入今日时间轴。预览本身绝不产生写入。 |
| **`ToolRunSummary`（Codex 风格执行摘要）** | AI 消息上方折叠显示单行微灰摘要条（如 `已查阅 3 条相关笔记 · 检查今日日程冲突 · 耗时 1.4s`），默认折叠，点击展开查看每步调用工具名、来源引用定位及权限范围；运行中显示微脉冲状态点。 |
| **`EchoQuoteCard`（暖象牙历史呼应）** | 仅展示在阅读纸面末尾且最多一条。`warm` 底色 + `rgba(201,140,50,0.22)` 描边；左侧 `2px` `sigQuote` 竖线 + `Noto Serif SC 16px` 原话引用 + 简短关联说明；操作区仅提供「打开原笔记」与「不再提示此类关联（写入 `relation.status = rejected`）」。 |
| **`PrismSwitch` & `FilterChip`** | 开关采用极简 `32×18px` 单色药丸（开态 `primary` 底 + `onPrimary` 圆点，关态 `line2` 底 + `pane` 圆点），不使用 Material 大体积滑块。 |

### 4.2 8 大界面逐页规格（一一对应 v3 原型）

#### 01 · 今日（主工作台）—— 对照 [`prism-v3-01-today.html`](prototypes/prism-v3-01-today.html)
- **桌面双栏结构**：左侧 **`346px`（支持 `280–440px` 拖拽调宽）今日日程面板** + 右侧 **`1fr` 连续 AI 助手工作区**；右上提供「专注对话」开关可一键隐藏左侧日程进入全宽对话。
- **今日面板内容**：
  - 顶部日期（`Noto Serif SC 23px SemiBold`）+ 农历/星期；
  - 若今天早些时候有已完成/略过事项，仅折叠为一条轻量灰色横条（如「早些时候 · 2 项已完成」），点击展开，**绝不标逾期**；
  - 垂直日光光轴 + 「现在」定位线 + 未来日程卡（每张卡带时段微光渐层、勾选完成圆圈、有无系统提醒标记、点击编辑/调整时间/设提醒）；
  - 底部固定单条「长期方向」轻量卡片（缩略图 + 标题，点击跳转方向详情）。
- **右侧连续助手面板**：
  - 顶部栏：`AI 助手` 标题 + 在线/模型状态点 + 「历史会话（`Ctrl+H`）」按钮 + 窗口控制区；
  - **条件横幅**：仅当存在 `status == 'waiting'` 且有 `question` 的待答复任务时，顶部出现一条柔和橙色 `sigNeed` 横幅，点击直达任务详情答复；无待答复时完全隐藏；
  - 对话流居中限宽 `max-width: 650px`，流式输出时在末条展示实时临时正文 +「补充 / 暂停 / 停止」快捷控件；
  - 底部常驻 `PrismOmnibox`。

#### 02 · 笔记库 —— 对照 [`prism-v3-02-notes.html`](prototypes/prism-v3-02-notes.html)
- **桌面双栏 / 三栏自适应**：
  - 默认双栏：**`296px` 筛选与笔记列表面板** + **`1fr` 纯净阅读纸面**；
  - 点击右上 **「+ 问助手」** 打开右侧 **`312px` 语境问答第三栏**，**同时自动将最左侧全局导航栏平滑折叠至 `58px` 图标条**，确保阅读区始终保留充足留白；
  - 点击 **「写笔记（`Ctrl+N`）」** 切入纯净居中专注写作画布（`max-width: 620px`），底部轻量选项条提供：`仅存本机`、`仅记录不分析 (just)`、添加照片/文件、关联时间。
- **检索双模式（必须清晰隔离）**：
  - 列表顶部两段切换器：**`按字查找`（默认，纯本机 FTS5 即时过滤）** vs **`按意思查找`（显式点击才向个人服务器发起 `POST /api/recall`）**；
  - 命中长文靠后段落时，卡片先展示带高亮的「匹配片段（按 `passage.{start,end}` Unicode 码点定位）」，点击直接滚动定位到原文对应处；返回列表保留查询词与滚动位置。
- **阅读纸面**：严格 `max-width: 560px` 居中，支持原文内编辑、查看修订历史、下载/预览延迟加载的附件图片（`POST /api/media`）、以及页末最多 1 条 `EchoQuoteCard`。

#### 03 · 集合与主题 & 12 种声明式动态视图 —— 对照 [`prism-v3-03-collections.html`](prototypes/prism-v3-03-collections.html)
- **入口**：桌面侧边栏「常用集合」列表 + `+` 新建入口；移动端从笔记库顶部切换或助手呈现卡片进入。
- **集合页头**：集合名称（衬线体）、集合色点、视图切换标签（画廊 / 表格 / 列表 / 自定义视图等）、排序筛选、以及「由扩展驱动」微标（如手冲咖啡配比计算插件调用 `/api/compute`）。
- **12 种声明式动态视图注册表（[架构 §4.3](../bot-architecture.md#L283-L289)）**：
  客户端实现统一的 `DynamicViewRenderer`，解析 `view` 对象的 `{title, collectionId, kind, fields, group, color}` 与 `schema` 字段定义（`text/number/date/boolean/enum/ref/media`）：

| # | `kind` | 桌面端呈现 | 移动端呈现 | 核心交互 |
|---|---|---|---|---|
| 1 | `list` | 紧凑/标准双密列表 + 右侧预览 | 纵向卡片流 | 点击打开详情、内联勾选 boolean |
| 2 | `table` | 固定表头、列宽拖拽、等宽数字对齐、底部聚合行 | 冻结首列横向滚动 / 切换卡片模式 | 单元格受控编辑、按列排序、触发计算字段 |
| 3 | `gallery` | 响应式多列图文卡片墙（封面图 + 标题 + 关键字段） | 双列/单列网格 | 图片懒加载（`/api/media`）、按字段分组 |
| 4 | `timeline` | 纵向/横向按时间维度（occurred/created/start）排布 | 纵向轻量时间轴 | 切换时间维度、点节点查原件 |
| 5 | `calendar` | 月/周视图 + 日格事件胶囊 | 月缩略 + 当日列表 | 点击日期筛选、新建日程项 |
| 6 | `board` | 按 `enum`/`group` 字段分列的看板 | 横向分页单列看板 | 拖拽/菜单改分组值（提交带版本校验的 `entry` 更新） |
| 7 | `map` | 基于经纬度/地点字段的点位列表 + 可选离线瓦片/坐标视图 | 坐标点卡片列表 + 调用系统地图查看 | 无公网瓦片时优雅退化为按地点分组的坐标卡片，**绝不偷偷联网拉第三方地图** |
| 8 | `graph` | 复用 `04 知识图谱` 局部邻域渲染内核 | 复用移动端图谱与邻域列表 | 切换中心、查看依据 |
| 9 | `document` | 策展长文档/主题墙（AI 摘要段落 + 本人原话引用 + 反例提示） | 单栏沉浸阅读 | 区分「本人内容」与「派生段落」、点引用跳原件 |
| 10 | `compare` | 左右双列并读对比（带差异/来源标注） | 上下/标签切换对比 | 对照两个版本、两段经历或反例 |
| 11 | `chart` | 基于 `CustomPainter` 的极简柱状/折线/分布图（遵守 92/5/3 色阶） | 自适应宽度轻图表 + 数值表 | 悬停/点按看精确数值 |
| 12 | `form` | 根据 `schema.fields` 生成的结构化录入与编辑表单 | 移动端分层表单 | 字段类型校验、`ref` 对象选择器、提交新 `entry` |

- **安全与降级契约**：未知组件类型或字段缺失时自动降级为只读 `list`/详情页，不崩溃、不执行未知动作；被策略禁止的字段或对象绝不出现在标题、汇总统计或预览中。

#### 04 · 知识图谱 —— 对照 [`prism-v3-04-graph.html`](prototypes/prism-v3-04-graph.html)
- **桌面分屏**：左侧 **`1fr` 点阵画布**（背景 `subtle` + `20×20px` 极淡 `1px` 圆点网格）+ 右侧 **`296px` 节点检查器**。
- **渲染技术实现（Flutter 最佳方案）**：
  - 使用 `InteractiveViewer` + `Stack`：底层为 `CustomPainter` 绘制全部三次贝塞尔连接曲线，上层为真实定位的 Flutter Widget 节点卡片（完全不透明 `elevated` 背景，反例节点使用不透明 `#FDF3F2` / `#241618`）。
  - 连线视觉编码：
    - `answers`：实线 + `accent` 色；
    - `supports`：实线 + `sigOk` 绿；
    - `references` / `related_to`：实线 + `sigQuote` / `line2`；
    - `contradicts`：虚线 + `sigErr` 红。
- **数据与交互规则**：
  - 每次以一个中心对象展开直接关系，**每组至多显示 6 个近邻**（超额收进「全部关联」列表，禁止密密麻麻堆叠不可读小字）；
  - 单击邻域节点：平滑动画将其切换为新中心，入栈导航历史（支持「返回上个节点」与 `Home` 回原点）；单击中心节点：在右侧检查器展开原文摘要与「打开完整笔记」入口；
  - 支持手动建立/拒绝联系（拒绝写入 `status: 'rejected'` 后即刻消失且不再重建）；
  - 桌面端支持鼠标滚轮缩放、拖拽平移、方向键/`+`/`-`/`Home`；移动端支持双指缩放、点击「全部关联」查列表，**且当系统字体缩放 `textScaleFactor ≥ 1.3` 或屏宽过窄时自动切换为高可读性的分组邻域卡片列表**。

#### 05 · AI 助手 · 任务中心 —— 对照 [`prism-v3-05-tasks.html`](prototypes/prism-v3-05-tasks.html)
- **顶部共享子标签栏**：`任务` | `身份与记忆` | `权限与工具` | `活动记录`（桌面位于主面板顶栏，移动端位于助手页顶部分段栏）。
- **四级优先分组（严格顺序，零噪音）**：
  1. **需要你处理**（`sigNeed` 橙标）：`status == 'waiting'` 且有 `question`；
  2. **进行中**（`sigWork` 琥珀标）：`status ∈ {queued, running, reconciling}`；
  3. **等待条件**（`sigWait` 靛蓝标）：`status == 'waiting'` 且为定时/事件/设备等待（**严禁显示答复输入框或回复按钮**，仅展示等待条件与截止时刻）；
  4. **后台与已结束**（默认折叠）：`paused / completed / cancelled / failed`，点击展开查看。
- **右侧任务详情面板**：
  - 展示最初交代（`originMessageId`）、当前状态与操作按钮（暂停 / 恢复 / 取消 / 改口，提交中锁定防重复点击）；
  - **版本守卫答复盒**：绑定 `(work.id, work.v)`；若远端任务在其他设备已答复或升级到新版本，原答复盒立即锁定提示「问题已更新，请查看最新」，用户先前未发草稿单列在「旧版草稿」折叠区供手动复制或丢弃，绝不自动覆盖；
  - **已核验交付物区**：仅当回执、操作号、对象编号、版本与本地同步记录全部核对一致时，展示成果预览卡片与「查看/编辑」入口；展示本次工作的 Token 消耗（未知时显式标为「未知」，绝不记为 `0`）。

#### 06 · AI 助手 · 身份与记忆 / 权限与工具 / 活动记录 —— 对照 [`prism-v3-06-assistant.html`](prototypes/prism-v3-06-assistant.html)
- **顶部遥测条**（身份与记忆页）：三列紧凑呈现——助手身份与连接状态、运行通道（Codex 状态）、E1 语义索引覆盖进度条（`ready / total`，清晰标示 `disabled / indexing / ready / partial / unavailable`）。
- **身份与记忆**：
  - 左侧 **Soul 编辑器**：助手称呼（前端强校验 **≤ 24 个 Unicode 码点、禁止换行与控制字符**）+ 相处方式与语气正文；
  - 右侧 **协作记忆**：按「生效中 / 已停用」分栏，每条显示来源引用与依据，支持纠正、停用、恢复；下方展示**持续自动化（Automations）**列表，可独立开关、修改周期或停止。
- **权限与工具**：
  - 顶部总开关：「默认完全访问 / 自定义例外」模式切换 +「允许后台主动整理」开关；
  - **四类权限矩阵（共 15 项工具开关）**：读写资料 / 检索与语义（关闭 `search_memory` 时提示会停用显式语义检索与静默探索）/ 日程与提醒 / 外部搜索与扩展，所有开关写回同一个版本化 `policy` 单例对象；
  - 底部 **访问例外规则区**：针对指定集合、类型、时间段或单条笔记配置 `read_only`（只读）、`no_analysis`（禁止分析）、`denied`（拒绝访问）。
- **活动记录**：
  - 按工作或单次操作分组的时间流水，筛选维度：触发来源、对象类型、结果状态；
  - 每行展开可见：执行主体（本人/助手/系统）、触发依据、受影响对象与前后版本号、差异摘要、资源用量；
  - **有条件撤销**：对 `undoable == true` 的操作提供「撤销」按钮，先计算当前版本兼容性，若某子项已被本人手改则明确列出冲突并仅补偿仍匹配的部分。

#### 07 · Android 移动端全景与双端小部件 —— 对照 [`prism-v3-07-mobile.html`](prototypes/prism-v3-07-mobile.html)
- **移动端统一 4 标签底部悬浮胶囊**：`今日` | `笔记` | `图谱` | `助手`（设置入口置于各页语义化右上角图标或助手页顶部，不占底栏珍贵位）。
- **独立高对比圆形语音球（Voice Orb）**：`50×50dp` 圆形（`primary` 底色 + `onPrimary` 麦克风图标），与悬浮导航胶囊并排居于右下角（间距 `9dp`），**在任意主页面均可一键呼出全屏/半屏语音转写底表**（动态波形 + 实时编辑文本 + 明确双按钮「存笔记 / 发给助手」）。
- **双端桌面小部件（严格隐私隔离）**：
  - 仅消费主程序推送的「今日公开日程快照」（最多 2 条未来已标 `widget: true` 的事项 + 1 条长期方向），消息、笔记原文与助手观察绝不进入小部件；
  - 均提供「记一句」快捷入口，点击直接唤醒主程序进入写作/语音输入。

#### 08 · 设置与外观定制 —— 对照 [`prism-v3-08-settings.html`](prototypes/prism-v3-08-settings.html)
- 三个子标签页：**`外观与主题色`** | **`服务器与设备`** | **`同步冲突`**（仅存在未解决冲突时显示数量徽章）。
- **外观与主题色**：
  - 主题模式：跟随系统 / 浅色 / 深色；
  - 92/5/3 比例可视化说明条；
  - 5 张预设强调色卡片 + **「自定义颜色」Hex 输入与色轮选择器**（实时预览，全应用即时生效并持久化到本地偏好）；
  - 隐私与安全选项：Windows 启用任务栏隐私缩略图、Android 启用截屏保护（`FLAG_SECURE`）。
- **服务器与设备**：
  - 服务器 HTTPS 地址、配对状态、首次配对表单（HTTPS URL + 一次性配对码 + 本机设备名）；
  - 已配对设备清单（支持单独吊销丢失设备 `POST /api/revoke`）与生成一次性邀请码（`POST /api/invite`）；
  - 个人数据明文 JSON 导出备份（不含任何设备密钥）、旧加密库迁移状态检查。
- **同步冲突**：
  - 桌面端并排双栏对比「本机版本 vs 服务器版本」，高亮差异段落，提供三个明确操作：**「保留本机」**、**「采用服务器」**、**「合并编辑后保存」**；移动端采用紧凑分段对比卡片。

---

## §5 跨平台差异化适配与原生能力桥接规范

### 5.1 双端响应式断点与外壳切换规则

| 窗口逻辑宽度 | 平台模式 | 布局行为 |
|---|---|---|
| `≥ 1180dp` | Windows 宽屏桌面 | 左侧栏默认展开 `216px`（可手动折叠至 `58px`）；今日页双栏、笔记库双/三栏、图谱双栏、任务双栏完整展开 |
| `840 – 1179dp` | Windows 中屏 / 安卓平板横屏 | 左侧栏自动收拢为 `58px` 图标条以保护内容区；三栏场景自动切为主+抽屉 |
| `470 – 839dp` | Windows 窄窗 | 左侧栏变为抽屉或 `58px` 图标条，子列表与详情切换为单栏推送栈（支持 `Esc` 返回列表） |
| `< 600dp` (Android 手机) | Android `MobileShell` | 启用底部悬浮磨砂 4 标签栏 + 右下角独立语音球，顶部采用极简语境顶栏，列表/详情采用标准栈导航与手势返回 |

### 5.2 Windows 桌面端专属体验与 C++ 原生桥契约

**桌面原生交互规范**：
- 全局滚动物理使用 `ClampingScrollPhysics` + 自定义细悬停滚动条（禁用 iOS/Android 弹性过滚）；
- 禁用所有触屏大水波纹，列表项与按钮使用 `120ms` 微妙 `hover` 底色；
- 支持文件/图片直接拖拽进对话输入框与笔记编辑器；
- 完整支持右键上下文菜单（遵循当前 92/5/3 亮暗配色，非丑陋系统白菜单）；
- **全局快捷键表（必须全部实现）**：

| 快捷键 | 行为 |
|---|---|
| `Ctrl + K` | 呼出 / 关闭全局命令与快速搜索面板 |
| `Ctrl + N` | 新建笔记（切入专注写作模式） |
| `Ctrl + J` | 跳转至 AI 助手 · 任务中心 |
| `Ctrl + H` | 展开 / 收起历史会话抽屉 |
| `Ctrl + B` | 展开 / 折叠左侧导航边栏（`216px ↔ 58px`） |
| `Ctrl + 1 / 2 / 3 / 4` | 快速切换 今日 / 笔记库 / 知识图谱 / AI 助手 |
| `Ctrl + ,` | 打开设置 |
| `Ctrl + Enter` | 在主对话输入框发送消息 |
| `Ctrl + Shift + Enter` | 在主对话输入框直接存为笔记 |
| `Esc` | 逐级关闭浮层 / 退出写作 / 返回列表 / 关闭历史抽屉 |
| `方向键 / + / - / Home` | 知识图谱画布平移、缩放与回到中心节点 |

**Windows C++ Runner 原生桥（`MethodChannel: app.prism.next/windows`）**：

| 方法 / 能力 | Win32 实现细节（参考 `generation/windows/`） |
|---|---|
| **无边框一体化标题栏** | 复用 `WM_NCCALCSIZE` + `WM_NCHITTEST` + `DWMWA_WINDOW_CORNER_PREFERENCE(33)=2`（Win11 圆角），保留顶部 `4px` 缩放热区、标题栏拖拽区域与 Win11 Snap Layouts，暴露 `window.minimize / toggleMaximize / close / startDrag / isMaximized` |
| **单实例与快捷唤醒** | 命名互斥锁 `Local\Prism.Generation.1.<profile>.instance` + `EventWaitHandle`（`open` / `capture`）；二次启动进程立即唤醒既有窗口并退出；支持 `--qa <guid>` 隔离测试数据目录 |
| **DPAPI 加解密** | `dpapi.protect(bytes, entropy)` / `dpapi.unprotect(bytes, entropy)` 直接调用 `CryptProtectData` / `CryptUnprotectData`（`CRYPTPROTECT_UI_FORBIDDEN`，CurrentUser 范围），同时支撑新库主密钥封存与旧 `generation-1` 库无损读取 |
| **DWM 隐私缩略图** | 设置 `DWMWA_FORCE_ICONIC_REPRESENTATION(7)` 与 `DWMWA_HAS_ICONIC_BITMAP(10)`，响应 `WM_DWMSENDICONICTHUMBNAIL` 与 `WM_DWMSENDICONICLIVEPREVIEWBITMAP` 绘制品牌纯色遮罩图；监听 `WTSRegisterSessionNotification` 锁屏事件隐藏敏感内容 |
| **离线系统提醒** | 通过 COM `Schedule.Service` 注册 `Prism-G2-<SID>-<token>` 定时任务，动作指向主程序 `--alarm <token>`（10 分钟宽限期 `EndBoundary`，电池允许启动）；主程序带 `--alarm` 启动时**不初始化 Flutter 引擎**，纯 Win32 托盘气泡显示通用文案 `"到了你约好的时间"` 后自动退出，更新已投递回执 |
| **独立轻量桌角小窗** | 在 C++ Runner 中维护独立的极薄 Win32/Direct2D 无边框置顶窗（`TopMost`, `ToolWindow`，不占任务栏，常驻内存 `< 15MB`）；主程序通过 `widget.publish(publicSnapshotJson)` 更新今日公开日程（最多 2 项 + 1 方向），支持拖拽、右键收起、点击「记一句」发送 `capture` 唤醒主窗 |
| **系统托盘与听写** | 系统托盘图标（左键还原、右键「打开 Prism / 记一句 / 桌角小窗 / 退出」）；`voice.startDictation()` 触发系统听写（`Win+H` 或 Windows Speech API） |

### 5.3 Android 移动端专属体验与 Kotlin 原生桥契约

**移动端原生交互规范**：
- 全面启用 Edge-to-Edge（`WindowCompat.setDecorFitsSystemWindows(window, false)`），状态栏与手势条透明，图标深浅自动随 Prism 主题切换；
- **输入法（IME）丝滑联动**：利用 `MediaQuery.viewInsetsOf(context).bottom` 让输入框与「语音 / 存笔记 / 发送」操作栏紧贴输入法顶沿流畅升降，输入法弹起时自动隐去底部悬浮导航栏以释放阅读空间；
- 支持 Android 14+ 预测性返回手势（`PopScope` 逐级处理底表/详情/写作未保存确认）；
- 关键交互施加克制触感反馈（切换 Tab、勾选完成、按住/轻点语音球、采纳日程使用 `HapticFeedback.lightImpact` / `selectionClick`）。

**Android Kotlin 原生桥（`MethodChannel: app.prism.next/android`）**：

| 方法 / 能力 | Kotlin 实现细节（参考 `generation/android/`） |
|---|---|
| **包名与升级兼容** | 沿用原生包名 `app.prism.generation.nativeapp`（或由 QA/CI 指定的独立包后缀 `.qa`），确保覆盖安装时可读到旧版 `noBackupFilesDir/prism.sqlite` 与 `AndroidKeyStore` 密钥 |
| **Keystore 主密钥与旧库兼容** | 暴露 `keystore.getOrCreateMasterKey(alias)` 返回内存中解密后的 32 字节 SQLCipher 密钥（由 `AndroidKeyStore` AES-256-GCM 封存在 `SharedPreferences`）；另提供 `keystore.unwrapLegacyKey()`（固定别名 `prism.generation.local.v1`，AAD = 别名）供 `LegacyAndroidImporter` 读取旧分块密文库 |
| **离线精确闹钟提醒** | `reminders.schedule(id, token, epochMs)` / `cancel(id)` 使用 `AlarmManager.setExactAndAllowWhileIdle`（无精确权限时降级 `setAndAllowWhileIdle` 并明确告知用户状态），触发 `BroadcastReceiver` 发送 `VISIBILITY_PRIVATE` 通知（锁屏通用文案 `"到了你约好的时间"`） |
| **原生桌面小组件** | 保留/升级 `AgendaWidgetProvider`（`AppWidgetProvider` + `RemoteViews` / Jetpack Glance），仅从主程序写入的加密/私有公开快照读取最多 2 条未来公开日程与 1 条长期方向；点击「记一句」以 `capture=true` Intent 唤醒 Flutter 直达写作/语音态 |
| **离线优先系统语音听写** | `voice.startSpeech()` 调用 `android.speech.SpeechRecognizer`（优先 `EXTRA_PREFER_OFFLINE = true`，支持 `EXTRA_PARTIAL_RESULTS = true`），通过 `EventChannel` 实时把音量分贝（驱动语音球波形动画）与中间/最终识别文本流回 Flutter `VoiceSheet` |
| **系统分享与隐私保护** | 接收 `ACTION_SEND`（纯文本与图片），直接进入「写笔记」预填界面；`security.setFlagSecure(bool)` 动态切换 `WindowManager.LayoutParams.FLAG_SECURE` |

---

## §6 本地数据层、加密库兼容与服务端协议对接

### 6.1 本地加密数据库 v2 架构（SQLCipher + FTS5）

彻底告别 1.3 版本「把全库大对象塞进单个加密 KV 表、每次启动全表解密、附件内嵌 Base64 行」的旧瓶颈，采用结构化加密 SQLite（通过 `sqlite3` FFI 加载 SQLCipher）：

- **加密方式**：整库 AES-256-CBC + HMAC-SHA512（SQLCipher v4），32 字节随机主密钥仅由 OS 硬件/账户安全区封存（Windows DPAPI / Android Keystore），绝不硬编码或明文落盘；始终开启 `PRAGMA journal_mode = WAL` 与 `PRAGMA secure_delete = ON`。
- **核心表结构**：
  1. `objects_head(id TEXT PRIMARY KEY, type TEXT NOT NULL, v INTEGER NOT NULL, author TEXT NOT NULL, local INTEGER NOT NULL, deleted INTEGER NOT NULL, created TEXT NOT NULL, updated TEXT NOT NULL, data_json TEXT NOT NULL, refs_json TEXT, deferred_json TEXT)` — 索引：`(type, updated DESC)`、`(local)`；
  2. `objects_history(id TEXT NOT NULL, v INTEGER NOT NULL, author TEXT NOT NULL, updated TEXT NOT NULL, data_json TEXT NOT NULL, refs_json TEXT, PRIMARY KEY(id, v))` — 桌面端保存完整修订，Android `heads-v1` 模式仅按需缓存；
  3. `objects_fts USING fts5(id UNINDEXED, type UNINDEXED, title, body, tokenize='trigram')` — 纯本机实时按字查找（支持中英文任意子串匹配，无需分词词典，命中后在 Dart 侧精算 Unicode 码点偏移）；
  4. `outbox_commands(op_id TEXT PRIMARY KEY, target_id TEXT, type TEXT NOT NULL, expected_v INTEGER, payload_json TEXT NOT NULL, created_at INTEGER NOT NULL, state TEXT NOT NULL, last_error TEXT)` — 离线写操作队列；
  5. `drafts(key TEXT PRIMARY KEY, content_json TEXT NOT NULL, updated_at INTEGER NOT NULL)` — 包含主对话草稿、独立写作草稿与按 `work:<workId>:v<v>:<action>` 隔离的任务答复草稿；
  6. `activities(id TEXT PRIMARY KEY, op_id TEXT, work_id TEXT, run_id TEXT, at TEXT NOT NULL, payload_json TEXT NOT NULL)` — Android 端按契约保留全部任务回执与最近 64 条普通活动；
  7. `conflicts(id TEXT PRIMARY KEY, local_json TEXT NOT NULL, remote_json TEXT NOT NULL, detected_at INTEGER NOT NULL)` — 离线同步冲突暂存表；
  8. `sync_meta(k TEXT PRIMARY KEY, v TEXT NOT NULL)` — 保存 `server_url`、`device_id`、`device_token`、`cursor`、`purge_after`、`projection_mode`、`policy_epoch`、`theme_prefs`；
  9. `media_blobs`（磁盘独立加密文件目录 `media/<sha256>.enc`，配合 SQLite 元数据表做 LRU 缓存，彻底把大照片移出主表行）。

### 6.2 旧版加密库无损迁移规格（`LegacyVaultImporter`）

首次启动 Prism 2.0 且新库 `prism_v2.sqlite` 尚未建立时，**自动探测并执行一次性非破坏性导入**（绝不删除旧文件，导入成功后在 `sync_meta` 写入 `legacy_migrated_at`，保留旧库作安全回退）：

1. **Windows `generation-1` 旧库精确格式**（源码位置：[`generation/windows/Vault.cs`](../../../generation/windows/Vault.cs)）：
   - 路径：`%LOCALAPPDATA%\Prism\generation-1\prism.sqlite`；
   - 表结构：`kv(scope INTEGER, k BLOB, payload BLOB)`，其中 `scope = 1` 为资料库，`scope = 2` 为本地提醒；
   - 摘要算法：`k = SHA256(UTF8("Prism.Generation.1/" + scope + "/" + id))`（32 字节）；
   - 解密算法：调用 Windows C++ 桥 `CryptUnprotectData(payload, optionalEntropy = k)`，得到 `UTF8(JSON([id, jsonString]))`，校验 `SHA256(...) == k` 后导入设备凭据、对象、草稿、未提交队列、本地手记与未过期闹钟。
2. **Android 1.2/1.3 旧库精确格式**（源码位置：[`generation/android/src/main/java/app/prism/generation/Vault.java`](../../../generation/android/src/main/java/app/prism/generation/Vault.java)）：
   - 路径：`context.noBackupFilesDir/prism.sqlite`；
   - 主密钥：从 `SharedPreferences("seal")["key"]` 读取 Base64，使用 AndroidKeyStore 别名 `prism.generation.local.v1`（`AES/GCM/NoPadding`，前 12 字节 IV，AAD = `"prism.generation.local.v1"`）解出 32 字节 AES 密钥；
   - 表结构：`kv(scope TEXT, k TEXT, i INTEGER, payload BLOB)`，同一 `(scope, k)` 按 `i` 升序拼接 512 KiB 分块后，使用上述 32 字节密钥做 `AES/GCM/NoPadding`（前 12 字节 IV，AAD = `scope + "/" + k`）解密，得到 `UTF8(JSON([id, jsonString]))` 并校验 `Base64.NO_WRAP(SHA256(scope + "/" + id)) == k`。

### 6.3 服务端 HTTP 与 NDJSON 流式协议对接（零后端改动）

所有接口均使用 `POST` + HTTPS + JSON，除 `/api/pair` 外均携带请求头 `Authorization: Bearer <device_token>`。

| 端点 | 请求体关键字段 | 响应体与客户端必守规则 |
|---|---|---|
| `POST /api/pair` | `{code, name}` | 返回 `{deviceId, token, ...}`；配对成功后立即触发首次完整同步，合并上传配对前保存的普通笔记与待发消息（`local: true` 与未发草稿不上传） |
| `POST /api/sync` | `{cursor, command?, projection?, activity?, purgeAfter?}` | 返回 `{cursor, more, rows, purges, purgeAfter?, morePurges?, bot, semantic, receipt?, conflict?, reason?}`。<br>· **Windows**：省略 `projection`（取完整历史，每页 ≤150 行）；<br>· **Android**：传 `projection: "heads-v1"`, `activity: "work-recent-v1"`（每页 ≤600 行）；<br>· **`purgeAfter` 铁律**：首次传 `""`，此后原样回传服务端响应的 `purgeAfter`；当 `morePurges == true` 时先在同一本地事务落盘删除清理与进度，**全部收完删除标记后才允许上传 Outbox**；Android 收到新删除且持有旧远端资料时清空远端投影（保留本地笔记与草稿）并从 `cursor = 0` 重建；<br>· **`edit_record_text` 虚拟命令**：编辑含 `deferred` 未加载附件的笔记正文时，必须发送 `type: "edit_record_text"` + `{text, just}` + `expected`，服务器拒绝时**严禁降级为整条替换**（防止擦除附件） |
| `POST /api/media` | `{id, v}` | 按需拉取当前修订的图片/文件（`{id, v, photo?, photos?, files?}`）；若返回版本不匹配则触发同步刷新；下载后落加密文件缓存 |
| `POST /api/recall` | `{query}`（去空非空，≤1200 UTF-16 单元） | 仅在用户主动切换「按意思查找」时调用；返回 `{items(≤32), more, retrieval("hybrid"\|"lexical"), semantic}`；客户端核对本地 `id + v` 一致后打开原文，按 `passage.{start,end}`（Unicode 码点左闭右开）定位高亮片段 |
| `POST /api/events` | `{}`（Header: `Accept-Encoding: identity`） | 长连接 NDJSON 逐行读取：`{type:"changed"}` 触发同步；`{type:"delta", conversationId, workId, runId, seq, text}` 写入内存预览。严格核验 `seq == lastSeq + 1`、`work.status == 'running'`、总长 ≤ 512KB；断号/切后台/暂停/取消/切配对立即清空并断连 |
| `POST /api/compute` | 扩展/计算插件请求载荷 | 执行服务端隔离区 QuickJS / 插件纯计算并返回结构化结果（如集合派生统计列） |
| `POST /api/invite` | `{}` | 生成 10 分钟有效的一次性配对码，供新设备接入 |
| `POST /api/devices` | `{}` | 返回已配对设备清单 `[{id, name, revoked}]` |
| `POST /api/revoke` | `{id}` | 立即吊销指定设备密钥并强制断开其长连接 |

### 6.4 领域对象模型完整性要求

Dart `domain/models/` 必须完整覆盖 [`CONTRACT.md`](../../../generation/CONTRACT.md) 与 [`BOT-CONTRACT.md`](../../../generation/BOT-CONTRACT.md) 中的全部 29 类对象，且**反序列化与编辑回写时必须保留所有未知扩展字段（`Map<String, dynamic> extra`）**，防止客户端丢弃服务端新增字段：
- **记录与生活**：`record`, `action`, `direction`, `stage`, `reminder`
- **知识与认知**：`relation`, `topic`, `wiki`, `claim`, `memory`, `question`, `answer`, `experience`, `method`, `understanding`
- **助手与治理**：`conversation`, `message`, `work`, `control`（虚拟命令）, `artifact`, `soul`, `policy`, `automation`
- **动态结构与扩展**：`schema`, `entry`, `collection`, `view`, `skill`, `tool`, `plugin`

---

## §7 现有 1.3 功能迁移与缺口补齐矩阵

本重构不仅要 100% 承接 1.3 既有能力，还要**一次性补齐 1.3 双端所有已知功能缺口**。

| 功能模块 | 1.3 Windows 状态 | 1.3 Android 状态 | Prism 2.0 目标状态 | 交付阶段 |
|---|---|---|---|---|
| 离线首屏秒开 & 草稿不丢 | 已有 | 已有 | 升级为 Progressive Boot + 独立草稿事务 | Phase 1–2 |
| 连续主对话 `prism:main` + 流式预览 | 已有 | 已有 | 全新 v3 双栏/移动端体验 + 30Hz 节流渲染 | Phase 2 |
| 语音输入（系统听写先入框再确认） | 已有 (`Win+H`) | 已有 (`SpeechRecognizer`) | 移动端升级为**全局独立语音球 + 实时波形底表**；桌面端优化内嵌触发 | Phase 2 / 5 |
| 今日日程 + 离线解析 + 试排与采纳 | 已有 | **缺失试排** | **双端全量支持**（日光光轴 + 虚线草案→实线采纳） | Phase 2 |
| 笔记库 + 仅本机 + 按字/按意思双模查找 | 已有 | 已有 | 升级为双模明确切换 + 长文码点片段定位 + 暖象牙呼应 | Phase 2 |
| 图片与文件附件收发/按需预览 | 已有（嵌行） | **缺失** | **双端全量支持** + 独立加密附件文件缓存（移出行外） | Phase 2 |
| 知识图谱（局部邻域 + 手动关联/拒绝） | 已有 | 已有 | 升级为不透明卡片 + 分语义贝塞尔曲线 + 右侧检查器 + 无障碍降级 | Phase 3 |
| AI 助手任务中心（四级队列 + 版本守卫答复） | 已有 | 已有 | 完整实现四级优先分组、旧稿隔离与核验交付物 | Phase 3 |
| 身份 Soul / 协作记忆 / 15 项权限矩阵 / 例外 | 已有 | 已有 | 补全遥测状态条、完整四类权限矩阵与全部例外模式 | Phase 3 |
| 活动记录与有条件撤销（冲突局部补偿） | 已有 | **仅40条且缺完整撤销** | **双端完整撤销与局部冲突补偿**（手机保留任务+最近64条缓存） | Phase 3 |
| **12 种声明式动态视图 + 集合 + 动态表单** | **仅统一列表** | **缺失** | **双端共享完整 12 种视图引擎 + `/api/compute` 计算列** | Phase 4 |
| 扩展生命周期查看 / 停用 / 版本回滚 | 仅部分 | **缺失** | **双端全量支持**（Schema/Collection/View/Skill/Tool/Plugin/Automation） | Phase 4 |
| 92/5/3 亮暗双主题 + 5 预设/自定义 Hex 换肤 | **无（全绿）** | **无（全绿）** | **双端实时无缝换肤 + 持久化同步** | Phase 2 |
| 离线同步冲突并排对比与合并 | 仅弹窗 | 简易处理 | **并排差异高亮对比器**（保留本机 / 采用服务器 / 合并） | Phase 2 |
| 设备管理 / 一次性邀请码 / 明文备份导出 | 已有 | **缺失** | **双端全量支持** | Phase 2 |
| 离线系统提醒 + 桌角小窗 / 桌面小组件 | 已有 | 已有 | 极薄原生实现（`<15MB` Win32 桌角窗 + Android Glance），严守隐私边界 | Phase 5 |
| 旧版加密库无损迁移（Win DPAPI / Android Vault） | 同库运行 | 同库运行 | 内置非破坏性 `LegacyVaultImporter` 自动承接用户原数据 | Phase 1 / 5 |

**明确淘汰项**：
- 淘汰 Windows 端捆绑的 80MB `node.exe` 子进程及匿名管道通信；
- 淘汰无 XAML 的 C# WPF 界面代码与无 Compose 的 Android Java Views 界面代码（保留于原目录供回退，待 2.0 验收通过后归档）。

---

## §8 分阶段开发实施路线图（供 Agent 分步执行）

每个阶段均具备独立的验收门禁（Exit Gate），**未通过当前阶段门禁前不得进入下一阶段**。同一阶段内标注 `[可并行]` 的任务可分配给多个子 Agent 并行推进。

### Phase 0：脚手架、字体资源与 92/5/3 设计系统地基
- **核心任务**：
  1. 在 `generation/client/` 初始化 Flutter 工程（启用 Windows + Android 平台），配置 `analysis_options.yaml` 严格静态检查；
  2. 编写脚本从 `generation/app/fonts/` 转换并打包 6 份授权 TTF 字体与 OFL 许可证文本；
  3. `[可并行]` 实现 `lib/design_system/` 全部令牌（`PrismTokens`、`PrismAccents` 含自定义 Hex 算法、`PrismTypography`、`PrismMotion`、`PrismIcons`）与全部原子/复合组件（禁用 Material 默认水波纹）；
  4. 搭建 Golden 测试基础设施（加载真实中文字体，避免测试中回退为方块 Ahem 字体）。
- **完成门禁**：
  - `flutter analyze` 0 警告 0 错误；
  - 组件库 Golden 矩阵（Light/Dark × 5 预设强调色）全部通过且视觉对齐 v3 原型。

### Phase 1：纯 Dart 本地领域核心、加密 SQLite 与协议同步引擎
- **核心任务**：
  1. `[可并行]` 实现 `lib/domain/` 全部 29 类强类型对象模型（保留未知字段）、离线日程子句解析器、本地试排器、图谱邻域构建器、本地策略计算器、公开日程快照生成器；
  2. `[可并行]` 实现 `lib/data/db/`（SQLCipher FFI、Schema v2、FTS5 trigram 全文索引与码点偏移定位、独立加密附件缓存）与后台 `DataWorker` Isolate；
  3. `[可并行]` 实现 `lib/data/network/`（9 个 `POST /api/*` 客户端、`SyncEngine` 含 `purgeAfter` 分批与 `edit_record_text`、`LiveFeed` NDJSON 严格 `seq` 流）；
  4. 实现 `LegacyVaultImporter` 抽象与核心解码逻辑（含 Windows/Android 测试夹具验证）。
- **完成门禁**：
  - 纯 Dart 单元测试 100% 通过（覆盖：冲突检测、版本乐观锁、`purgeAfter` 多页清理、手机投影重建、`edit_record_text` 保护、`seq` 断号丢弃、离线日程防重、FTS5 长文码点定位）；
  - 集成测试直连本机 `generation/core/` 内存服务完成配对、双设备同步、撤权、语义检索与流式回复全链路跑通。

### Phase 2：双端差异化外壳与 3 大核心高频视图（01 今日 / 02 笔记库 / 08 设置）
- **核心任务**：
  1. 实现 `AdaptiveShell`、`DesktopShell`（可折叠 `216↔58px` 侧栏、框架化 `7px` 多栏分屏、快捷键框架、`Ctrl+K` 命令面板、`Ctrl+H` 历史抽屉）与 `MobileShell`（悬浮磨砂 4 标签栏 + 独立语音球 + 语音转写底表 + IME 联动）；
  2. `[可并行]` 实现 `01 今日`（日光光轴、折叠早些时候、虚线→实线日程草案卡、连续主对话、专注对话切换、顶部条件待处理横幅）；
  3. `[可并行]` 实现 `02 笔记库`（按字/按意思切换、匹配片段跳转、纯净阅读纸面、暖象牙呼应卡片、自动折侧栏的「+ 问助手」第三栏、专注写作模式、附件按需预览）；
  4. `[可并行]` 实现 `08 设置`（实时 5 预设 + 自定义 Hex 换肤、服务器配对/设备管理/邀请码/备份导出、并排冲突对比合并器）。
- **完成门禁**：
  - 双端完整启动并对照 `prism-v3-01/02/07/08.html` 完成像素级布局与交互核对；
  - 自动化 Widget 测试覆盖：离线写笔记不阻塞、`local:true` 绝不进同步队列、换肤即时全局刷新、三栏阅读自动折叠侧栏、冲突三种解决路径。

### Phase 3：知识图谱与 AI 助手全功能中心（04 图谱 / 05 任务 / 06 助手治理）
- **核心任务**：
  1. `[可并行]` 实现 `04 知识图谱`（`InteractiveViewer` + `CustomPainter` 分语义贝塞尔曲线 + 不透明节点卡片 + 右侧检查器 + 导航历史栈 + 键盘与双指手势 + 大字号/窄屏无障碍列表降级）；
  2. `[可并行]` 实现 `05 AI 助手 · 任务中心`（四级优先分组、等待条件禁回复、`(workId, work.v, action)` 版本守卫答复与旧稿单列、核验交付物、暂停/恢复/取消/改口）；
  3. `[可并行]` 实现 `06 AI 助手 · 治理`（运行与 E1 索引遥测条、Soul 称呼 24 码点校验、协作记忆纠正/停用/恢复、自动化管理、四类 15 项权限矩阵与访问例外、可撤销活动流水与冲突局部补偿）。
- **完成门禁**：
  - 对照 `prism-v3-04/05/06.html` 验收视觉还原度（重点确认反例节点不透明不透线、等待条件无回复按钮）；
  - 端到端测试覆盖：多设备竞态答复同一任务触发版本守卫、拒绝关系不再重现、收紧权限后本地视图立即刷新过滤、部分手改后的活动撤销只补偿匹配项。

### Phase 4：集合、动态结构与全部 12 种声明式动态视图（03 集合与主题）
- **核心任务**：
  1. 实现 `ViewRegistry` 与统一查询/排序/分组/权限过滤管道；
  2. 分批实现全部 12 种动态视图渲染器：
     - 第一批（高频核心）：`list`, `table`, `gallery`, `document`, `form`；
     - 第二批（时间与协作）：`timeline`, `calendar`, `board`, `compare`；
     - 第三批（可视化与扩展）：`graph`（复用 04 内核）, `chart`, `map`（离线优先坐标卡片）；
  3. 接入 `POST /api/compute` 计算扩展列与扩展管理页（查看、停用、版本回滚）。
- **完成门禁**：
  - 12 种视图全部通过双端（桌面宽屏 + 手机竖屏）渲染与交互 Widget 测试；
  - 未知组件/非法字段降级测试与受限字段防泄露测试 100% 通过。

### Phase 5：深原生平台桥、独立小部件、旧库实机迁移与发布打包
- **核心任务**：
  1. `[可并行]` 完成 Windows C++ 原生模块：无边框标题栏贴靠、DPAPI 桥、单实例 Mutex、DWM 隐私缩略图、任务计划程序 `--alarm` 离线提醒、托盘、独立轻量 Win32 桌角小窗；
  2. `[可并行]` 完成 Android Kotlin 原生模块：Keystore 桥、`AlarmManager` 离线提醒、`AgendaWidgetProvider` 桌面小组件、`SpeechRecognizer` 流式听写、系统分享接收、`FLAG_SECURE`；
  3. 实测从真实 1.3 Windows DPAPI 库与 Android `Vault.java` 加密库无损升级迁移；
  4. 编写构建与打包脚本：Windows Inno Setup 安装包（`Prism-Setup-x64.exe`）+ 便携包（`Prism-Windows-x64.zip`，**核验包内不含 `node.exe` 与 WebView2**）、Android Release APK（`Prism-Android.apk`，**核验包内不含 WebView 引用**）及 `SHA256SUMS`。
- **完成门禁**：
  - 通过 §9 全部视觉、性能、安全、输入法与真机/模拟器端到端验收标准。

---

## §9 质量验收标准与自动化验证体系

所有验收项必须提供可复现的自动化测试输出或实机/模拟器实测证据，**严禁仅凭主观肉眼声明完成**。

### 9.1 视觉还原度门禁

- **Golden 像素快照矩阵**：覆盖全部 8 大页面 ×（浅色 + 深色）×（默认黑 + 钴蓝 + 自定义 Hex）×（桌面 `1280×800` 展开/折叠 + 桌面窄窗 `600×760` + 手机 `390×844`），零 `RenderFlex overflow` 溢出错报；
- **92/5/3 色彩审计**：确认主操作按钮保持单色高对比（非大面积强调色污染），语义色不随主题强调色漂移；
- **双端排版与清晰度检查**：Windows 100% DPI（1080p）与 150% DPI 实机截屏核对 Noto Serif SC / Noto Sans SC 锐度与等宽数字对齐；确认 `Gelasio Italic` 仅用于 *Prism* 字标；
- **细节专项检查**：暗色浮层顶部 `1px` 高光清晰可见；图谱反例节点底色完全不透明无穿透线条；移动端底栏悬浮居中且独立语音球在 4 个 Tab 间位置零抖动。

### 9.2 性能与资源占用量化红线

所有冷启动基准均以隔离空库与 5,000 条笔记合成大库（含 100 张附件引用）分别测 5 次取中位数：

| 指标 | Windows x64 合格线（目标值） | Android 模拟器/真机合格线（目标值） |
|---|---|---|
| 空库冷启动至可交互首屏 | `≤ 600 ms`（目标 `≤ 450 ms`） | `≤ 350 ms`（目标 `≤ 280 ms`） |
| 5,000 条大库冷启动至输入框可打字 | `≤ 700 ms`（渐进水合） | `≤ 500 ms`（渐进水合） |
| 首页静置常驻内存（RSS / Private Bytes） | `≤ 120 MB`（单进程，无 Node / Chromium） | `≤ 140 MB` |
| 本地 FTS5 按字查找耗时（5,000 条库） | `≤ 50 ms` | `≤ 60 ms` |
| 列表与图谱滚动帧率（P99 帧耗时） | `60fps`（`< 16.6 ms`） | `60/120fps`（Impeller 零着色器卡顿） |
| 桌面小部件 / 桌角小窗常驻内存 | `≤ 15 MB`（独立 Win32 小窗） | `≤ 5 MB`（原生 `RemoteViews`） |
| 关窗至进程退出（含未保存草稿落盘） | `≤ 200 ms` 且重启 100% 恢复输入文本 | 退后台 `≤ 100 ms` 完成草稿事务落盘 |

### 9.3 功能、协议与平台专项验收清单

1. **离线与同步完整性**：断网可写笔记、记日程、按字搜索、修改草稿；联网后先收完多页 `purgeAfter` 再上传 Outbox；同操作号重试零重复；双端同改一条笔记精确触发并排冲突界面且三种解决方式均正确落库。
2. **安全与隐私边界**：
   - 核查网络抓包：`local: true` 笔记、未发送草稿、普通过滤词**绝不产生任何出站请求**；
   - 核查桌面小部件与锁屏通知：仅含授权公开日程或通用提示文案，不含任何笔记/消息正文；
   - 核查 Windows 任务栏 Alt+Tab 缩略图与锁屏状态：展示 DWM 隐私遮罩而非真实内容；
   - 核查常规日志文件：零原文、零 Token、零完整提示词。
3. **中文输入法（IME）与键盘专项**：
   - Windows 实测微软拼音（及至少一款第三方输入法如微信输入法/Rime）：在主对话输入框、笔记专注写作与搜索框中，拼音组合态候选窗位置准确、退格/回车选词不误触发发送、选区复制粘贴正常；
   - Android 实测系统输入法弹起与收起：底部语音/发送栏紧贴键盘零闪烁、无内容被遮挡。
4. **旧库无损升级验证**：
   - 准备含真实加密结构（含本机私密笔记、未发草稿、已配对凭据、预约闹钟）的 1.3 Windows DPAPI `prism.sqlite` 与 Android `Vault.java` `prism.sqlite`，执行 2.0 首次启动迁移，验证 100% 零丢失且旧文件原封保留。
5. **安静规则核验**（对照 [架构 §6.4](../bot-architecture.md#L446-L464)）：模拟 10 天未打开且服务端存在新整理的场景，打开后确认无未读红点轰炸、无积压提醒、无问候弹窗；约好提醒准时且仅提醒一次。

---

## §10 移交其他 Agent 的执行检查单

在开始编写代码前，承接实施的 Agent 应先完成以下自检：

- [ ] 已完整通读本文件与 [`prototypes/`](prototypes/) 下全部 8 张 HTML 原型（可用浏览器或源码查看每一处布局、间距与状态）；
- [ ] 已确认本机工具链就绪（`flutter doctor` 通过、Windows Visual Studio C++ 构建工具与 Android SDK 可用）；
- [ ] 明确当前要实施的 Phase（0 → 5 严禁跳步），先跑通该阶段的单测/Golden/集成门禁后再进入下一阶段；
- [ ] 绝不擅自修改 `generation/core/` 后端协议或破坏既有 Oracle 服务兼容；
- [ ] 绝不引入 Material 默认视觉风格、抽象文艺命名、相似度假连线、或向小部件/日志泄露私密正文。
