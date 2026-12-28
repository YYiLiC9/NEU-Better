import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/app_theme.dart';
import '../../core/platform/external_url.dart';

const MethodChannel _payChannel = MethodChannel('neu_better/notifications');

/// 打开校车支付网关页面；返回 `true` 表示用户已完成支付并请求刷新订单状态。
///
/// Android 端调用原生 `ShuttleBusPayActivity`（完整支持 `iframe` 协议唤起、
/// 微信 H5 `Referer` 透传、第三方 Cookie 与混合内容）；Windows 桌面端或原生通道异常时
/// 回退至系统默认浏览器并弹出确认提示。
Future<bool> openShuttleBusPayment(BuildContext context, String payUrl) async {
  if (!kIsWeb && Platform.isAndroid) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      final paid = await _payChannel.invokeMethod<bool>(
        'openPaymentWebView',
        <String, dynamic>{
          'url': payUrl,
          'bgColor': AppColors.canvas.toARGB32(),
          'surfaceColor': AppColors.surface.toARGB32(),
          'inkColor': AppColors.ink.toARGB32(),
          'accentColor': AppColors.campusBlue.toARGB32(),
          'isDark': isDark,
        },
      );
      return paid == true;
    } on PlatformException catch (error) {
      debugPrint('[shuttle_pay] native WebView failed: $error');
    } on MissingPluginException catch (error) {
      debugPrint('[shuttle_pay] native WebView unavailable: $error');
    }
    if (!context.mounted) return false;
  }

  await ExternalUrl.open(payUrl);
  if (!context.mounted) return false;
  final refresh = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        '已打开校园支付页',
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: AppColors.ink,
        ),
      ),
      content: Text(
        '请在浏览器中选择支付宝、微信、银联或网银完成支付（20 分钟内有效），支付完成后点击下方刷新订单状态。',
        style: TextStyle(fontSize: 13.5, color: AppColors.muted, height: 1.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('刷新状态'),
        ),
      ],
    ),
  );
  return refresh == true;
}
