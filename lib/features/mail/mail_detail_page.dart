import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/auth/auth_session.dart';
import '../../core/network/mail_client.dart';
import 'mail_attachment_saver.dart';
import 'mail_format.dart';
import 'mail_html.dart';
import 'mail_html_body.dart';
import 'mail_widgets.dart';

/// 邮件详情页：头部卡片 + 附件列表 + 原生富文本正文卡片。
class MailDetailPage extends StatefulWidget {
  const MailDetailPage({
    super.key,
    this.client,
    required this.session,
    required this.summary,
    this.onBack,
    this.onMarkedRead,
    this.onOpenUrl,
  });

  final MailClient? client;
  final AuthSession session;
  final MailSummary summary;

  /// 非空表示内嵌在首页二级页中，返回时调用它（而不是 Navigator.pop）。
  final VoidCallback? onBack;

  /// 读信成功后回调邮件 id，便于主页立即去掉未读标识。
  final void Function(String id)? onMarkedRead;

  /// 测试注入：打开正文链接。
  final void Function(String url)? onOpenUrl;

  @override
  State<MailDetailPage> createState() => _MailDetailPageState();
}

class _MailDetailPageState extends State<MailDetailPage> {
  static const double _maxContentWidth = 760;

  MailClient? _ownedClient;
  MailDetail? _detail;
  bool _loading = true;
  String? _error;
  final Set<int> _downloading = <int>{};
  List<MailBlock>? _htmlBlocks;
  String? _parsedHtmlSource;

