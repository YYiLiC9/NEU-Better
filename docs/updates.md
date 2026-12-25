# 应用更新发布

客户端通过 GitHub Releases API 检查最新正式版本（直连失败时自动走 `gh-proxy.com` 镜像），下载时同样支持镜像加速与断点续传。安装包按 `size` + GitHub 返回的 `SHA-256` 摘要校验完整性；Android 安装前还会校验包名、版本号和签名证书与当前应用一致。

## 发布步骤

1. 在 `pubspec.yaml` 中提高版本号和 Android 构建号（例如 `0.4.4+7`）。
2. 构建分发安装包（Android APK 需与历史发布包使用同一签名证书；本机构建默认使用本机证书，换机器发版需注意签名一致性）：
   ```powershell
   .\tools\flutter.cmd build apk --release
   .\tools\flutter.cmd build windows --release
   ```
3. 准备 Release 附件（命名保持规范，客户端按扩展名识别）：
   - Android：将 `build/app/outputs/flutter-apk/app-release.apk` 重命名为 `NEU-Better-<版本>-android.apk`。
   - Windows 便携包：把 `build/windows/x64/runner/Release/` 目录下的文件（`NEUBetterPro.exe`、根目录各 `.dll`、`native_assets.json` 与整个 `data/` 目录）直接压进 ZIP 根目录（不要多套一层外层文件夹），命名为 `NEU-Better-<版本>-windows-x64.zip`。可用一行命令生成：
     ```powershell
     Compress-Archive -Path "build/windows/x64/runner/Release/*" -DestinationPath "dist/NEU-Better-0.4.4-windows-x64.zip" -Force
     ```
   - Windows 安装器（可选，安装 Inno Setup 6 后运行）：`.\tools\build_windows_installer.ps1 -NoBuild`，产物在 `dist/NEU-Better-<版本>-x64-installer.exe`。
4. 在 GitHub 仓库 `YYiLiC9/NEU-Better` 创建正式 Release：
   - Tag 格式为 `v<版本号>`，例如 `v0.4.4`（客户端从 tag 解析版本号，请严格使用 `vX.Y.Z`）。
   - 上传上述附件，保存并发布为正式 Release（不要勾选 Pre-release）。
   - 发布后客户端启动时或点击「设置 → 检查更新」即可发现并下载新版本。