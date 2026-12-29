import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../core/platform/external_url.dart';
import 'mail_html.dart';

/// 原生渲染邮件 HTML 块：段落/标题/列表/引用/代码/分隔线/图片与可点击链接。
class MailHtmlBody extends StatefulWidget {
  const MailHtmlBody({super.key, required this.blocks, this.onOpenUrl});

  final List<MailBlock> blocks;

  /// 测试注入：打开外部链接（默认走 [ExternalUrl.open]）。
  final void Function(String url)? onOpenUrl;

  @override
  State<MailHtmlBody> createState() => _MailHtmlBodyState();
}

class _MailHtmlBodyState extends State<MailHtmlBody> {
  final Map<String, TapGestureRecognizer> _recognizers =
      <String, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
    super.dispose();
  }

  void _openUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final handler = widget.onOpenUrl;
    if (handler != null) {
      handler(trimmed);
    } else {
      unawaited(ExternalUrl.open(trimmed));
    }
  }

  TapGestureRecognizer _recognizerFor(String href) {
    return _recognizers.putIfAbsent(href, () {
      final recognizer = TapGestureRecognizer();
      recognizer.onTap = () => _openUrl(href);
      return recognizer;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final block in widget.blocks) _buildBlock(context, block),
        ],
      ),
    );
  }

  Widget _buildBlock(BuildContext context, MailBlock block) {
    switch (block.kind) {
      case MailBlockKind.divider:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Divider(height: 1, color: AppColors.lineSoft),
        );
      case MailBlockKind.image:
        final url = block.url ?? '';
        if (url.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.small),
                child: GestureDetector(
                  key: const Key('mail-body-image'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _openUrl(url),
                  child: Image.network(
                    url,
                    width: double.infinity,
                    fit: BoxFit.fitWidth,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return Container(
                        height: 140,
                        color: AppColors.surfaceAlt,
                        alignment: Alignment.center,
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.campusBlue,
                          ),
                        ),
                      );
                    },
                    errorBuilder: (context, error, stack) => Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 18,
                      ),
                      color: AppColors.surfaceAlt,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            size: 16,
                            color: AppColors.muted,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              block.caption ?? '图片暂时无法加载（点击尝试外部打开）',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if ((block.caption ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    block.caption!,
                    style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                  ),
                ),
            ],
          ),
        );
      case MailBlockKind.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 10),
          child: Text.rich(
            TextSpan(children: _spans(block, fontWeight: FontWeight.w700)),
            style: TextStyle(
              fontSize: block.level <= 2 ? 17 : 15.5,
              height: 1.4,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        );
      case MailBlockKind.listItem:
        final indent = (block.level.clamp(0, 6)) * 16.0;
        return Padding(
          padding: EdgeInsets.only(left: indent, bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 22,
                child: Text(
                  block.marker ?? '•',
                  textAlign: TextAlign.left,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.65,
                    fontWeight: FontWeight.w700,
                    color: AppColors.campusBlue,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(children: _spans(block)),
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.65,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
        );
      case MailBlockKind.quote:
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(10),
            border: Border(
              left: BorderSide(
                color: AppColors.campusBlue.withValues(alpha: 0.5),
                width: 3,
              ),
            ),
          ),
          child: Text.rich(
            TextSpan(children: _spans(block)),
            style: TextStyle(
              fontSize: 13.5,
              height: 1.6,
              color: AppColors.muted,
            ),
          ),
        );
      case MailBlockKind.pre:
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text.rich(
            TextSpan(children: _spans(block)),
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              fontFamily: 'Consolas',
              color: AppColors.ink,
            ),
          ),
        );
      case MailBlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text.rich(
            TextSpan(children: _spans(block)),
            style: TextStyle(
              fontSize: 14.5,
              height: 1.65,
              color: AppColors.ink,
            ),
          ),
        );
    }
  }

  List<InlineSpan> _spans(MailBlock block, {FontWeight? fontWeight}) {
    return <InlineSpan>[
      for (final span in block.spans)
        if (span.href != null && span.href!.isNotEmpty)
          TextSpan(
            text: span.text,
            recognizer: _recognizerFor(span.href!),
            mouseCursor: SystemMouseCursors.click,
            style: TextStyle(
              fontWeight: span.bold ? FontWeight.w700 : fontWeight,
              fontStyle: span.italic ? FontStyle.italic : FontStyle.normal,
              color: AppColors.campusBlue,
              decoration: TextDecoration.underline,
            ),
          )
        else
          TextSpan(
            text: span.text,
            style: TextStyle(
              fontWeight: span.bold ? FontWeight.w700 : fontWeight,
              fontStyle: span.italic ? FontStyle.italic : FontStyle.normal,
              decoration: TextDecoration.combine([
                if (span.underline) TextDecoration.underline,
                if (span.strike) TextDecoration.lineThrough,
              ]),
            ),
          ),
    ];
  }
}
