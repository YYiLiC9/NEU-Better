# 应用更新与发布

## 客户端更新机制

- **检查更新**：通过 GitHub Releases API 获取最新正式版（忽略 draft / prerelease），Tag 严格使用 `vX.Y.Z`。
- **国内镜像池**：镜像前缀来自仓库根目录 `mirrors.json` 的 `apiProxies` / `downloadProxies` / `rawProxies` 三组列表（仅允许 HTTPS，每组最多 12 条）。客户端由 `GitHubMirrorRegistry` 从 `master` 分支竞速拉取并本地缓存为 `update_mirrors.json`，默认 6 小时刷新一次；远端不可用时回退内置默认镜像，最后兜底 GitHub 直连。
- **多镜像竞速与下载**：检查更新时并发请求各 API 镜像，最先返回合法结果者胜出；下载前用 `Range: bytes=0-0` 并发探测各下载镜像延迟并剔除返回 HTML 或长度异常的假镜像，随后按优选顺序下载，失败自动切换下一个源。
- **完整性校验**：下载支持断点续传，安装包按 `size` 与 GitHub 返回的 `SHA-256` 摘要（`digest` 字段）校验；Android 安装前还会原生校验包名、版本号递增与签名证书一致；Windows 自动区分安装版与便携版并支持更新失败回滚。
- **插件目录**：与更新共用 `rawProxies` 镜像池，固定读取 `master` 分支 `plugins/index.json`；失败依次回退本地缓存 `plugins_catalog.json` 与随包清单 `assets/plugins/index.json`。

> `mirrors.json` 与 `plugins/index.json` 均固定读取 `master` 分支，功能分支上的修改需合并进 master 并推送后才会生效。

## 发布步骤

1. 确认待发布改动已合并进 `master`，并同步更新 `README.md` / 文档中的版本与功能说明。
2. 在 `pubspec.yaml` 中提高版本号和 Android 构建号（例如 `0.5.3+10`，构建号必须严格递增）。
3. 运行静态检查与测试，必须全部通过：
   ```powershell
   .\tools\flutter.cmd analyze
   .\tools\flutter.cmd test
   ```
4. 构建分发安装包（Android APK 需与历史发布包使用同一签名证书；本机构建默认使用 `.tools/android-home/debug.keystore`，换机器发版需注意签名一致性）：
   ```powershell
   .\tools\flutter.cmd build apk --release
   .\tools\flutter.cmd build windows --release
   ```
5. 准备 Release 附件（命名保持规范，客户端按扩展名与名称识别）：
   - Android：将 `build/app/outputs/flutter-apk/app-release.apk` 重命名为 `NEU-Better-<版本>-android.apk`。
   - Windows 便携包：把 `build/windows/x64/runner/Release/` 目录下的文件（`NEUBetterPro.exe`、根目录各 `.dll`、`native_assets.json` 与整个 `data/` 目录）直接压进 ZIP 根目录（不要多套一层外层文件夹），命名为 `NEU-Better-<版本>-windows-x64.zip`。可用一行命令生成：
     ```powershell
     Compress-Archive -Path "build/windows/x64/runner/Release/*" -DestinationPath "dist/NEU-Better-0.5.3-windows-x64.zip" -Force
     ```
   - Windows 安装器（安装 Inno Setup 6 后运行，脚本会自动读取 `pubspec.yaml` 版本或通过 `-Version` 指定）：
     ```powershell
     .\tools\build_windows_installer.ps1 -Version 0.5.3 -NoBuild
     ```
     产物在 `dist/NEU-Better-<版本>-x64-installer.exe`。
6. 在 GitHub 仓库 `YYiLiC9/NEU-Better` 创建正式 Release：
   - Tag 格式为 `v<版本号>`，例如 `v0.5.3`（客户端从 tag 解析版本号，请严格使用 `vX.Y.Z`）。
   - 上传上述 3 个附件，填写中文更新说明，保存并发布为正式 Release（不要勾选 Pre-release）。
   - 发布后可用 `gh release view v<版本号>` 核对附件齐全且 GitHub 已生成 `sha256` 摘要。
   - 客户端启动时或点击「设置 → 检查更新」即可发现并下载新版本。
