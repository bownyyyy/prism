# Prism 2.0 · Windows 与 Android 客户端

在 `generation/client/` 中运行。工程使用 Flutter 3.41.1、Dart 3.11.0，版本 `2.0.0+20000`。默认启动进入今日。首次启动会创建独立的 2.0 加密资料库，未配对时可以离线写作。正式版首次打开时会只读检查本机的 1.3 加密库，在独立的 2.0 库内事务迁移。原库留在原位。测试版默认跳过旧库。验收记录见 [Phase 0 组件](verification/PHASE-0.md)、[Phase 1 数据与协议](verification/PHASE-1.md)、[Phase 2 双端应用](verification/PHASE-2.md)、[Phase 3 图谱与助手](verification/PHASE-3.md)、[Phase 4 集合与主题](verification/PHASE-4.md)、[Phase 5 原生接入与发布](verification/PHASE-5.md) 和 [Phase 6 讯飞流式听写与清理](verification/PHASE-6-VOICE-CLEANUP.md)。[离线验收报告](verification/PHASE-5.html)可展开每组五轮读数，[截图索引](verification/phase5/index.html)可筛选主题与布局。

```powershell
flutter pub get
flutter build windows --debug
.\build\windows\x64\runner\Debug\prism_client.exe --qa local-test
```

Windows 测试请始终显式传入 `--qa <名称>`，名称限字母、数字、下划线和连字符。再次使用同名可重新打开隔离库。只有 QA 加上 `--legacy-vault <绝对路径>` 才会导入指定的合成旧库。使用 `--capture` 进入可编辑的记录面板，`--voice` 冷启动后会尝试讯飞流式听写。导出明文 JSON 前会说明包含的个人内容和附件范围。

- 在今日输入框中按 Enter 换行，Ctrl+Enter 发送，Ctrl+Shift+Enter 存笔记。选中「仅本机」后禁用发送。输入法组合态下不提交。手机语音球可以从四个主页面打开，听写后由本人明确保存或发送。
- Ctrl+K 搜索本机内容和跳转，Ctrl+H 查历史会话，Ctrl+B 切换侧栏，Ctrl+N 写笔记。Ctrl+1 到 4 切换主页面，Ctrl+J 进入 AI 助手，Ctrl+, 打开设置，Esc 逐层返回。
- 笔记库默认使用本机文字查找。切到按意思查找后，只有主动提交查询才访问个人服务器的召回接口。仅本机记录、未发送的草稿和听写片段不会进入同步队列。
- 通过设置连接自己的 HTTPS 服务器。配对会触发同步，普通笔记与已发送消息会上传。配对凭证保存在加密库内。「外观」中可控制 Windows 任务栏隐私缩略图、托盘和桌角小窗，或 Android 截屏保护。手机在没有精确闹钟权限时使用约略提醒，通知被禁用时保留待登记状态。只有主动公开的日程和长期目标会进入系统小部件。「设备与数据管理」中可核对迁移时间并取消独立的旧版提醒。
- 知识图谱仅显示有据可查的已确认联系。点击邻居切换中心，方向键平移，+ 和 - 缩放，Home 回到起点，Esc 返回上个节点。手机支持双指缩放，字号放大到 130% 或空间不足时切换为分组列表。
- AI 助手可以查看任务、回答问题、修改相处方式和记忆、调整权限与定时任务、按版本撤销活动。今日的待答入口可直接跳转。收到新问题后，先前的回答保留在本机「旧版草稿」中。等待时间、设备或资料变化的任务没有答框。
- 电脑上点「常用集合」，手机上从笔记库点「集合 · 主题」。也可以点搜索结果或助手给出的集合、主题和视图。新建集合时可以沿用已有字段、从名称开始，或只收录笔记。表头的加号新建视图，更多选项中可管理字段、筛选与排序、看建立记录或进入扩展管理。
- 电脑表格可以拖动列边调整宽度，双击还原。点文字、日期或数字可在原位修改，Enter 或勾选保存，Esc 取消。手机表格横滑时保留首列，可以直接跳到计算列或切换成卡片。看板支持拖放、卡片菜单和 Alt+M，手机可长按卡片后拖到相邻列的提示上。
- 地图只在本机绘制坐标，缺经纬度时按地点显示。确认「在地图中查看」后只把坐标交给系统应用。扩展管理可看声明、启停和查看旧版，确认回退会将旧设置另存为新修订。手机按需向个人服务器读取历史，不改变正常同步的位置。

