# 客户端工具

## 发布与更新

- 从仓库根目录运行 `pwsh scripts/release.ps1 -Version 2.1.0 -DryRun` 可检查干净的工作树、版本号和发布标签。去掉 `-DryRun` 后会更新版本与变更记录，创建提交和注释标签。只有显式使用 `-Push` 才会推送主分支及标签。
- 标签推送会复用完整 CI。手动运行 Release 时请选择现有标签，或填写与所选提交相同的标签。预发布标签支持 `-alpha.1`、`-beta.1`、`-rc.1` 等后缀，稳定版客户端只检查正式发布。
- 在 GitHub Actions 中配置 `PRISM_SIGNING_P12_BASE64`、`PRISM_SIGNING_PASSWORD` 两项机密。证书指纹默认沿用原有 Android 安装身份。需要覆盖时将 64 位小写十六进制指纹写入仓库变量 `PRISM_EXPECTED_CERT_SHA256`。签名仅在构建完成后执行。
- 本地从 `client/` 运行 `pwsh tool/build_release.ps1 -WindowsOnly` 构建和审计 Windows 包。可加 `-PreviousManifest <path>`，旧清单缺少文件哈希表时再加 `-PreviousZip <path>`。跨平台签名工具读取 `JAVA_HOME`、`ANDROID_HOME`、`PRISM_STORE` 和 `PRISM_STORE_PASS`，可用 `PRISM_PREVIOUS_APK` 额外比对旧版证书。请勿将签名配置写入项目文件。
- 双端产物准备好后，`python tool/build_manifest.py --reuse-delta` 会校验现有增量包并生成 `dist/release-manifest.json` 和 `dist/SHA256SUMS`。增量包只包含新增或变化的文件，移除文件时仅提供完整安装包。
- 可选镜像按 GitHub 路径转发。客户端在镜像前缀下请求 `bownyyyy/prism/releases/latest/download/release-manifest.json`，并对 GitHub 安装包使用相同前缀。镜像可以提供清单和软件，务必使用可信来源。更新偏好和临时文件只保存在本机。

## 本地验证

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
