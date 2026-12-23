import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/app_theme.dart';
import '../../core/electricity/electricity_models.dart';

/// 通知渠道的抽象接口。
///
/// 用电提醒的“系统通知”部分被抽成可插拔渠道：调用方（[DormAlertPresenter]）
/// 只依赖该接口，具体用 Windows toast、桌面右下角应用内弹窗，还是别的实现，
/// 都由渠道自身决定。后续接入新的提醒方式时，只需新增一个实现，不必改动
/// [DormAlertPresenter] 的公开签名。
abstract class ElectricityAlertChannel {
  const ElectricityAlertChannel();

  /// 发出一次用电提醒通知。
  ///
  /// 返回值只表示“通知已尽力发出”，渠道内部应自行吞掉可恢复的错误，
  /// 不应向外抛出，以免影响随后必然出现的应用内弹窗兜底。
  Future<void> show({
    required ElectricityReading reading,
    required DormPrefs prefs,
    VoidCallback? onView,
  });
}

/// Android 系统悬浮通知（heads-up）渠道。
///
/// 通过原生 MethodChannel 桥 `neu_better/notifications` 调用 [MainActivity] 里的
/// `showElectricityAlert(title, body)`：原生侧用 IMPORTANCE_HIGH 的通知渠道 +
/// NotificationCompat(PRIORITY_HIGH / DEFAULT_ALL) 发出横幅悬浮通知。Android 13+
/// 的 POST_NOTIFICATIONS 运行时权限由原生侧在 onCreate 申请，Dart 侧无需处理。
class AndroidHeadsUpChannel implements ElectricityAlertChannel {
  const AndroidHeadsUpChannel();

  /// 与 [MainActivity] 中注册的 MethodChannel 名称保持一致。
  static const MethodChannel channel =
      MethodChannel('neu_better/notifications');

  @override
  Future<void> show({
    required ElectricityReading reading,
    required DormPrefs prefs,
    VoidCallback? onView,
  }) async {
    try {
      await channel.invokeMethod<bool>('showElectricityAlert', <String, String>{
        'title': '寝室电量不足',
        'body':
            '${reading.roomInfo}：剩余 ${reading.rawRemain}'
            '（低于提醒线 ${prefs.alertThreshold.truncate()} 度）',
      });
    } on MissingPluginException catch (error) {
      // 非 Android 引擎（如单测/桌面）没有该原生实现，忽略即可。
      debugPrint('[elec] android heads-up channel unavailable: $error');
    } on PlatformException catch (error) {
      debugPrint('[elec] android heads-up channel failed: $error');
    } catch (error) {
      debugPrint('[elec] android heads-up channel failed: $error');
    }
  }
}

/// 通知点击路由：用户点击系统「用电提醒」通知后，把应用带到「寝室用电」页。
///
/// 原生 [MainActivity] 在通知上挂了 PendingIntent（extra `openDorm=true`），点击后
/// 复用 MainActivity，并通过同一 MethodChannel `neu_better/notifications` 回调
/// `openDorm`。此处集中注册唯一的 MethodCallHandler（与 [AndroidHeadsUpChannel]
/// 共用同一通道名，避免重复设置 handler 互相覆盖），用 [openDormSignal] 通知界面。
class NotificationRouter {
  NotificationRouter._();

  /// 每次收到「打开寝室用电」请求时自增，界面侧监听即可切 tab。
  static final ValueNotifier<int> openDormSignal = ValueNotifier<int>(0);

  /// 每次收到「切换一级标签」请求时自增；[requestedTab] 为 0/1/2/3。
  static final ValueNotifier<int> openTabSignal = ValueNotifier<int>(0);
  static int requestedTab = 1;

  /// 每次收到「打开邮件」请求时自增；界面侧监听后切到邮件二级页。
  static final ValueNotifier<int> openMailSignal = ValueNotifier<int>(0);

  /// 冷启动时原生是否有待处理的「打开邮件」请求（由 [consumePending] 消费）。
  static bool requestedOpenMail = false;

  static bool _handlerInstalled = false;

  /// 安装 MethodChannel 回调（幂等，只装一次）。
  static void ensureHandlerInstalled() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    AndroidHeadsUpChannel.channel.setMethodCallHandler((call) async {
      if (call.method == 'openDorm') {
        openDormSignal.value++;
      } else if (call.method == 'openTab') {
        requestedTab = (call.arguments as num?)?.toInt() ?? 1;
        openTabSignal.value++;
      } else if (call.method == 'openMail') {
        openMailSignal.value++;
      }
      return null;
    });
  }

  /// 冷启动兜底：应用因点击通知而被拉起时，`openDorm` 回调可能早于界面监听，
  /// 主动向原生查询是否有待处理的请求；有则触发一次路由信号。
  static Future<void> consumePending() async {
    try {
      final pending = await AndroidHeadsUpChannel.channel
          .invokeMethod<bool>('getPendingOpenDorm');
      if (pending == true) {
        openDormSignal.value++;
      }
      final pendingTab = await AndroidHeadsUpChannel.channel
          .invokeMethod<int>('getPendingOpenTab');
      if (pendingTab != null && pendingTab >= 0) {
        requestedTab = pendingTab;
        openTabSignal.value++;
      }
      final pendingMail = await AndroidHeadsUpChannel.channel
          .invokeMethod<bool>('getPendingOpenMail');
      if (pendingMail == true) {
        requestedOpenMail = true;
        openMailSignal.value++;
      }
    } catch (_) {
      // 非 Android 引擎无此实现（MissingPluginException 等），忽略。
    }
  }
}

/// 寝室电量提醒的唯一出口：Android 系统悬浮通知 + 应用内弹窗。
///
/// 每日检查和“测试通知”按钮都走这里，保证两条路径完全一致。
abstract final class DormAlertPresenter {
  /// 可选的通知渠道覆盖（测试用）。为空时使用 [AndroidHeadsUpChannel]。
  static ElectricityAlertChannel? channelOverride;

  static ElectricityAlertChannel selectChannel() =>
      channelOverride ?? const AndroidHeadsUpChannel();

  static Future<void> present(
    BuildContext context, {
    required ElectricityReading reading,
    required DormPrefs prefs,
    VoidCallback? onView,
  }) async {
    // 先尝试系统通知渠道（可插拔）；渠道内部自行兜底，不抛出。
    await selectChannel().show(reading: reading, prefs: prefs, onView: onView);

    // 应用内弹窗始终作为兜底保留。
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppColors.line),
        ),
        title: Row(
          children: [
            Icon(Icons.bolt_rounded, size: 22, color: AppColors.nowRed),
            const SizedBox(width: 8),
            Text(
              '寝室电量不足',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
              ),
            ),
          ],
        ),
        content: Text(
          '${reading.roomInfo}\n剩余 ${reading.rawRemain}，'
          '已低于提醒线 ${prefs.alertThreshold.truncate()} 度，建议尽快充值。',
          style: TextStyle(
            fontSize: 12,
            height: 1.6,
            color: AppColors.muted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.campusBlue,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              onView?.call();
            },
            child: const Text('查看电量'),
          ),
        ],
      ),
    );
  }
}
