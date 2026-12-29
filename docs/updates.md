# 应用更新与发布

## 客户端更新机制

- **检查更新**：通过 GitHub Releases API 获取最新正式版（忽略 draft / prerelease），Tag 严格使用 `vX.Y.Z`。
- **国内镜像池**：镜像前缀来自仓库根目录 `mirrors.json` 的 `apiProxies` / `downloadProxies` / `rawProxies` 三组列表（仅允许 HTTPS，每组最多 12 条）。客户端由 `GitHubMirrorRegistry` 从 `master` 分支竞速拉取并本地缓存为 `update_mirrors.json`，默认 6 小时刷新一次；远端不可用时回退内置默认镜像，最后兜底 GitHub 直连。
- **多镜像竞速与下载**：检查更新时并发请求各 API 镜像，最先返回合法结果者胜出；下载前用 `Range: bytes=0-0` 并发探测各下载镜像延迟并剔除返回 HTML 或长度异常的假镜像，随后按优选顺序下载，失败自动切换下一个源。
- **完整性校验**：下载支持断点续传，安装包按 `size` 与 GitHub 返回的 `SHA-256` 摘要（`digest` 字段）校验；Android 安装前还会原生校验包名、版本号递增与签名证书一致；Windows 自动区分安装版与便携版并支持更新失败回滚。
- **插件目录**：与更新共用 `rawProxies` 镜像池，固定读取 `master` 分支 `plugins/index.json`；失败依次回退本地缓存 `plugins_catalog.json` 与随包清单 `assets/plugins/index.json`。

> `mirrors.json` 与 `plugins/index.json` 均固定读取 `master` 分支，功能分支上的修改需合并进 master 并推送后才会生效。

## 签名管理（重要）

正式包必须始终使用同一把签名证书，否则已安装用户无法覆盖升级。

- 证书指纹（SHA-256）：`8887585C9E84E4067C3DAC537483C69C84F9BCDE2126586732008FF7EFA288CF`
- 证书有效期：2026-12-29 至 3025-12-29（999 年），RSA 4096 / SHA384withRSA，DN `CN=NEU Better, OU=Release, O=NEU Better, L=Shenyang, ST=Liaoning, C=CN`。
- 本机密钥位置：`.tools/keys/neubetter-release.jks`（工程内，`.tools/` 已被忽略），别名 `neubetter`；密码记录在 `.tools/keys/credentials.txt`，**必须转存到团队密码库或离线介质**，丢失后无法恢复。
- CI 使用仓库 Secrets：`ANDROID_KEYSTORE_BASE64`（密钥文件 base64）、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`；仓库 Variable：`ANDROID_SIGNING_SHA256`（上面的指纹，用于构建后校验）。
- `android/key.properties` 只在本机存在（已忽略），模板见 `android/key.properties.example`。缺失时本地 `flutter build apk --release` 会回落到调试密钥并打印警告；CI 通过 `ORG_GRADLE_PROJECT_requireReleaseSigning=true` 强制要求正式密钥，缺少即失败。
- 历史上 0.5.3 及更早版本使用已丢失的调试密钥（`735B50F9…AB9E2A76`）签名，因此从下一版起是一次性换钥：老用户需要卸载后重装（应用内更新会给出明确提示）。
- 今后不得再更换证书；确需更换应放到 1.0 之类的大版本，并提前公告。

## 发布步骤

1. 确认待发布改动已合并进 `master`，并同步更新 `README.md` / 文档中的版本与功能说明。
2. 在 `pubspec.yaml` 中提高版本号和 Android 构建号（例如 `0.5.3+10`，构建号必须严格递增）。
3. 推送形如 `v0.5.4` 的 tag，由 [`.github/workflows/release.yml`](../.github/workflows/release.yml) 自动完成：
   - 校验 tag 与 `pubspec.yaml` 版本一致、版本高于最新发布；
   - `flutter analyze` 与 `flutter test`；
   - 用仓库密钥构建 Android APK，`apksigner` 校验签名指纹与 `ANDROID_SIGNING_SHA256` 一致；
   - 构建 Windows 便携包并压缩为 ZIP；
   - 上传附件并创建正式 Release。
4. 需要本地验证时：
   ```powershell
   .\tools\flutter.cmd analyze
   .\tools\flutter.cmd test
   .\tools\flutter.cmd build apk --release
   .\tools\flutter.cmd build windows --release
   ```
   产物为 `build/app/outputs/flutter-apk/app-release.apk` 与 `build/windows/x64/runner/Release/`。
5. 附件命名（客户端按扩展名与名称识别）：
   - Android：`NEU-Better-<版本>-android.apk`
   - Windows 便携包：`NEU-Better-<版本>-windows-x64.zip`（把 `build/windows/x64/runner/Release/` 下的文件直接压进 ZIP 根目录，不要多套一层外层文件夹）
   - Windows 安装器（可选，安装 Inno Setup 6 后）：`.\tools\build_windows_installer.ps1 -Version 0.5.4 -NoBuild`，产物在 `dist/NEU-Better-<版本>-x64-installer.exe`
6. 发布后核对：`gh release view v<版本号>` 确认附件齐全、GitHub 已生成 `sha256` 摘要；用上一版安装包做一次覆盖安装演练（见下）。

## 发布后回归

- 在真机或模拟器安装**上一版正式包**，再走应用内「检查更新」升级到新版本，确认能下载、校验并安装成功。
- Windows 至少验证一次便携包启动与更新安装器路径。
- 发现更新异常时保留上一版附件，修复后以更高构建号重新发布，不要覆盖已有 tag。