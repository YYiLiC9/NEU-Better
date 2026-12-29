import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/models/news_models.dart';

/// 板块选择页：校内通知固定必选且禁用，其余可搜索、分组多选。
///
/// 完成后通过 [Navigator.pop] 返回 `List<String>`（始终包含校内通知）。
class NewsSectionsPage extends StatefulWidget {
  const NewsSectionsPage({
    super.key,
    required this.sections,
    required this.initialSelected,
  });

  final List<NewsSection> sections;
  final List<String> initialSelected;

  @override
  State<NewsSectionsPage> createState() => _NewsSectionsPageState();
}

class _NewsSectionsPageState extends State<NewsSectionsPage> {
  static const double _maxContentWidth = 720;

  late final TextEditingController _search;
  late Set<String> _selected;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _search = TextEditingController();
    _selected = <String>{
      NewsPrefs.internalNoticeId,
      ...widget.initialSelected,
    }..removeWhere((id) => id.isEmpty);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<NewsSection> get _selectable => widget.sections
      .where((section) {
        final query = _query.trim();
        if (query.isEmpty) return true;
        return section.name.contains(query);
      })
      .toList(growable: false);

  Map<String, List<NewsSection>> get _grouped {
    final groups = <String, List<NewsSection>>{};
    for (final section in _selectable) {
      groups.putIfAbsent(section.group, () => <NewsSection>[]).add(section);
    }
    return groups;
  }

  void _toggle(String id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  void _done() {
    final ids = <String>[
      NewsPrefs.internalNoticeId,
      for (final section in widget.sections)
        if (section.id != NewsPrefs.internalNoticeId &&
            _selected.contains(section.id))
          section.id,
    ];
    Navigator.of(context).pop(ids);
  }

  bool get _compact => MediaQuery.sizeOf(context).width < 760;

  @override
  Widget build(BuildContext context) {
    final groups = _grouped;
    final horizontalPad = _compact ? 16.0 : 24.0;
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showWindowsTitleBar) const WindowsTitleBar(),
            SecondaryPageHeader(
              title: '选择板块',
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                FilledButton.tonal(
                  key: const Key('news-sections-done'),
                  onPressed: _done,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: Text('完成 · 已选 ${_selected.length}'),
                ),
              ],
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: _maxContentWidth,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPad,
                          6,
                          horizontalPad,
                          10,
                        ),
                        child: TextField(
                          key: const Key('news-sections-search'),
                          controller: _search,
                          style: TextStyle(fontSize: 14, color: AppColors.ink),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '搜索板块',
                            hintStyle: TextStyle(
                              fontSize: 13.5,
                              color: AppColors.faint,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 19,
                              color: AppColors.muted,
                            ),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空搜索',
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                      color: AppColors.muted,
                                    ),
                                    onPressed: () {
                                      _search.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                            filled: true,
                            fillColor: AppColors.surface,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide.none,
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(
                                color: AppColors.campusBlue,
                                width: 1.2,
                              ),
                            ),
                          ),
                          onChanged: (value) => setState(() => _query = value),
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPad,
                            0,
                            horizontalPad,
                            28 + MediaQuery.paddingOf(context).bottom,
                          ),
                          children: [
                            for (final entry in groups.entries) ...[
                              if (entry.key.trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    4,
                                    10,
                                    4,
                                    8,
                                  ),
                                  child: Text(
                                    entry.key,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.muted,
                                    ),
                                  ),
                                ),
                              M3SurfaceCard(
                                radius: 18,
                                color: AppColors.surface,
                                child: Column(
                                  children: [
                                    for (
                                      var i = 0;
                                      i < entry.value.length;
                                      i++
                                    ) ...[
                                      if (i > 0)
                                        Divider(
                                          height: 1,
                                          thickness: 0.6,
                                          indent: 52,
                                          color: AppColors.lineSoft,
                                        ),
                                      _buildSectionTile(entry.value[i]),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                            if (groups.isEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 24),
                                child: M3SurfaceCard(
                                  radius: 20,
                                  color: AppColors.surface,
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      M3IconBadge(
                                        icon: Icons.search_off_rounded,
                                        color: AppColors.muted,
                                        size: 46,
                                        iconSize: 22,
                                        radius: 14,
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        '没有匹配的板块',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTile(NewsSection section) {
    final locked = section.id == NewsPrefs.internalNoticeId;
    final tile = CheckboxListTile(
      key: ValueKey('news-section-${section.id}'),
      value: locked ? true : _selected.contains(section.id),
      onChanged: locked ? null : (_) => _toggle(section.id),
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      activeColor: AppColors.campusBlue,
      title: Row(
        children: [
          Expanded(
            child: Text(
              section.name,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
                color: locked ? AppColors.muted : AppColors.ink,
              ),
            ),
          ),
          if (locked)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: ShapeDecoration(
                color: AppColors.blueWash,
                shape: const StadiumBorder(),
              ),
              child: Text(
                '必选',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.campusBlueDeep,
                ),
              ),
            ),
        ],
      ),
    );
    return locked ? Opacity(opacity: 0.72, child: tile) : tile;
  }
}
