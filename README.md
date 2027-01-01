# NEU Better

> 东北大学**非官方**开源校园客户端 —— 一个用 Flutter 编写的本地优先校园工具，Windows 桌面与 Android 手机共用同一套代码。

当前版本：**0.6.2**　·　最新发布：[GitHub Releases](https://github.com/YYiLiC9/NEU-Better/releases)

## 简介

NEU Better 在不改变学校既有系统的前提下，把分散的校园入口收拢进一个干净、可读的客户端：一次登录、保持会话、数据只留在本机；课表、余额中心（寝室用电 / 校园卡余额与消费流水 / 网费）、e码通、邮件、校园通知与待办、课程成绩与培养进度、校园网连接等一屏可达，首页卡片与插件可按需增删。无自建后端，不上传任何个人数据。

- **桌面（Windows）**：左侧栏 + 内容区，自适应列数（4–12 列）；支持托盘、开机自启动以及界面字体/字号定制。
- **手机（Android）**：HyperOS / MIUIX 风格界面，底部导航（**首页 / 课表 / e码通 / 设置**），锁定竖屏与全局 Edge-to-Edge 沉浸；支持桌面小部件、系统悬浮通知与 15 分钟后台轮询。

## 功能

### 登录与账号
- 统一身份认证（`pass.neu.edu.cn`）原生 HTTP 登录：`lt/execution` 表单 + RSA 加密。
- 仅支持账号密码登录；需要设备二次验证的账号会给出明确提示。
- 会话 Cookie 与凭据加密保存（Windows DPAPI / Android Keystore），重启自动恢复；Android 端冷启动并行预热动态取色与本地会话，并显式关闭系统备份（`android:allowBackup="false"`）。
- 可选在本机保存账号密码，下次打开自动登录 / 预填。

### 课表
- 登录后自动同步研究生课表，与本地缓存合并；无缓存时显示「暂无课表数据 / 正在同步」并自动拉取；自动经学校 `kfdxnxqcx.do` 获取开放学期列表与当前学期，修复元旦跨年与春季学期年份错位，并支持点击学期标题切换查看其他开放学期（本地修改与考试按学期隔离）。
- 寒暑假/非教学周精准识别：课表日视图、首页周次角标与 Android 桌面小组件不再把第 1 周或末周课程误显示为假期当天上课；检测到异常旧缓存（如旧周一开学日、总周次爆表、开学日与学期不符或学期过期）自动重同步自愈。
- 周视图 / 日视图、周次切换（支持最大 20 周）、当前时刻线、考试安排；软件逻辑周固定为周日～周六，「每周起始日」可选周一或周日作为显示页起始日（选周一时一屏为连续 7 天周一～周日，最后一列周日属于下一逻辑周；添加课程时周次直接标注对应日期）；「今天」按钮在当前周/当前日时高亮；周/日视图与所在周会持久化。
- 移动端采用柔和低饱和莫兰迪粉彩课程色板，周视图考试卡片按课程卡片标准居中对齐；移动端提供考试安排列表入口，考试按钮角标仅统计未考科目。
- 修复周日同步课表导致周次整体提前一周，以及以周一为周起始日时周日点击「今天」跳到下一周的问题。
- 点击课程弹出详情（地点、教师、周次、时间等），可添加**课程备注**，已备注课程右上角显示小圆点。
- **课表格子增 / 改 / 删**：长按（手机）或右键（电脑）空白格新增、已有课程打开详情编辑；表单含周次、名称、地点、老师、起止课时，实时冲突检测（含考试），支持「所有周 / 仅本周」删除；课表周次可覆盖考试周并同步覆盖层与冲突校验；同步后本地修改仍保留，设置中可一键清除。
- 同步考试接口在部分后端节点不可用时自动重新登录换节点重试，并兼容「待排考」等不同返回结构。

### 余额中心（寝室用电 / 校园卡 / 网费）
- **寝室用电**：按楼栋 + 完整房间码查询缴费大厅电费（楼栋表包含浑南六舍）；完整房间码与「校区 / 楼栋 / 寝室号」双向联动；每日自动检查一次，低于提醒线时提醒（Windows 应用内弹窗 / Android 系统悬浮通知，点击跳转余额中心）。
- **校园卡余额与流水**：接入一号通校园卡余额查询（兼容中文名字段与 `****` 掩码值处理），新增消费流水与月度账单视图；校外网络自动经 WebVPN（Wengine）回退访问校内接口，兼容直连 500、鉴权失败与 GBK 解码。
- **网费余额**：读取缴费服务大厅网费余额。
- 移动端首页卡片与详情页统一采用 `w600` 等宽数字排版（电费仅在低电量时标红），仅在查询失败且无读数时展示错误副标题。

### e码通
- 校园动态二维码：走原生接口获取二维码并本地渲染（无 WebView 常驻），登录后预热，冷启动点开通常亚秒级显示。
- 二维码按其有效期自动轮换；轻点 / 右上角可刷新；区分认证失败与临时网络错误，失败自动退避重试并在 Cookie 失效时自动用保存密码重登续期。
- 二维码仅在其有效期内展示，不保留过期旧码。

### 邮件
- 一号通 / Coremail 邮箱只读收件箱：原生列表、原生 MIME 正文（含 GBK 解码），本地缓存秒开 + 前台/托盘 3 分钟轮询新邮件系统通知（点击直达邮件页）。
- 大附件改为流式下载到系统下载目录（Android 10+ 通过后台线程队列写入 `MediaStore.Downloads`），降低内存峰值，无 WebView。

### 校园通知与待办
- 读取一号通消息中心（type=3）通知，并新增 **「我的待办」** 标签页（展示待办事项与未办结申请）；支持本地缓存秒开、后台静默刷新与已读回写服务器。
- 双端系统通知：Android 通知渠道（含提示音）与 15 分钟后台轮询（开机自动恢复）；后台轮询 Cookie 使用 **Android Keystore `AES/GCM/NoPadding`** 加密存储并自动迁移历史明文。Windows 托盘常驻轮询。

### 首页卡片与插件
- 首页卡片可自由排序 / 调整尺寸（1×1 / 2×2 / 2×4），布局按账号持久化（含移动端删除内置卡、添加插件卡重启持久化修复）。
- 插件库进入优先读取缓存 / 随包清单，右上角手动刷新在线目录（固定读取 `master` 分支 `plugins/index.json`，优先走 `mirrors.json` 动态镜像池竞速，失败回退 GitHub 直连），仅展示 `enabled=1` 可用插件，已安装但远程下架的插件会标记「已下架」且仅可删除。
- Windows 端插件库支持多选放置（首页 / 侧栏）与侧栏插件拖拽排序。
- 原生 DSL 插件渲染（不使用 WebView）：新闻（东大校刊，首页卡片展示最近两条标题与摘要，支持板块筛选、HTML 原生详情、图片全屏缩放、附件 / 链接 / PDF / 媒体、外部原文兜底与通知开关联动）、图书馆等插件；内置余额中心、通知、邮件、校园网等。

### 课程成绩与培养进度
- 可选首页插件「课程成绩」：支持研究生课程成绩查询与展示，并在「成绩与培养」页提供「培养进度」视图，展示学分要求、已修读 / 待出分学分与各分类课程进度。

### 校园网连接（Windows / Android）
- 双端原生 SRun / IPGW 统一身份认证一键联网与登出，按学校计费十进制单位（`B/KB/MB/GB/TB`）展示累计已用流量与已用时长，并在首页 `2×4` 大卡片显示「已用时长」。
- 异账号冲突保护：检测到在线账号与当前登录学号不一致时给出警示，并在登出前弹窗二次确认。
- 一键 5 阶段网络诊断（本机线路 → DNS 与 Clash/TUN Fake-IP 检测 → TCP → TLS → 网关接口解析），命中 `198.18.0.0/15` Fake-IP 时给出直连/过滤建议。
- 接入 `:8800` 自助服务：在线设备管理与远程踢下线（PC 表格行 / 手机堆叠卡片，每次下线消费全新 CSRF）、当月每日流量热力图（PC 左图右数双栏 / 手机居中紧凑排版），以及上网明细 / 结算账单 / 缴费记录分页查询（按学号本地缓存，不落盘 CSRF）。
- **Windows**：自动检测有线与 Wi-Fi，兼容 Clash TUN 线路回退；支持开机自动联网、运行期间断线自动重连（`10s → 30s → 60s` 退避及风控/账号错误熔断）、最小化到托盘保持保活、托盘悬浮提示与右键校园网快捷菜单，以及多网卡出口 IPv4 选择。
- **Android**：识别 `NEU` / `NEU-mobile` / `NEU2.4G`，SRun `:443`、`:8800` 自助服务与网络诊断均强制绑定校园 Wi-Fi 网卡直连（`TRANSPORT_WIFI` + `Proxy.NO_PROXY`），避免开流量或代理时连不上校内网关。

### Android 桌面小部件
- 「今日课程」小部件（2×2 / 2×4）：显示当前正在上的课与下一节课，无课时显示「今日课程已上完」；点击冷/热启动均跳转课表页。

### 设置
- **布局**：电脑端左侧分类（外观 / 课表 / 通知 / 通用）两栏布局；手机端顶部大类标签切换，内容内嵌显示。
- **外观（Android）**：MIUIX 纯净浅色 / OLED 纯黑表面；默认东大蓝强调色（`dynamicColor` 默认关闭），内置主题色预设与自定义颜色；支持 **Android 12+ 壁纸动态取色**（仅提取强调色，保持纯净中性背景）与 21 种 `FlexSchemeVariant` 调色板风格；通过色板与 `ThemeData` 缓存及单帧同步子树刷新实现无卡顿切换。
- **外观（Windows）**：主题（浅色 / 深色 / 跟随系统）、内置 Noto Sans SC / 系统默认字体 / 导入 `.ttf`・`.otf` 字体文件，以及四档字号调节。
- **课表与通知**：每周起始日（周一 / 周日）、查看与清除本地课表修改（保留备注）；校园通知 / 用电提醒 / 邮件 / 各已安装插件的独立通知开关。
- **自动更新**：通过 GitHub Releases API 检查最新正式版，优先使用 `mirrors.json` 动态镜像清单（6 小时刷新并本地缓存）进行多镜像竞速，全部失败时回退 GitHub 直连；下载前探测镜像延迟，支持断点续传、大小与 SHA-256 校验；Android 安装前原生校验包名、版本号递增与签名证书一致；Windows 自动区分安装版与便携版并支持回滚。发布步骤见 [docs/updates.md](docs/updates.md)。
- **Windows 专属**：任务栏托盘图标、关闭窗口最小化到托盘、开机自启动、开机启动时自动最小化到托盘。

### Windows 桌面
- 应用名 **NEUBetterPro**；托盘右键「显示 / 校园网快捷操作 / 退出」；关闭行为可配置；退出清理稳定。
- 任务栏 / 窗口图标、应用图标（山峰·水波品牌图）。

## 平台

- Windows 11 x64
- Android 7.0+（API 24+）
- iOS 暂不考虑

## 技术栈

- Flutter 3.47.9 / Dart 3.13.7
- Riverpod（状态管理）、Dio + cookie_jar（网络）
- flex_seed_scheme、material_color_utilities（动态取色与调色板引擎）
- flutter_secure_storage、Android Keystore AES-GCM、Windows DPAPI（本地加密）
- webview_flutter（Android）、webview_flutter_windows（Windows WebView2）
- local_notifier（Windows 通知）
- win32 / 自写原生通道（Windows 托盘/窗口/自启/Wi-Fi，Android 小部件/通知/动态取色/更新安装/附件发布/校园 Wi-Fi）
- Android Release 构建已启用 R8 代码混淆与资源裁剪（`proguard-rules.pro`）

## 仓库结构

```text
lib/
  app/                应用壳与主题（app.dart、theme/、widgets/）
    theme/            AppColors/AppTheme、AppMotion、DynamicPalette、Windows 字体库
    widgets/          miuix_widgets、m3_surfaces、shared_axis_switcher 等公共组件
  core/               与业务无关的基础能力
    auth/             登录态、凭据、会话、身份
    crypto/           RSA 加密
    electricity/      用电领域模型（楼栋编码表）
    network/          CAS / 教务 / 电费 / 校园卡 / 网费 / 校园网 SRun / 身份 / e码通 / 邮件 / 通知 / 新闻 / WebVPN 客户端
    platform/         Windows 窗口/自启/Wi-Fi 与 Android 校园 Wi-Fi 通道
    plugins/          插件模型、注册表、摆放持久化、远程目录与原生 DSL 渲染
    settings/         应用设置与持久化
    storage/          Windows DPAPI 文件、按账号数据目录与快照缓存
    update/           自动更新（GitHub Releases API、动态镜像清单与竞速、断点续传）
  features/
    auth/             登录页、登录状态机
    home/             主界面（桌面侧栏 / MIUIX 底部导航 / 首页卡片与插件库）
    timetable/        课表（周/日视图、逻辑周与显示周、同步、增改删、备注、小部件推送）
    dorm/             余额中心（寝室用电、校园卡余额与消费流水、网费余额）
    ecode/            e码通（原生二维码）
    mail/             邮件（Coremail 只读收件箱、缓存秒开与流式附件）
    notifications/    校园通知与「我的待办」（列表、缓存、系统通知、设置）
    news/             新闻插件（板块、列表、详情）
    plugins/          校园网连接与插件运行时页面
    grades/           课程成绩与培养进度
    settings/         设置（电脑两栏 / 手机分类标签 / 调色板设置）
    landing/          M0 过场
  main.dart           入口（Android 并行预热、Edge-to-Edge、Windows 字体与托盘通知初始化）
mirrors.json          国内镜像清单（apiProxies / downloadProxies / rawProxies）
android/              Android 平台工程（MainActivity 薄协调器 + DynamicColorBridge / NotificationBridge / UpdateInstallerBridge / AttachmentPublisher / CampusWifiChannel / NotifyPoll / TimetableWidget / UpdateDownload）
windows/              Windows 平台工程
installer/            Windows Inno Setup 安装脚本
docs/                 架构、更新与设计文档
tools/                构建与调试脚本
test/                 Dart / Flutter 测试
```

## 文档

- 架构与分层：[docs/architecture.md](docs/architecture.md)
- 应用更新发布：[docs/updates.md](docs/updates.md)
- 设计规范：[docs/design/spec.md](docs/design/spec.md)

## 本地开发

仓库使用仓库内的本地工具链目录 `.tools/`（不提交）：

```powershell
.\tools\flutter.cmd pub get
.\tools\flutter.cmd run -d windows          # 桌面
.\tools\flutter.cmd run -d <android-device> # 安卓
```

> `tools/flutter.cmd` 会把 `APPDATA / PUB_CACHE / TEMP / ANDROID_HOME / ANDROID_USER_HOME / GRADLE_USER_HOME` 重定向到 `.tools/`，避免 Flutter 写入用户目录失败。PowerShell 版 `tools/flutter.ps1` 需先 `Set-ExecutionPolicy -Scope Process Bypass`。

### 构建与检查

```powershell
.\tools\flutter.cmd analyze                 # 必须 No issues found（中文路径可用 .\.tools\flutter\bin\dart.bat analyze）
.\tools\flutter.cmd test                    # 必须全过
.\tools\flutter.cmd build windows --release # 产物 build\windows\x64\runner\Release\NEUBetterPro.exe
.\tools\flutter.cmd build apk --release     # 产物 build\app\outputs\flutter-apk\app-release.apk
```

### 插件目录与国内镜像

插件目录固定读取 GitHub 仓库 `YYiLiC9/NEU-Better` 的 **master** 分支 `plugins/index.json`
（优先使用 `mirrors.json` 动态镜像池竞速，失败回退 GitHub 直连）；功能分支的插件目录改动需合并进 master 后才会生效。

仓库根目录 `mirrors.json` 定义 `apiProxies` / `downloadProxies` / `rawProxies` 三组 HTTPS 镜像前缀，客户端通过
`GitHubMirrorRegistry` 从 master 分支竞速拉取并本地缓存（6 小时刷新，内置默认镜像与直连兜底）；修改后同样需合并进 master 才会生效。

## 数据存储

所有数据只保存在本机，不上传服务器（学校接口通信除外）。运行时数据写入 exe 同目录 `data\`（找不到时依次回退 `cwd\data`、临时目录、`LOCALAPPDATA`）：

- `settings.json` 应用设置
- `session.dat` / `credentials.dat` 加密会话与账号
- `timetable.json` 课表快照
- `course_notes.json` / `course_overrides.json` 课程备注与本地修改
- `electricity.json` 用电偏好与最近读数
- `plugins.json` / `plugin_<id>.json` 已安装插件与注册表
- `news_read_ids.json` 新闻本地已读
- `update_mirrors.json` 国内镜像清单缓存

Android 端持久数据写入应用私有 `files` 目录（覆盖安装不丢失，且已关闭 `allowBackup`）；敏感会话与后台通知 Cookie 经 Android Keystore AES-GCM 加密。

## 设计

- **Windows 桌面端**：默认「A 静蓝」方向——校识蓝为主色，浅色画布 + 白色描边内容卡，hairline 分隔，朱红只用于考试卡与当前时刻线。
- **Android 移动端**：HyperOS / MIUIX 风格——浅色 `#F7F7F7` 画布 + `#FFFFFF` 无描边卡片，深色 `#000000` OLED 纯黑画布 + `#1C1C1E` 卡片，默认东大蓝强调色（支持主题色预设与 Android 12+ 壁纸动态取色）。

完整颜色令牌与桌面组件规范见 [docs/design/spec.md](docs/design/spec.md)。

## 鸣谢与参考

感谢以下开源项目提供的思路与接口调研参考：

- [UnbalancedCat/ipgw-meta](https://github.com/UnbalancedCat/ipgw-meta)（MIT License）：在「网络连接」模块的设计中，参考了其分阶段网关诊断思路（含 Clash/TUN Fake-IP 识别）、`:8800` 自助服务页面接口契约调研，以及桌面端与移动端的布局分工。NEU Better 中的对应实现均为使用 Flutter / Dart / Kotlin / C++ 独立重写。

## 许可证

AGPL-3.0，详见 [LICENSE](LICENSE)。

## 免责声明

本项目为个人 / 社区开源项目，与东北大学官方无关。使用学校账号登录时请遵守学校相关管理规定；项目不会收集、上传或出售账号、课表、用电等数据，所有数据仅保存在本机。
