# 应用更新发布

更新和插件目录分别发布。应用更新的入口是 GitHub 最新正式 Release 里的 `neu-better-update.json`，直连与两条镜像使用同一个入口。

## 准备发布

1. 在 `pubspec.yaml` 中提高应用版本和 Android 构建号。预备上次正式发布的 Android APK 供兼容性检查。
2. 在 PowerShell 7.2 或更高版本运行 `tools/build_update_release.ps1 -SigningKeyFile <私钥 PEM> -PreviousAndroidApk <上次发布的 APK>`。也可用 `-ReleaseNotesFile` 提供 UTF-8 更新说明。需要 Inno Setup 6 和项目工具链。
3. 使用发布侧保存的 RSA 私钥签署清单。两端程序均在构建时嵌入对应公钥。后续发布使用同一更新清单签名密钥，私钥存放在发布环境。Android APK 的签名证书独立于更新清单签名，脚本会验证 APK 能覆盖安装上次发布版。
4. 创建标签为 `v<版本>` 的 GitHub Release 草稿，将脚本生成目录中的 EXE、ZIP、APK 和 `neu-better-update.json` 一起上传。附件齐全后发布为最新正式版本。保留脚本生成的附件名称。

日常 `tools/flutter.cmd build` 可构建两个平台。用于分发的构建通过 `build_update_release.ps1` 注入更新公钥。

签名清单默认有效 365 天。发布可用 `-ValidDays` 调整；渠道长期没有新版本时，需及时续签清单，延续镜像检查能力。

## 发布验证

- Windows 安装版从 `0.4.3` 升到目标版本时使用旧客户端的静默调用。从目标版本再升到下一版时验证交互向导、固定目录及确认前取消。
- Windows ZIP 版检查自定义目录、覆盖失败恢复和旧用户数据保留。
- Android 实测旧 APK 覆盖安装、退到后台和锁屏下载、通知冷启动、安装授权和取消后重试。
- 切断 GitHub 直连，验证三种安装包均能通过镜像完成验签、下载和安装。发布前运行项目的 analyze、test 和两项 release 构建检查。
