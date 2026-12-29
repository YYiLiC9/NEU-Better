import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/secondary_page_header.dart';
import '../../core/models/news_models.dart';

/// 板块选择页：可搜索、分组多选；已选板块可长按拖动排序。
///
/// 每次勾选或排序都会通过 [onChanged] 即时回传最新的板块顺序。
class NewsSectionsPage extends StatefulWidget {
  const NewsSectionsPage({
    super.key,
    required this.sections,
    required this.initialSelected,
    required this.onChanged,
  });

  final List<NewsSection> sections;
  final List<String> initialSelected;
  final ValueChanged<List<String>> onChanged;

  @override
  State<NewsSectionsPage> createState() => _NewsSectionsPageState();
}

class _NewsSectionsPageState extends State<NewsSectionsPage> {
  late final TextEditingController _search;
  late final List<String> _selected;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _search = TextEditingController();
    _selected = <String>[];
    for (final id in widget.initialSelected) {
      if (id.isNotEmpty && !_selected.contains(id)) _selected.add(id);
    }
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

  NewsSection? _sectionOf(String id) {
    for (final section in widget.sections) {
      if (section.id == id) return section;
    }
    return null;
  }

  void _toggle(String id) {
    setState(() {
      final index = _selected.indexOf(id);
      if (index >= 0) {
        _selected.removeAt(index);
      } else {
        _selected.add(id);
      }
    });
    _emit();
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      final id = _selected.removeAt(oldIndex);
      _selected.insert(newIndex, id);
    });
    _emit();
  }

  void _emit() {
    final valid = widget.sections.map((section) => section.id).toSet();
    widget.onChanged(<String>[
      for (final id in _selected)
        if (valid.contains(id)) id,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _grouped;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.edgeToEdgeOverlayStyle(isDark: isDark),
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SecondaryPageHeader(
                title: '选择板块',
                onBack: () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: CustomScrollView(
                      slivers: [
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                            child: _buildSearchField(),
                          ),
                        ),
                        if (_selected.isNotEmpty) ...[
                          SliverToBoxAdapter(child: _buildSelectedHeader()),
                          SliverReorderableList(
                            itemCount: _selected.length,
                            onReorderItem: _reorder,
                            itemBuilder: _buildSelectedRow,
                          ),
                          const SliverToBoxAdapter(child: SizedBox(height: 10)),
                        ],
                        for (final entry in groups.entries) ...[
                          SliverToBoxAdapter(child: _buildGroupHeader(entry.key)),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                              child: M3SurfaceCard(
                                radius: AppRadii.card,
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
                                          thickness: 1,
                                          indent: 12,
                                          endIndent: 12,
                                          color: AppColors.lineSoft,
                                        ),
                                      _buildTile(entry.value[i]),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (groups.isEmpty)
                          SliverToBoxAdapter(child: _buildEmptyResult()),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: 28 + MediaQuery.paddingOf(context).bottom,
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
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      key: const Key('news-sections-search'),
      controller: _search,
      cursorColor: AppColors.campusBlue,
      style: TextStyle(fontSize: 14.5, height: 1.3, color: AppColors.ink),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: '搜索板块',
        hintStyle: TextStyle(
          fontSize: 13.5,
          height: 1.3,
          fontWeight: FontWeight.w500,
          color: AppColors.faint,
        ),
        prefixIcon: Icon(Icons.search_rounded, size: 19, color: AppColors.muted),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 42,
          minHeight: 42,
        ),
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
          borderSide: BorderSide(color: AppColors.campusBlue, width: 1.2),
        ),
      ),
      onChanged: (value) => setState(() => _query = value),
    );
  }

  Widget _buildSelectedHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Row(
        children: [
          Text(
            '已选 ${_selected.length}',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.2,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(width: 10),
          Icon(
            Icons.drag_indicator_rounded,
            size: 14,
            color: AppColors.faint,
          ),
          const SizedBox(width: 3),
          Expanded(
            child: Text(
              '长按能够拖动已选选项进行排序',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.2,
                color: AppColors.faint,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedRow(BuildContext context, int index) {
    final id = _selected[index];
    final section = _sectionOf(id);
    final name = section?.name ?? '板块';
    final pigment = AppColors.pigmentFor(section?.group ?? name);
    return Padding(
      key: ValueKey<String>('news-selected-$id'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: ReorderableDelayedDragStartListener(
        index: index,
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadii.small),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: 46,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Container(
                  width: 3,
                  height: 16,
                  decoration: BoxDecoration(
                    color: pigment.$2,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                ReorderableDragStartListener(
                  index: index,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Icon(
                      Icons.drag_handle_rounded,
                      size: 20,
                      color: AppColors.faint,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTile(NewsSection section) {
    final selected = _selected.contains(section.id);
    return CheckboxListTile(
      key: ValueKey('news-section-${section.id}'),
      value: selected,
      onChanged: (_) => _toggle(section.id),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      activeColor: AppColors.campusBlue,
      checkColor: Theme.of(context).colorScheme.onPrimary,
      title: Text(
        section.name,
        style: TextStyle(
          fontSize: 14.5,
          height: 1.35,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: AppColors.ink,
        ),
      ),
    );
  }

  Widget _buildGroupHeader(String name) {
    if (name.trim().isEmpty) return const SizedBox(height: 14);
    final pigment = AppColors.pigmentFor(name);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: pigment.$2,
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: pigment.$2,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyResult() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 56, 20, 0),
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.blueWash,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.search_off_rounded,
              size: 28,
              color: AppColors.campusBlue,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '没有匹配的板块',
            style: TextStyle(
              fontSize: 15,
              height: 1.3,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '换个关键词试试',
            style: TextStyle(fontSize: 12.5, height: 1.5, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}