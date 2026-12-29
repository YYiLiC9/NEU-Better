import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/shared_axis_switcher.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/auth/auth_session.dart';
import '../../core/auth/credential_store.dart';
import '../../core/network/mail_client.dart';
import 'mail_cache.dart';
import 'mail_feed.dart';
import 'mail_detail_page.dart';
import 'mail_format.dart';
import 'mail_widgets.dart';

const double _maxContentWidth = 760;

enum _MailFilter { all, unread }

/// 邮件（只读收件箱，纯原生）。
///
/// 用已保存的 CAS 会话换 Coremail sid，原生拉取收件箱列表与读信元数据；
/// 正文在详情页原生渲染。初始化失败时只显示原生错误态 + 重试，不再使用
/// WebView / 网页版兜底。
class MailPage extends ConsumerStatefulWidget {
  const MailPage({super.key, required this.session, this.onBack, this.feed});

  final AuthSession session;
  final MailFeed? feed;

  /// 非空表示以「首页二级页」方式内嵌显示（保留底部导航），点击返回调用它。
  final VoidCallback? onBack;

  @override
  ConsumerState<MailPage> createState() => _MailPageState();
}

class _MailPageState extends ConsumerState<MailPage> {
  late final _feed =
      widget.feed ??
      MailFeed(widget.session, credentials: ref.read(credentialStoreProvider));
  MailClient? _client;
  bool _refreshing = false;
  bool _refreshFailed = false;
  List<MailSummary> _items = const [];
  bool _loading = true;
  String? _error;
  MailSummary? _detail;
  _MailFilter _filter = _MailFilter.all;

  @override
  void initState() {
    super.initState();
    // 有本地缓存时立即渲染，避免进入邮件页先看到整屏 loading。
    final cached = MailCache.instance.itemsFor(widget.session.studentId);
    if (cached.isNotEmpty) {
      _items = cached;
      _loading = false;
    }
    unawaited(_hydrateAndLoad());
  }

  /// 磁盘缓存与网络刷新并行：缓存先回来先渲染，网络结果始终不被缓存读取阻塞。
  Future<void> _hydrateAndLoad() async {
    final studentId = widget.session.studentId;
    unawaited(
      MailCache.instance
          .loadFor(studentId)
          .then((cached) {
            if (!mounted || _items.isNotEmpty || _client != null) return;
            if (cached.isNotEmpty) {
              setState(() {
                _items = cached;
                _loading = false;
              });
            }
          })
          .catchError((_) {}),
    );
    await _load();
  }

