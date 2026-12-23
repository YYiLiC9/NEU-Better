# AGENTS.md — 给后续 AI 代理的项目交接

**先读这份再改代码。** 面向人类的功能介绍见 [README.md](README.md)，分层规则见 [docs/architecture.md](docs/architecture.md)。

## 项目一句话
东北大学非官方校园客户端，**仅维护 Android APK**（Flutter + Material Design 3，竖屏沉浸），本地优先、无自建后端。主要模块：课表、寝室用电/网费/校园卡余额、e码通、邮件、校园通知、首页卡片与插件、校园网连接。

## 构建与检查（每次改完必须全绿）
```powershell
.\.tools\flutter\bin\dart.bat analyze       # 必须 No issues found
.\tools\flutter.cmd test                    # 必须全过
.\tools\flutter.cmd build apk --release     # build\app\outputs\flutter-apk\app-release.apk
```
- 统一用 `tools\flutter.cmd`（会重定向 APPDATA/PUB_CACHE/TEMP/ANDROID_HOME 等到 `.tools/`）。
- 若中文路径导致 `flutter.cmd analyze` LSP 报错，改用 `.\.tools\flutter\bin\dart.bat analyze`。

## 插件目录（固定 master）
- 插件目录固定读取 GitHub 仓库 `YYiLiC9/NEU-Better` 的 **master** 分支 `plugins/index.json`（失败走 `ghfast.top` / `gh-proxy.com` 镜像）。
- 缓存为 `plugins_catalog_<version>.json`；拉取失败依次回退缓存 → 随包 `assets/plugins/index.json`。
- 插件清单 `enabled`：`0` 表示禁用/不上架/不可下载，缺省按 `1`。字段说明见 [plugins/README.md](plugins/README.md)。

## 其它约定
- 提交信息用中文、动词开头（如 `feat: ...`、`fix: ...`、`refactor: ...`）。
- 数据只写本机应用私有目录 `files/NEU Better`（按账号隔离见 `lib/core/storage/account_scope.dart`）。
- 敏感会话与后台通知 cookie 均通过 Android Keystore AES-GCM 加密保存；`AndroidManifest.xml` 已关闭 `allowBackup`。
- Android 测试机：`adb connect 127.0.0.1:16416`（MuMu Android 15 实例）。
