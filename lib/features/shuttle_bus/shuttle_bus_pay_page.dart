import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../core/platform/external_url.dart';

/// 打开校车支付网关页面；返回 `true` 表示用户已完成支付并请求刷新订单状态。
Future<bool> openShuttleBusPayment(BuildContext context, String payUrl) async {
  if (!kIsWeb && Platform.isAndroid) {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ShuttleBusPayPage(payUrl: payUrl),
      ),
    );
    return result == true;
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

/// Android 内嵌校车支付页，支持拦截支付宝/微信/银联/intent 等唤起协议交给系统处理。
class ShuttleBusPayPage extends StatefulWidget {
  const ShuttleBusPayPage({super.key, required this.payUrl});

  final String payUrl;

  @override
  State<ShuttleBusPayPage> createState() => _ShuttleBusPayPageState();
}

class _ShuttleBusPayPageState extends State<ShuttleBusPayPage> {
  late final WebViewController _controller;
  double _progress = 0;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (mounted) setState(() => _progress = value / 100.0);
          },
          onPageStarted: (_) {
            if (mounted) setState(() => _hasError = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && mounted) {
              setState(() => _hasError = true);
            }
          },
          onNavigationRequest: (request) {
            final url = request.url.trim();
            final scheme = Uri.tryParse(url)?.scheme.toLowerCase() ?? '';
            if (scheme.isNotEmpty && scheme != 'http' && scheme != 'https') {
              unawaited(ExternalUrl.open(url));
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.payUrl));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        child: Column(
          children: [
            SecondaryPageHeader(
              title: '班车支付',
              onBack: () => Navigator.of(context).pop(false),
              actions: [
                TextButton.icon(
                  onPressed: () => unawaited(ExternalUrl.open(widget.payUrl)),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('浏览器打开'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.campusBlue,
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (_progress > 0 && _progress < 1)
              LinearProgressIndicator(
                value: _progress,
                minHeight: 2,
                color: AppColors.campusBlue,
                backgroundColor: AppColors.surfaceAlt,
              ),
            Expanded(
              child: _hasError
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.wifi_off_rounded,
                              size: 36,
                              color: AppColors.faint,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              '支付页加载失败，可尝试在系统浏览器中打开',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: AppColors.muted,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 10,
                              children: [
                                OutlinedButton(
                                  onPressed: () {
                                    setState(() => _hasError = false);
                                    unawaited(_controller.reload());
                                  },
                                  child: const Text('重新加载'),
                                ),
                                FilledButton(
                                  onPressed: () => unawaited(
                                    ExternalUrl.open(widget.payUrl),
                                  ),
                                  child: const Text('浏览器打开'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )
                  : WebViewWidget(controller: _controller),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border(
                  top: BorderSide(color: AppColors.lineSoft, width: 0.6),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('稍后再说'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('已完成支付'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