  @override
  void dispose() {
    if (widget.feed == null) _feed.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_refreshing || !_feed.active) return;
    setState(() {
      _refreshing = true;
      _refreshFailed = false;
      if (_items.isEmpty) _loading = true;
      _error = null;
    });
    try {
      final (client, items) = await _feed.refresh().timeout(
        const Duration(seconds: 20),
      );
      if (!mounted) return;
      setState(() {
        _client = client;
        _items = items;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      if (error is MailSessionExpired) {
        _client = null;
      }
      setState(() {
        _loading = false;
        // 已有缓存时不遮挡列表，改用顶部提示条告知刷新失败。
        if (_items.isEmpty) {
          _error = _describe(error);
        } else {
          _refreshFailed = true;
        }
      });
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  String _describe(Object error) {
    if (error is MailSessionExpired) return '邮箱登录状态已过期，请重新登录后重试';
    if (error is MailException) return error.toString();
    return '邮件加载失败：$error';
  }

  void _openDetail(MailSummary summary) {
    final client = _client;
    if (client == null || !_feed.active) return;
    if (!summary.read) {
      unawaited(_markRead(summary, client));
    }
    if (widget.onBack != null) {
      setState(() => _detail = summary);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MailDetailPage(
          client: client,
          summary: summary,
          session: widget.session,
        ),
      ),
    );
  }

  /// 点开未读邮件：先本地置已读（列表/未读数立即更新），再尽力同步远程。
  /// 远程失败只记录日志，不阻塞进入详情。
  Future<void> _markRead(MailSummary summary, MailClient client) async {
    if (!mounted) return;
    _feed.markRead(summary.id);
    setState(() {
      _items = [
        for (final item in _items)
          if (item.id == summary.id)
            MailSummary(
              id: item.id,
              subject: item.subject,
              from: item.from,
              to: item.to,
              receivedDate: item.receivedDate,
              read: true,
              hasAttachment: item.hasAttachment,
            )
          else
            item,
      ];
    });
    unawaited(MailCache.instance.save(widget.session.studentId, _items));
    try {
      await client.markRead(summary.id);
    } catch (error) {
      debugPrint('邮件远程标记已读失败（本地已置已读）：$error');
    }
  }

  int get _unreadCount => _items.where((item) => !item.read).length;

  List<MailSummary> get _visibleItems {
    if (_filter == _MailFilter.unread) {
      return [
        for (final item in _items)
          if (!item.read) item,
      ];
    }
    return _items;
  }

  @override
  Widget build(BuildContext context) {
    final embedded = widget.onBack != null;
    final pageBackground = Theme.of(context).scaffoldBackgroundColor;
    final onBack =
        widget.onBack ??
        (Navigator.of(context).canPop()
            ? () => Navigator.of(context).maybePop()
            : null);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SecondaryPageHeader(
          title: '邮件',
          onBack: onBack,
          actions: [
            IconButton(
              tooltip: '刷新收件箱',
              onPressed: _refreshing ? null : () => _load(refresh: true),
              color: AppColors.muted,
              icon: _refreshing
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
        _buildFilterBar(),
        Expanded(child: _buildBody()),
      ],
    );

    final listPage = embedded
        ? ColoredBox(color: pageBackground, child: content)
        : Scaffold(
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

    final detailPage = (_detail != null && _client != null)
        ? MailDetailPage(
            client: _client!,
            summary: _detail!,
            session: widget.session,
            onBack: () => setState(() => _detail = null),
          )
        : null;

    return SharedAxisSwitcher(
      forward: detailPage != null,
      child: detailPage != null
          ? KeyedSubtree(
              key: ValueKey('mail-detail-${_detail!.id}'),
              child: detailPage,
            )
          : KeyedSubtree(key: const ValueKey('mail-list'), child: listPage),
    );
  }

  Widget _buildFilterBar() {
    final compact = MediaQuery.sizeOf(context).width < 760;
    final horizontalPad = compact ? 16.0 : 24.0;
    final tabs = <(_MailFilter value, String label)>[
      (_MailFilter.all, '全部 ${_items.length}'),
      (_MailFilter.unread, '未读 $_unreadCount'),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxContentWidth),
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontalPad, 2, horizontalPad, 8),
          child: Row(
            children: [
              for (final (value, label) in tabs) ...[
                _FilterChip(
                  label: label,
                  selected: _filter == value,
                  onTap: () {
                    if (_filter == value) return;
                    setState(() => _filter = value);
                  },
                ),
                const SizedBox(width: 8),
              ],
              const Spacer(),
              const MailBranchBadge(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _items.isEmpty) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: AppColors.campusBlue,
        ),
      );
    }
    if (_error != null && _items.isEmpty) {
      return _buildErrorState();
    }
    final visible = _visibleItems;
    final horizontalPad = MediaQuery.sizeOf(context).width < 760 ? 16.0 : 24.0;
    return Column(
      children: [
        if (_refreshFailed)
          Padding(
            padding: EdgeInsets.fromLTRB(horizontalPad, 2, horizontalPad, 0),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                child: _RefreshFailedBanner(
                  onRetry: () => _load(refresh: true),
                ),
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.campusBlue,
            onRefresh: () => _load(refresh: true),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                child: visible.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
                        children: [_buildEmptyState()],
                      )
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          horizontalPad,
                          4,
                          horizontalPad,
                          24,
                        ),
                        itemCount: visible.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = visible[index];
                          return _MailListItem(
                            item: item,
                            onTap: () => _openDetail(item),
                          );
                        },
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    final isUnreadFilter = _filter == _MailFilter.unread && _items.isNotEmpty;
    return Column(
      children: [
        const SizedBox(height: 36),
        M3IconBadge(
          icon: isUnreadFilter
              ? Icons.mark_email_read_outlined
              : Icons.inbox_outlined,
          color: AppColors.campusBlue,
          size: 56,
          iconSize: 28,
          radius: 18,
        ),
        const SizedBox(height: 14),
        Text(
          isUnreadFilter ? '没有未读邮件' : '收件箱暂无邮件',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          isUnreadFilter ? '所有邮件都已读过了' : '下拉列表或点右上角按钮刷新',
          style: TextStyle(fontSize: 12.5, color: AppColors.muted),
        ),
        if (isUnreadFilter) ...[
          const SizedBox(height: 14),
          FilledButton.tonal(
            onPressed: () => setState(() => _filter = _MailFilter.all),
            child: const Text('查看全部邮件'),
          ),
        ],
      ],
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: M3SurfaceCard(
            radius: AppRadii.card,
            color: AppColors.surface,
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                M3IconBadge(
                  icon: Icons.cloud_off_rounded,
                  color: AppColors.danger,
                  size: 52,
                  iconSize: 26,
                  radius: AppRadii.small,
                ),
                const SizedBox(height: 14),
                Text(
                  '邮件加载失败',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _error ?? '',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                ),
                const SizedBox(height: 16),
                FilledButton.tonal(
                  onPressed: () => _load(refresh: true),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.pill),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? scheme.primary : AppColors.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _RefreshFailedBanner extends StatelessWidget {
  const _RefreshFailedBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadii.small),
      child: InkWell(
        onTap: onRetry,
        borderRadius: BorderRadius.circular(AppRadii.small),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.wifi_off_rounded, size: 15, color: AppColors.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '刷新失败，当前显示缓存邮件 · 点击重试',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MailListItem extends StatelessWidget {
  const _MailListItem({required this.item, required this.onTap});

  final MailSummary item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final unread = !item.read;
    final dateText = formatMailDate(item.receivedDate);
    return M3SurfaceCard(
      radius: AppRadii.card,
      color: AppColors.surface,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MailSenderAvatar(sender: item.from, size: 38, highlight: unread),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        formatMailSenderName(item.from),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: unread
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: unread ? AppColors.ink : AppColors.muted,
                        ),
                      ),
                    ),
                    if (unread) ...[
                      const SizedBox(width: 6),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.campusBlue,
                        ),
                      ),
                    ],
                    if (dateText.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        dateText,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: unread
                              ? AppColors.campusBlueDeep
                              : AppColors.faint,
                          fontWeight: unread
                              ? FontWeight.w600
                              : FontWeight.w400,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  item.subject.isEmpty ? '(无主题)' : item.subject,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.35,
                    fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                    color: unread
                        ? AppColors.ink
                        : AppColors.ink.withValues(alpha: 0.86),
                  ),
                ),
                if (item.hasAttachment) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.attach_file_rounded,
                        size: 13,
                        color: AppColors.faint,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '含附件',
                        style: TextStyle(fontSize: 11, color: AppColors.faint),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