## 工程入口

| 位置 | 内容 |
|---|---|
| [lib/main.dart](lib/main.dart) · [lib/app.dart](lib/app.dart) | 首帧计时、错误脱敏、中文本地化、Riverpod、GoRouter、主题装配 |
| [lib/shell](lib/shell/) · [lib/state](lib/state/) | 自适应外壳、命令面板、会话抽屉、听写、渐进启动和分区订阅 |
| [lib/features](lib/features/) | 今日、笔记库、知识图谱、AI 助手、设置与附件预览 |
| [集合与主题](lib/features/collections/) · [动态视图](lib/features/dynamic_views/) | 12 种视图、7 种字段、计算列和扩展管理。见 [数据投影](lib/data/worker/collection_requests.dart)、[编辑命令](lib/data/worker/collection_commands.dart) 和 [扩展请求](lib/data/worker/extension_requests.dart) |
| [lib/gallery.dart](lib/gallery.dart) · [lib/gallery_app.dart](lib/gallery_app.dart) | 组件示例保留独立入口，供原有 Golden 和交互测试使用 |
| [lib/core](lib/core/) | 常量、支持 IANA 时区的可注入时钟、ID 校验与生成、只收录固定字段的日志 |
| [lib/design_system](lib/design_system/) | 中性与语义色、强调色、排版、动效、图标及[九组组件](lib/design_system/components/) |
| [lib/domain](lib/domain/) | 不可变修订、来源与权限、明确日程、试排、已确认关系、公开小部件快照 |
| [lib/data/worker](lib/data/worker/) | 常驻 Isolate、类型化请求、启动草稿和增量变更 |
| [lib/data/db](lib/data/db/) | SQLCipher、FTS5、离线修订和命令、加密附件、删除清理 |
| [lib/data/network](lib/data/network/) | 1.3 HTTP、同步、仅内存的 NDJSON 预览 |
| [lib/data/migration](lib/data/migration/) · [lib/platform](lib/platform/) | 两种 1.3 旧库导入器和原生能力接口 |
| [test](test/) | 单元、组件、像素与真实字体 Golden 测试 |

使用 `context.prism` 取色，`context.hairline` 取一物理像素，`context.topLight(...)` 绘制深色顶部内高光。日程采纳采用外部控制的 `submitting` 和 `adopted`，调用方应在收到提交回执后再置为已采纳。冲突视图接受多段 UTF-16 `TextRange`。未提供分段时，按完整字符保留公共前缀与后缀，高亮中间的一处连续改动。

## 数据层接入

应用通过 `ClientHost` 和 `DataWorker.openPlatform` 接入私有目录和密钥。Windows 使用当前用户 DPAPI，Android 使用 AndroidKeyStore 封装独立的 SQLCipher 密钥。测试使用独立目录和一次性 32 字节随机密钥调用 `DataWorker.open`，传入的可写字节数组会被清零。HTTP 仅允许测试显式启用回环地址。保持每个资料库一个 Worker。Windows 原生桥在 [windows/runner/prism](windows/runner/prism/)，Android 原生桥在 [android/app](android/app/)。离线提醒独立于 Flutter 引擎投递，锁屏和通知只显示「到了你约好的时间」。

- 首次打开通过 `worker.boot` 读取偏好和主草稿。附件用占位符表示，需要内容时发 `GetDraft` 或 `GetMedia`。调用 `HydrateToday` 读取当日日程、最近 30 条主对话消息与当前工作。笔记、历史、活动和图谱可分别分页。
- 通过 `worker.send(...)` 提交 [请求](lib/data/worker/requests.dart)。`SaveEdits` 默认是局部编辑，修改已有对象必须给出当前 `expected`。复用同一 `opId` 可安全重试。提交正文时保留已有附件占位，显式替换附件才用 `replaceMedia`。手机延迟附件笔记只允许改正文与 `just`。
- `PairDevice` 立即同步。应用进入和离开前台时发 `SetForeground(true/false)`。仅订阅 `worker.changes` 的编号和类型按需更新。`worker.previews` 单独提供临时片段，空文字表示撤去当前运行的预览。退出前等待 `worker.close()`。
- `FindLocal` 只访问本机。`Recall` 仅供用户主动按意思查找。引用区间采用码点左闭右开，交给编辑器前通过 `Passage.units` 转换为 UTF-16。
- 视图读取 `LoadCollection` 的权限投影。未知声明显示只读列表。表格可在 `view.data.computed` 中声明计算列，新建表格时可将标量字段对应到已安装插件的参数。客户端只向已配对的个人服务器提交 `POST /api/compute`，收到有效返回后显示计算值。插件代码只在声明检查器中作为文本展示。完整示例和验证范围见 [Phase 4](verification/PHASE-4.md)。