  bool get _embedded => widget.onBack != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<MailClient> _ensureClient({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      if (widget.client != null) return widget.client!;
      final owned = _ownedClient;
      if (owned != null) return owned;
    }
    final fresh = await MailClient.fromSession(widget.session);
    if (widget.client == null) {
      _ownedClient = fresh;
    }
    return fresh;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var client = await _ensureClient();
      MailDetail detail;
      try {
        detail = await client
            .read(widget.summary.id)
            .timeout(const Duration(seconds: 25));
      } on MailSessionExpired {
        client = await _ensureClient(forceRefresh: true);
        detail = await client
            .read(widget.summary.id)
            .timeout(const Duration(seconds: 25));
      }
      client.markRead(widget.summary.id);
      widget.onMarkedRead?.call(widget.summary.id);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is MailSessionExpired ? '邮箱登录状态已过期，请点击重试' : '$error';
      });
    }
  }

  void _goBack() {
    final back = widget.onBack;
    if (back != null) {
      back();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _downloadAttachment(int index, MailAttachment attachment) async {
    final part = attachment.partId;
    if (part == null || part.isEmpty) {
      _showSnack('该附件暂不支持下载');
      return;
    }
    if (_downloading.contains(index)) return;
    setState(() => _downloading.add(index));
    try {
      final client = await _ensureClient();
      await saveAttachmentStreamToDownloads(
        fileName: attachment.name,
        chunks: client.streamAttachment(mid: widget.summary.id, part: part),
        mimeType: attachment.contentType,
      );
      _showSnack('已保存到下载目录：${sanitizeFileName(attachment.name)}');
    } catch (error) {
      _showSnack('附件下载失败：$error');
    } finally {
      if (mounted) setState(() => _downloading.remove(index));
    }
  }

  String get _subject {
    final detail = _detail;
    if (detail != null && detail.subject.trim().isNotEmpty) {
      return detail.subject.trim();
    }
    return widget.summary.subject.trim().isEmpty
        ? '（无主题）'
        : widget.summary.subject.trim();
  }

  String get _senderRaw {
    final from = _detail?.from.trim() ?? '';
    return from.isNotEmpty ? from : widget.summary.from;
  }

  List<MailAttachment> get _attachments =>
      _detail?.attachments ?? const <MailAttachment>[];

  @override
  Widget build(BuildContext context) {
    final pageBackground = Theme.of(context).scaffoldBackgroundColor;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SecondaryPageHeader(
          title: '邮件详情',
          onBack: _goBack,
          actions: [
            if (kAppBranchLabel.isNotEmpty) ...[
              const MailBranchBadge(),
              const SizedBox(width: 4),
            ],
            IconButton(
              onPressed: _loading ? null : _load,
              tooltip: '刷新正文',
              color: AppColors.muted,
              icon: _loading && _detail != null
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.campusBlue,
                      ),
                    )
                  : const Icon(Icons.refresh_rounded, size: 20),
            ),
          ],
        ),
        Expanded(child: _buildBody(context)),
      ],
    );

    if (_embedded) {
      return ColoredBox(color: pageBackground, child: content);
    }
    return Scaffold(
      backgroundColor: pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showWindowsTitleBar) const WindowsTitleBar(),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final horizontalPad = MediaQuery.sizeOf(context).width < 760 ? 16.0 : 24.0;
    final detail = _detail;
    final blocks = detail == null
        ? const <MailBlock>[]
        : _htmlBlocksFor(detail);
    final plainText = detail == null
        ? ''
        : detail.body.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

    return RefreshIndicator(
      color: AppColors.campusBlue,
      onRefresh: _load,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxContentWidth),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              6,
              horizontalPad,
              36 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _buildMetaCard(),
              const SizedBox(height: 12),
              if (_attachments.isNotEmpty) ...[
                _buildAttachmentsCard(_attachments),
                const SizedBox(height: 12),
              ],
              if (detail == null) ...[
                if (_loading)
                  _buildLoadingCard()
                else if (_error != null)
                  _buildErrorCard(_error!),
              ] else ...[
                if (_error != null) ...[
                  _buildInlineWarning(_error!),
                  const SizedBox(height: 10),
                ],
                M3SurfaceCard(
                  radius: AppRadii.card,
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                  child: detail.isHtml
                      ? (blocks.isNotEmpty
                            ? MailHtmlBody(
                                blocks: blocks,
                                onOpenUrl: widget.onOpenUrl,
                              )
                            : _buildEmptyBody())
                      : (plainText.isNotEmpty
                            ? SelectionArea(
                                child: Text(
                                  plainText,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    height: 1.7,
                                    color: AppColors.ink,
                                  ),
                                ),
                              )
                            : _buildEmptyBody()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<MailBlock> _htmlBlocksFor(MailDetail detail) {
    if (!detail.isHtml) return const <MailBlock>[];
    if (_parsedHtmlSource != detail.body || _htmlBlocks == null) {
      _parsedHtmlSource = detail.body;
      _htmlBlocks = parseMailHtml(detail.body);
    }
    return _htmlBlocks!;
  }

  Widget _buildMetaCard() {
    final senderRaw = _senderRaw;
    final senderName = formatMailSenderName(senderRaw);
    final senderEmail = extractMailAddress(senderRaw) ?? '';
    final toRaw = (_detail?.to.trim().isNotEmpty ?? false)
        ? _detail!.to.trim()
        : widget.summary.to.trim();
    final recipients = splitMailAddresses(toRaw);
    final date = _detail?.date ?? widget.summary.receivedDate;

    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              MailSenderAvatar(sender: senderRaw, size: 44, highlight: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      senderName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                        height: 1.3,
                      ),
                    ),
                    if (senderEmail.isNotEmpty && senderEmail != senderName)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          senderEmail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (date != null) ...[
                const SizedBox(width: 10),
                Text(
                  _formatFullDate(date),
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _subject,
            key: const Key('mail-detail-subject'),
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              height: 1.38,
              color: AppColors.ink,
            ),
          ),
          if (recipients.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1, color: AppColors.lineSoft),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    '收件人',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                ),
                Expanded(
                  child: Text(
                    recipients.map(formatMailSenderName).join('，'),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAttachmentsCard(List<MailAttachment> attachments) {
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.attach_file_rounded,
                size: 18,
                color: AppColors.campusBlue,
              ),
              const SizedBox(width: 6),
              Text(
                '附件',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${attachments.length} 个',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < attachments.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildAttachmentRow(i, attachments[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildAttachmentRow(int index, MailAttachment attachment) {
    final downloading = _downloading.contains(index);
    final sizeLabel = formatMailSize(attachment.size);
    final fileIcon = _attachmentIcon(attachment.name);
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      child: Row(
        children: [
          M3IconBadge(
            icon: fileIcon,
            color: AppColors.campusBlue,
            size: 38,
            iconSize: 20,
            radius: 10,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attachment.name.isEmpty ? '未命名附件' : attachment.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                    color: AppColors.ink,
                  ),
                ),
                if (sizeLabel.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      sizeLabel,
                      style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 36,
            height: 36,
            child: downloading
                ? Padding(
                    padding: const EdgeInsets.all(9),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.campusBlue,
                    ),
                  )
                : IconButton(
                    key: Key('mail-attachment-download-$index'),
                    tooltip: '下载附件',
                    onPressed: () => _downloadAttachment(index, attachment),
                    color: AppColors.campusBlue,
                    icon: const Icon(Icons.download_rounded, size: 20),
                  ),
          ),
        ],
      ),
    );
  }

  IconData _attachmentIcon(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final ext = dot >= 0 ? fileName.substring(dot + 1).toLowerCase() : '';
    switch (ext) {
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'doc':
      case 'docx':
        return Icons.description_outlined;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Icons.table_chart_outlined;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow_outlined;
      case 'zip':
      case 'rar':
      case '7z':
        return Icons.folder_zip_outlined;
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'gif':
      case 'webp':
        return Icons.image_outlined;
      case 'mp4':
        return Icons.videocam_outlined;
      case 'mp3':
        return Icons.audiotrack_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }

  Widget _buildLoadingCard() {
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 18),
      child: Column(
        children: [
          CircularProgressIndicator(
            strokeWidth: 2.2,
            color: AppColors.campusBlue,
          ),
          const SizedBox(height: 14),
          Text(
            '正在加载邮件正文…',
            style: TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyBody() {
    final hasAttachments = _attachments.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: Text(
          hasAttachments ? '这封邮件没有文字正文，请查看上方附件' : '（暂无正文）',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, color: AppColors.muted),
        ),
      ),
    );
  }

  Widget _buildErrorCard(String message) {
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          M3IconBadge(
            icon: Icons.cloud_off_rounded,
            color: AppColors.danger,
            size: 46,
            iconSize: 22,
            radius: AppRadii.small,
          ),
          const SizedBox(height: 12),
          Text(
            '正文加载失败',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.muted),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: _loading ? null : _load,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _buildInlineWarning(String message) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: AppColors.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '刷新正文失败：$message',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
          TextButton(
            onPressed: _loading ? null : _load,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.campusBlue,
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('重试', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

String _formatFullDate(DateTime date) {
  final local = date.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
