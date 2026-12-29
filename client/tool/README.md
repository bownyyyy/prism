# 客户端工具

在 `generation/client/` 下用 PowerShell 7 运行。当前正式分发和验收入口见 [Phase 6](../verification/PHASE-6-VOICE-CLEANUP.md)。历史阶段的对照图、测试记录仍可在 `verification/` 查阅。

| 命令 | 用途 |
|---|---|
| `flutter pub get` | 按锁文件准备 Dart 包和插件注册表 |
| `python tool/check_source.py source` | 校验直接依赖、完整锁文件依赖图、插件、颜色、字体、日志及已移除的识别接口 |
| `python tool/check_ui_glyphs.py` | 检查界面符号在五个 Noto 字体中的覆盖 |
| `python tool/check_source.py gradle` | 读取已经执行的 Gradle 单测 XML，核对六个变体 |
| `pwsh -NoProfile -File tool/build_release.ps1 -VerifyInstall` | 构建双端，生成 ZIP、安装包、已签名 APK 和校验清单，隔离安装并比对文件 |
| `python tool/release_package.py audit` | 在此构建机复核 `dist`、正式构建目录、1.3 签名、Inno 文件表和三种 ABI |
| `pwsh -NoProfile -File tool/test_audio_capture.ps1` | 在 VS 开发环境编译 WinMM 生命周期测试，使用合成输入和真实句柄，不打开麦克风 |
| `python tool/windows_smoke.py` | 验证 Release 单实例唤起、草稿、未配置和仅限回环的离线场景，保存当前窗口截图 |
| `python tool/check_artifacts.py`、`python tool/check_sqlcipher.py` | 检查已构建的双端调试包，正式包用上述发布审计 |
| `dart run tool/verify_crash_recovery.dart` | 在隔离库验证异常终止后的事务恢复 |
| `dart run tool/benchmark_phase1.dart` | 按需测量历史数据层样本，不作为日常发布门槛 |

- 发布脚本保留 `build/phase1`，使用本机 SDK、JDK 17、VS、Inno Setup 和现有开发签名。可用 `-PackageOnly` 复用已经构建的双端 Release。脚本不上传安装包，不连接生产服务。
- Windows 测试依赖 pywin32、Pillow 和 ripgrep。需要容纳 1220 × 800 逻辑像素的独立窗口。脚本仅操作自身启动的 QA 窗口及项目下随机目录，不使用系统剪贴板。离线测试只给临时库写入回环地址和随机设备标识。
- 字体工具版本见 [requirements-fonts.txt](requirements-fonts.txt)。`python tool/prepare_fonts.py --check` 校验已打包的字体和授权。`flutter test tool/prepare_icons.dart` 与 `python tool/prepare_widget_mark.py` 仅在需要重建图标时运行。
