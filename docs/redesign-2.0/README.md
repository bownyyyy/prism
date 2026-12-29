# Prism 2.0 客户端重构与设计交付包

本目录是 **Prism 2.0 双端客户端（Windows + Android）** 的独立、自包含实施基线，供未参与前期设计讨论的研发人员或编码 Agent 直接读取并完成重构。

> **重要范围边界**：本轮仅重构 Windows 与 Android 双端客户端，**后端自托管服务（PostgreSQL 18 + Node `prism-core` + 隔离 Codex 执行器 + E1 向量容器）保持既有协议不变**，零后端破坏性变更。

## 1. 文件清单与阅读顺序

请严格按以下顺序阅读：

1. **[技术实施方案（唯一权威实施文档）](IMPLEMENTATION-SPEC.md)**
   完整涵盖技术栈决策、整体架构、目录与模块划分、92/5/3 设计系统与精确色值、8 大界面与 12 种动态视图规范、Windows/Android 差异化适配与原生桥接契约、旧加密库无损迁移、服务端协议对接、分阶段开发路线图及量化验收标准。
2. **[高保真 HTML 交互设计原型（v3 定稿，共 8 张）](prototypes/)**
   所有 8 张原型均已在浅色/深色、侧栏展开/折叠与 5 套强调色下完成验证，是视觉布局、间距节奏与微交互的权威参照：
   - [01 · 今日（主工作台）](prototypes/prism-v3-01-today.html) — 可折叠左侧边栏 + 今日日光时间轴 + 连续 AI 对话双栏工作台
   - [02 · 笔记库](prototypes/prism-v3-02-notes.html) — 本地/语义双模检索 + 纯净阅读纸面 + 历史呼应卡片 + 语境问助手第三栏 + 专注写作
   - [03 · 集合与主题](prototypes/prism-v3-03-collections.html) — 画廊视图 / 结构化表格（含计算扩展） / 主题策展墙（12 种动态视图样板）
   - [04 · 知识图谱](prototypes/prism-v3-04-graph.html) — 局部语义邻域画布（不透明卡片 + 分语义贝塞尔连线） + 右侧详情检查器
   - [05 · AI 助手 · 任务中心](prototypes/prism-v3-05-tasks.html) — 四级优先队列 + 版本守卫答复 + 核验交付物与资源回执
   - [06 · AI 助手 · 身份/记忆/权限/活动](prototypes/prism-v3-06-assistant.html) — 运行状态与索引遥测 + Soul/协作记忆/自动化 + 四类权限矩阵 + 可撤销活动记录
   - [07 · Android 移动端全景与小部件](prototypes/prism-v3-07-mobile.html) — 底部悬浮磨砂四标签栏 + 右下角独立高对比语音球 + 语音转写底表 + 双端桌面小部件
   - [08 · 设置与外观定制](prototypes/prism-v3-08-settings.html) — 92/5/3 色彩架构与 5 预设/自定义 Hex 换肤 + 服务器/设备/邀请码 + 并排离线冲突比对器

## 2. 已锁定的核心决策摘要

| 决策项 | 锁定结论 |
|---|---|
| **前端核心技术栈** | **Flutter（Dart 3.11+ / Flutter 3.41+）+ 双端差异化外壳（Adaptive Shell）+ 轻原生平台桥（Windows C++/Win32、Android Kotlin）** |
| **本地数据与同步层** | **纯 Dart 本地领域层 + SQLite FFI（加密）+ 原生 DPAPI / Keystore 密钥桥**（彻底移除 Windows 端内置 `node.exe`） |
| **设计风格基线** | 参考 Codex / Antigravity / Orca 的现代克制美学：**92% 中性灰阶 + 5% 语义状态 + 3% 用户可自定义强调色**，禁用 Material 默认水波纹皮肤 |
| **文案与命名原则** | 严格使用自然直白的日常中文：**今日、笔记库、知识图谱、AI 助手、设置**；禁止使用抽象文艺生造词（如「流、库、脉、枢」） |
| **导航结构** | Windows 采用**可折叠左侧边栏（`216px ↔ 58px`）** + 框架化多栏分屏；Android 采用**底部悬浮磨砂四标签栏 + 右下角独立语音球** |
| **目标工程目录** | 新建于 `generation/client/`，与历史 `generation/windows-native/` 和 `generation/android/` 物理隔离，直至 Phase 5 验收切流 |

## 3. 上游背景文档（按需查阅）

实施文档已提取全部必备协议与数据契约；如需追溯产品初衷或后端实现细节，可查阅：
- 产品愿景：[VISION.md](../../../VISION.md)
- 工程架构 0.2：[bot-architecture.md](../bot-architecture.md)
- 数据模型 0.2：[bot-data-model.md](../bot-data-model.md)
- 现行协议契约：[CONTRACT.md](../../../generation/CONTRACT.md) · [BOT-CONTRACT.md](../../../generation/BOT-CONTRACT.md)
- 既有 1.3 原生端实现参考：[NATIVE-NEXT.md](../../../generation/NATIVE-NEXT.md) · [ANDROID-NATIVE.md](../../../generation/ANDROID-NATIVE.md)
