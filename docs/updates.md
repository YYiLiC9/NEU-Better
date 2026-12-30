# 应用更新与发布

## 客户端更新机制

- **检查更新**：通过 GitHub Releases API 获取最新正式版（忽略 draft / prerelease），Tag 严格使用 `vX.Y.Z`。
- **国内镜像池**：镜像前缀来自仓库根目录 `mirrors.json` 的 `apiProxies` / `downloadProxies` / `rawProxies` 三组列表（仅允许 HTTPS，每组最多 12 条）。客户端由 `GitHubMirrorRegistry` 从 `master` 分支竞速拉取并本地缓存为 `update_mirrors.json`，默认 6 小时刷新一次；远端不可用时回退内置默认镜像，最后兜底 GitHub 直连。
- **多镜像竞速与下载**：检查更新时并发请求各 API 镜像，最先返回合法结果者胜出；下载前对 `downloadProxies` 加速池与 GitHub 直连候选源拉取前 1MB 做吞吐测速排序（剔除返回 HTML 或大小不符的假源），随后按测速优选顺序下载；Android 下载过程中速度持续低于 200 KB/s（8 秒滑窗，前 8 秒为启动宽限期）或 20 秒无数据超时，会自动切换下一源断点续传。
- **Android 安装包缓存位置**：下载的安装包保存在应用私有缓存目录 `/data/data/com.neubetterpro.neu_better_pro/cache/neu_better_updates/`（`cacheDir/neu_better_updates`），不会写入公共 `Download` 目录，文件管理器一般看不到；调用系统安装器时通过 `FileProvider` 直接把该私有缓存文件交给安装器。更新成功并重新打开新版应用后，会在刷新下载状态时自动删除已安装的安装包与孤儿 `.apk` / `.part` 残留文件（不清除当前仍在使用或尚未安装的任务文件）；清理应用缓存也会删除该目录内容，但不会删除应用私有 `data/` 数据。
- **完整性校验**：下载支持断点续传，安装包**必须**按 `size` 与 GitHub 返回的 `SHA-256` 摘要（`digest` 字段，缺失时拉取同 Release 的 `.sha256` 附件补齐）校验，无有效哈希一律拒绝下载与安装；Android 安装前还会原生校验包名、版本号递增与签名证书一致；Windows 只识别 `https://github.com/.../releases/download/...` 官方域名下的 `NEU-Better*` 包，严格区分安装版（`.exe`）与便携版（`.zip`）不交叉混装，并通过「准备-接管」握手退出、覆盖安装/替换失败自动回滚并重启原版本、重启后弹窗展示失败或取消结果。
- **Windows 安装版标记**：Inno 安装器安装/升级时写入 `.neu-setup-install` 标记（卸载时清除），客户端据此与遗留卸载程序（`unins*.exe` + `unins*.dat`）判断安装方式；安装器在 `/NEUUPDATE` 更新模式下隐藏目录/组件/任务选择页并校验 `/DIR` 指向已有安装目录。
- **插件目录**：与更新共用 `rawProxies` 镜像池，固定读取 `master` 分支 `plugins/index.json`；失败依次回退本地缓存 `plugins_catalog.json` 与随包清单 `assets/plugins/index.json`。

> `mirrors.json` 与 `plugins/index.json` 均固定读取 `master` 分支，功能分支上的修改需合并进 master 并推送后才会生效。

## Android 发布包形态与下载顺序

- **Android 更新下载顺序**：以 `mirrors.json` 的 `downloadProxies` 加速池加 GitHub 直连组成候选源，客户端拉取前 1MB 做吞吐测速排序（剔除 HTML 假包与大小不符源）；下载过程中速度持续低于 200 KB/s（8 秒滑窗，含 8 秒启动宽限期）自动切换下一源断点续传，20 秒完全收不到字节同样超时换源。下载后强制校验 SHA-256 与 APK 签名证书。
- **Android 发布包形态**：GitHub Release 同时上传通用包 `NEU-Better-<版本>-android.apk`（全架构兜底）和 arm64 小包 `NEU-Better-<版本>-android-arm64-v8a.apk`（以及各自 `.sha256`）。客户端通过原生通道查询 `Build.SUPPORTED_ABIS`，arm64 手机优先下载匹配的 arm64 小包，找不到或不匹配时回退通用包；其他 ABI（如模拟器 `x86_64`、32 位设备）直接选通用包。
- **构建号一致性**：arm64 分包构建时传入 `-P force-version-code-ignoring-abi=true`，禁止 Flutter 自动给分包加 ABI 偏移（默认 arm64 会 +2000），保证分包与通用包的 `versionCode` 完全一致，满足原生安装前构建号精确匹配与递增校验，并支持通用包/分包互相覆盖安装。
- **兼容性说明**：`softprops/action-gh-release` 按 `NEU-Better-*` 通配上传文件，GitHub API `assets` 列表顺序取决于实际上传顺序，不保证 universal 包排在第一个 `.apk`。新版客户端按 ABI 精确选包不受影响；极旧版本客户端若固定取第一个 `.apk`，在 arm64 手机上可能选中分包（arm64 包同样可正常安装），其他 ABI 若遇分包则会触发安装失败，建议旧版用户升级到新版后使用。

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
   - 用仓库密钥构建 Android universal APK 与 `arm64-v8a` 分包，`apksigner` 校验所有 APK 签名指纹与 `ANDROID_SIGNING_SHA256` 一致；
   - 构建 Windows 便携包 ZIP 与 Inno 安装器（`windows-latest` 预装 Inno Setup 6，本地也可运行 `.\tools\build_windows_installer.ps1`）；
   - 上传附件并创建 GitHub 正式 Release。
4. 需要本地验证时：
   ```powershell
   .\tools\flutter.cmd analyze
   .\tools\flutter.cmd test
   .\tools\flutter.cmd build apk --release
   .\tools\flutter.cmd build windows --release
   ```
   产物为 `build/app/outputs/flutter-apk/app-release.apk` 与 `build/windows/x64/runner/Release/`。
5. 附件命名（客户端按扩展名与名称识别）：
   - Android 通用包：`NEU-Better-<版本>-android.apk`
   - Android arm64 分包：`NEU-Better-<版本>-android-arm64-v8a.apk`
   - Windows 便携包：`NEU-Better-<版本>-windows-x64.zip`（把 `build/windows/x64/runner/Release/` 下的文件直接压进 ZIP 根目录，不要多套一层外层文件夹）
   - Windows 安装器：`NEU-Better-<版本>-x64-installer.exe`（CI 自动编译上传；本地可运行 `.\tools\build_windows_installer.ps1 -Version 0.5.4 -NoBuild`，默认产物在 `dist/`）
6. 发布后核对：`gh release view v<版本号>` 确认附件齐全、GitHub 已生成 `sha256` 摘要；用上一版安装包做一次覆盖安装演练（见下）。

## 发布后回归

- 在真机或模拟器安装**上一版正式包**，再走应用内「检查更新」升级到新版本，确认能下载、校验并安装成功。
- Windows 至少验证一次便携包启动与更新安装器路径。
- 发现更新异常时保留上一版附件，修复后以更高构建号重新发布，不要覆盖已有 tag。
