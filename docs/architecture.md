# NEU Better 架构说明（Android-only）

本项目在 `refactor/android-only` 分支完成了面向 Android APK 的架构瘦身、原生活动拆解与安全/包体加固。

## 分层

```text
lib/
  main.dart                 应用入口：Edge-to-Edge、竖屏锁定、并行预热动态取色与本地会话
  app/                      应用壳：Material Design 3 主题、动效、动态取色、根导航与自动更新调度
    theme/                  AppColors/AppTheme（纯 M3）、AppMotion、DynamicPalette
    widgets/                M3SurfaceCard、M3SegmentedPill、SharedAxisSwitcher 等公共组件
  core/                     跨 feature 的纯能力与协议模型
    auth/                   登录会话、凭据、身份模型、Android Keystore 安全存储
    crypto/                 CAS RSA 密码加密
    electricity/            电费领域模型（楼栋表、房间码、读数、偏好）
    network/                CAS、身份解析、SSO 换票、课表/电费/一卡通/邮件/新闻/通知客户端
    platform/               Android 原生能力接口（校园 Wi-Fi 绑定、外部浏览器链接）
    plugins/                插件目录、清单、DSL 渲染、注册表与校园网内置插件
    settings/               本机设置模型与持久化（向后兼容旧版 JSON）
    storage/                按账号隔离的私有目录存储（AccountScope）
    update/                 RSA 签名清单校验、断点续传、Android 下载与安装调度
  features/                 面向用户的功能模块
    auth/                   登录页、登录状态机
    home/                   主界面外壳、M3 底部导航、可定制首页网格与卡片库
    timetable/              课表模型、解析、同步、周/日视图、本地修改覆盖层
    dorm/                   寝室用电、网费、校园卡余额与低电量提醒
    ecode/                  e码通二维码预热与刷新
    mail/                   校园邮箱列表、详情与附件下载（MediaStore）
    notifications/          一号通消息与待办、前台/后台轮询、通知开关
    news/                   校园新闻栏目与正文解析
    plugins/                校园网 SRun 认证与插件运行时（WebView）
    settings/               Android M3 设置页（外观/课表/通知/通用）
```

依赖方向固定为：

```text
features/*  →  core/*
features/*  →  app/theme, app/widgets
core/*      ✗→  features/*
```

## Android 原生层（`android/app/src/main/kotlin/...`）

原 828 行的 `MainActivity.kt` 已拆分为单一职责的桥接类：

- `MainActivity.kt`：薄协调器（生命周期、Edge-to-Edge 窗口、通道注册、桌面小部件通道）。
- `DynamicColorBridge.kt`：`neu_better/dynamic_color` — 读取 Android 12+ 系统 65 色 `CorePalette`。
- `NotificationBridge.kt`：`neu_better/notifications` — 通知渠道、运行时权限、悬浮提醒、外部 URL 与点击路由。
- `AttachmentPublisher.kt`：`neu_better/files` — 后台线程队列流式写入 `MediaStore.Downloads`。
- `UpdateInstallerBridge.kt`：`neu_better/updater` — 更新包校验、`FileProvider` 调起安装器与授权页。
- `CampusWifiChannel.kt`：校园 Wi-Fi 网络绑定 HTTP 请求（仅允许 `https://ipgw.neu.edu.cn` 白名单路径）。
- `NotifyPoll.kt`：15 分钟后台通知轮询；`cookie` 已改为 Android Keystore（AES/GCM/NoPadding）加密存储，关闭轮询时同步清除。
- `TimetableWidget.kt` / `UpdateDownload.kt`：桌面小部件与前台更新下载服务。

## 安全与构建加固

- `AndroidManifest.xml` 已显式设置 `android:allowBackup="false"`。
- Release 构建已开启 `isMinifyEnabled = true` 与 `isShrinkResources = true`，并配套 `android/app/proguard-rules.pro`。
- 已移除 `go_router`、`cookie_jar`、`dio_cookie_manager`、`local_notifier`、`webview_flutter_windows`、`win32`/`ffi` 直接依赖，以及 `windows/`、`installer/`、桌面字库（~17 MB）。

## 验证命令

```powershell
.\.tools\flutter\bin\dart.bat analyze
.\tools\flutter.cmd test
.\tools\flutter.cmd build apk --release
```