## 复验

```powershell
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
dart test test/integration -r expanded
dart run tool/verify_crash_recovery.dart
dart run tool/benchmark_phase1.dart
flutter build windows --debug
flutter build apk --flavor qa --debug --no-pub
python tool/check_sqlcipher.py
python tool/check_artifacts.py
python tool/check_ui_glyphs.py
```

Windows 调试程序位于 `build/windows/x64/runner/Debug/prism_client.exe`，运行时保留同目录的 DLL 和 `data/`。Android 调试包位于 `build/app/outputs/flutter-apk/app-qa-debug.apk`，包名 `app.prism.generation.nativeapp.qa`，与正式客户端隔离。

集成测试使用 Node 24、已有的 `generation/node_modules` 和真实 `generation/core/service.mjs`，仅启动回环内存库。SQLCipher 由 `sqlite3` 的原生资源构建钩子打包。若环境代理导致钩子下载超时，可在 `flutter pub get` 后执行 `python tool/check_sqlcipher.py --prefetch`，按包内哈希校验同一上游发布文件。运行基准、Dart 测试与崩溃验证时依次执行，避免 Windows 下不同进程同时覆盖已加载的 DLL。

## 语音听写与发布

点语音球、麦克风或波形开始听写，点波形收尾。手动编辑、锁屏或切到后台时停止采集。网络中断会保留已识别文字，单段上限 55 秒。只有主动发送或保存后，文字才会进入相应业务流程。麦克风用原生 WinMM 和 AudioRecord 采集，音频从设备通过 WSS 直达讯飞，个人服务器只签发凭证。

配对后优先向个人服务器请求短期凭证。服务器未配置或设备未配对时可在「设置 → 语音听写」保存本机备用凭据。当前设备的 DPAPI 或 AndroidKeyStore 保护 SQLCipher 库，配置不同步、不导出。离线、撤权、签票次数用尽时请先直接输入文字。服务端配置方式和实测边界见 [Phase 6](verification/PHASE-6-VOICE-CLEANUP.md)。

在 PowerShell 7 执行下列命令。Windows 录音测试在内存中模拟 WinMM 驱动，使用真实内核句柄和 Flutter 编码器，不打开物理麦克风。隔离截图流程需要系统允许新窗口以 1220 × 800 逻辑像素显示。保留 build/phase1 内的离线 Gradle 与 Android 缓存。安装验证使用独立临时目录，禁用快捷方式和卸载注册。运行脚本需本机已安装 Inno Setup、pywin32、Pillow、ripgrep、Android SDK 和 JDK 17。

```powershell
python tool/check_source.py source
pwsh -NoProfile -File tool/build_release.ps1 -VerifyInstall
python tool/release_package.py audit
pwsh -NoProfile -File tool/test_audio_capture.ps1
python tool/windows_smoke.py
```

- 安装包、便携 ZIP、Android APK 与校验清单位于 [dist](dist/)。Windows 应用标识为 `Prism.Generation.2`，默认安装到当前用户的 `Programs\Prism-Next`。旧版程序和旧库可保留。两个版本不应同时编辑同一配对资料。2.0 的新输入不会回写 1.3。
- Android 正式包沿用 `app.prism.generation.nativeapp`。Gradle 先生成未签名 APK，脚本只读复用本机旧版开发签名，经签名和旧 APK 证书对比后才放入发行目录。其他构建机可通过进程环境变量 `PRISM_STORE` 与 `PRISM_STORE_PASS` 指定相同身份的 PKCS12，避免在源码、命令行或 Gradle 文件中存放签名口令。
## 字体与视觉基线

六份 TTF 和原版 OFL 已随工程提供，运行时无需访问字体服务。重建需要 Python 3.12 和 [tool/requirements-fonts.txt](tool/requirements-fonts.txt) 中固定的两项依赖。

```powershell
python -m pip install -r tool/requirements-fonts.txt
python tool/prepare_fonts.py --check
```

移除 `--check` 才会写入字体和许可。运行 `flutter test tool/prepare_icons.dart` 可用同一个棱镜画笔重建 Android 与 Windows 启动图标。
