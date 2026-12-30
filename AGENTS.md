# AGENTS.md — 给后续 AI 代理的项目交接

**先读这份再改代码。** 面向人类的功能介绍见 [README.md](README.md)，分层规则见 [docs/architecture.md](docs/architecture.md)。

## 项目一句话
东北大学非官方校园客户端，Flutter（Windows + Android，Android 锁竖屏），本地优先、无自建后端。主要模块：课表、寝室用电/网费、e码通、邮件、校园通知、首页卡片与插件、校园网连接。

## 构建与检查（每次改完必须全绿）
```powershell
.\tools\flutter.cmd analyze                 # 必须 No issues found
.\tools\flutter.cmd test                    # 必须全过
.\tools\flutter.cmd build windows --release # build\windows\x64\runner\Release\NEUBetterPro.exe
.\tools\flutter.cmd build apk --release     # build\app\outputs\flutter-apk\app-release.apk
```
- 统一用 `tools\flutter.cmd`（会重定向 APPDATA/PUB_CACHE/TEMP/ANDROID_HOME 等到 `.tools/`）。
- Windows 构建若报 `WebView2Loader.dll 被占用`：`Stop-Process -Name NEUBetterPro` 后重建。
- runner 的 C++ 源文件只能写纯 ASCII（MSVC 按 GBK 读，中文注释会 C4819 + /WX 失败）。

## 插件目录与镜像清单（固定 master）
- 插件目录固定读取 GitHub 仓库 `YYiLiC9/NEU-Better` 的 **master** 分支 `plugins/index.json`，优先使用 `mirrors.json` 动态镜像池（`rawProxies`）竞速，失败回退 GitHub 直连。
- 根目录 `mirrors.json` 定义 `apiProxies` / `downloadProxies` / `rawProxies` 三组 HTTPS 镜像前缀（每组最多 12 条）；`GitHubMirrorRegistry` 6 小时刷新并缓存为 `update_mirrors.json`，内置默认镜像与直连兜底。
- 缓存为 `plugins_catalog.json`；拉取失败依次回退缓存 → 随包 `assets/plugins/index.json`。
- 功能分支里的 `plugins/index.json` 与 `mirrors.json` 改动**不会**自动生效，必须先合并进 master 并推送。
- 插件清单 `enabled`：`0` 表示禁用/不上架/不可下载，缺省按 `1`。字段说明见 [plugins/README.md](plugins/README.md)。

## 发布流程
- 正式包必须由 CI（`.github/workflows/release.yml`）使用固定 release 密钥构建，禁止用调试密钥分发；签名证书指纹与密钥管理见 [docs/updates.md](docs/updates.md)。更换证书会让老用户无法覆盖升级。
- 版本号在 `pubspec.yaml` 的 `version: X.Y.Z+构建号`，Android 构建号需递增；同时更新 `README.md` 当前版本。
- 发布前必须 `analyze`、`test` 全绿，并构建 Windows / Android 发布包。
- Tag 使用 `vX.Y.Z`，Release 附件命名与步骤见 [docs/updates.md](docs/updates.md)；发布后 `dev` 与 `master` 保持一致。
- Tag 发布后 CI（`release.yml` 的 `publish-gitee`）会把同一个已签名的 Android APK（与 GitHub Release 字节一致、签名指纹一致）及其 `.sha256` 同步到根 `mirrors.json` 中 `giteeRepo` 指定的 Gitee Release；Gitee 代码 `master` 分支与 tags 由 `.github/workflows/sync-gitee.yml` 自动同步。
- Gitee 同步需要 GitHub Secret `GITEE_TOKEN`（Gitee 个人访问令牌，需 `projects` 权限）；未配置 Token 或 `giteeRepo` 时自动跳过 Gitee 同步，不影响 GitHub 发布。
- `mirrors.json` 中 `giteeRepo` 配置 Gitee 镜像仓库路径（`owner/repo`），`""` 表示关闭 Gitee 下载镜像与 CI Gitee 同步。

## 其它约定
- 提交信息用中文、动词开头（如 `feat: ...`、`fix: ...`）。
- 数据只写本机 `data/`（按账号隔离见 `lib/core/storage/account_scope.dart`）。
- Android 测试机：`adb -P 5070 connect 127.0.0.1:16416`（MuMu test 实例）。
