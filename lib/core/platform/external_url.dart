import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 用系统默认浏览器打开外部链接（不使用内嵌 WebView）。
class ExternalUrl {
  const ExternalUrl._();

  static const MethodChannel _channel = MethodChannel('neu_better/notifications');

  static Future<void> open(String url) async {
    if (url.trim().isEmpty || kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('openUrl', <String, dynamic>{
        'url': url,
      });
    } catch (error) {
      debugPrint('[url] open failed: $error');
    }
  }
}
