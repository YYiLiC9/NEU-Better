import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../app/theme/app_motion.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/m3_surfaces.dart';
import '../../app/widgets/shared_axis_switcher.dart';
import '../../app/widgets/windows_title_bar.dart';
import '../../core/settings/app_settings.dart';
import '../../core/storage/account_scope.dart';
import 'campus_schedule_resolver.dart';
import 'course_note_store.dart';
import 'course_override_store.dart';
import 'timetable_models.dart';
import 'timetable_overlay.dart';
import 'timetable_schedule.dart';
import 'timetable_store.dart';
import 'timetable_widget_service.dart';
import 'yjs_timetable_page.dart';

part 'widgets/timetable_chrome.dart';
part 'widgets/timetable_week_grid.dart';
part 'widgets/timetable_exam_widgets.dart';
part 'widgets/timetable_day_agenda.dart';
part 'widgets/course_detail_sheet.dart';
part 'widgets/course_editor_sheet.dart';

/// 课表数据的跨重建共享缓存：主题切换会重挂载根子树，把它放在
/// ProviderScope 层可在重建后立即恢复（含考试信息），不必再读磁盘。
final timetableDataProvider = StateProvider<TimetableData?>((ref) => null);
final timetableAccountProvider = StateProvider<String?>((ref) => null);

/// 课表本地覆盖层（新增/修改/删除）的跨重建共享缓存。
/// 主题切换会重挂载根子树，放在 ProviderScope 层可在重建后立刻恢复。
final timetableOverlayProvider = StateProvider<TimetableOverlay?>(
  (ref) => null,
);

/// 课表视图状态（当前周 / 选中星期 / 周或日视图）的跨重建缓存：
/// 主题切换会重挂载根子树，恢复这些状态避免跳回当前周/日视图，
/// 从而避免「切主题后原本查看那周的考试标签消失」。
class _TimetableViewState {
  const _TimetableViewState({this.week, this.day, this.weekView = true});

  final int? week;
  final int? day;
  final bool weekView;
}

final timetableViewProvider = StateProvider<_TimetableViewState>(
  (ref) => const _TimetableViewState(),
);

const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

/// 按「每周起始日」返回 7 列的显示顺序（元素是 1=周一 … 7=周日）。
/// 只调整显示顺序，数据里 [CourseSession.day] 的语义不变。
List<int> _orderedDaysFor(WeekStart weekStart) {
  return weekStart == WeekStart.sunday
      ? const [7, 1, 2, 3, 4, 5, 6]
      : const [1, 2, 3, 4, 5, 6, 7];
}

const _headerHeight = 40.0;
const _timeGutterWidth = 64.0;
const _minSlotHeight = 34.0;
const _maxSlotHeight = 54.0;

/// 午休（第 4 节后）与晚休（第 8 节后）的视觉留白。格子本身按节次等分，
/// 这里把真实作息中的长间隔折成一条横条；22px 才能放下「午休/晚休」
/// 字样（12px 会裁字）。
const _breakGap = 22.0;

double _gridHeightFor(double slotHeight) =>
    PeriodTimes.periodsPerDay * slotHeight + 2 * _breakGap;

double _slotTopFor(double slotHeight, int period) {
  var top = (period - 1) * slotHeight;
  if (period > 4) top += _breakGap;
  if (period > 8) top += _breakGap;
  return top;
}

double _slotSpanHeightFor(double slotHeight, int startPeriod, int endPeriod) {
  var height = (endPeriod - startPeriod + 1) * slotHeight;
  if (startPeriod <= 4 && endPeriod >= 5) height += _breakGap;
  if (startPeriod <= 8 && endPeriod >= 9) height += _breakGap;
  return height;
}

String _dateLabel(DateTime date) => '${date.month}/${date.day}';

String _examTimeLabel(ExamEntry exam) {
  final start = exam.startTime;
  if (start == null || start.isEmpty) return '';
  final end = exam.endTime;
  if (end == null || end.isEmpty) return start;
  return '$start–$end';
}

class TimetablePage extends ConsumerStatefulWidget {
  const TimetablePage({
    super.key,
    this.compact = false,
    this.mobile = false,
    this.visible = true,
    this.account,
  });

  final bool compact;
  final bool visible;
  final String? account;

  /// 手机端专属：竖屏满屏周视图（7 列完整显示、12 节完整显示）。
  final bool mobile;

  @override
  ConsumerState<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends ConsumerState<TimetablePage>
    with WidgetsBindingObserver {
  late final _scope = AccountScope.scopedName(
    'timetable',
    account: widget.account,
  );

  bool get _active => mounted && _scope == AccountScope.scopedName('timetable');

  /// 当前学期主官方快照（与 `timetableDataProvider` / 首页 / 桌面小部件同步）。
  TimetableData _primaryData = TimetableData.empty;

  /// 当前正在查看的官方快照（可能为历史/未来学期，也可能等于 [_primaryData]）。
  TimetableData _officialData = TimetableData.empty;

  /// 非空表示正在手动浏览其他学期；为空表示跟随当前主学期。
  String? _viewingTermCode;

  /// 已知开放学期列表（按学期码降序）。
  List<AcademicTerm> _knownTerms = const <AcademicTerm>[];

  /// 本地覆盖层（用户新增 / 修改 / 删除，按学期隔离）。
  TimetableOverlay _overlay = TimetableOverlay.empty;

  /// 展示用数据 = applyOverlay(_officialData, _overlay)。
  TimetableData _data = TimetableData.empty;
  int _week = 1;
  int _selectedDay = DateTime.now().weekday.clamp(1, 7);
  late DateTime _selectedDate = DateTime.now();
  int _direction = 1;
  bool _weekView = true;
  int? _selectedCellDay;
  int? _selectedCellPeriod;
  bool _routeVisible = true;
  TimetableSchedule? _cachedSchedule;
  Timer? _minuteTimer;
  final ScrollController _scrollController = ScrollController();

  /// 课程备注（键 = 课程 id），独立存 course_notes.json，不受同步覆盖。
  Map<String, String> _courseNotes = <String, String>{};

  @override
  void initState() {
    super.initState();
    _loadNotes();
    final ownsSnapshot =
        ref.read(timetableAccountProvider) == _scope || widget.account == null;
    final shared = ownsSnapshot ? ref.read(timetableDataProvider) : null;
    final sharedOverlay = ownsSnapshot
        ? ref.read(timetableOverlayProvider)
        : null;
    final savedView = ref.read(timetableViewProvider);
    // 周/日视图选择持久化在 settings.json；冷启动与主题重挂载都从设置读取。
    _weekView = ref.read(appSettingsProvider).timetableWeekView;
    ref.listenManual<bool>(
      appSettingsProvider.select((settings) => settings.timetableWeekView),
      (previous, next) {
        if (!mounted || _weekView == next) return;
        setState(() => _weekView = next);
      },
    );
    if (shared != null) {
      // 从 Provider 恢复（主题重挂载后仍保留课表、考试数据与正在查看的周）。
      _primaryData = shared;
      _officialData = shared;
      _mergeKnownTerms(shared);
      _overlay = sharedOverlay ?? TimetableOverlay.empty;
      _data = applyOverlay(_officialData, _overlay);
      _week =
          savedView.week ??
          TimetableSchedule(
            _officialData,
            weekStartSetting: ref.read(appSettingsProvider).weekStart,
          ).displayWeekFor(DateTime.now());
      _selectedDay = (savedView.day ?? _selectedDay).clamp(1, 7);
      _selectedDate = _resolveSelectedDateInPage(_week, _selectedDay);
      // Provider 里可能只有刚自动同步的官方数据（home 写入），覆盖层需从磁盘补读。
      if (sharedOverlay == null) _bootstrapOverlay();
    } else {
      if (savedView.day != null) {
        _selectedDay = savedView.day!.clamp(1, 7);
      }
      _bootstrap();
    }
    timetableChanged.addListener(_onTimetableChanged);
    courseOverridesChanged.addListener(_onOverridesChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    _scheduleClock();
  }

  @override
  void didUpdateWidget(covariant TimetablePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) _scheduleClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _scheduleClock();
    if (state == AppLifecycleState.resumed && widget.visible && _routeVisible) {
      setState(() {});
    }
  }

  void _scheduleClock() {
    _minuteTimer?.cancel();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!widget.visible ||
        !_routeVisible ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached) {
      return;
    }
    final now = DateTime.now();
    final minute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    _minuteTimer = Timer(
      minute.add(const Duration(minutes: 1)).difference(now),
      () {
        if (!mounted) return;
        setState(() {});
        _scheduleClock();
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timetableChanged.removeListener(_onTimetableChanged);
    courseOverridesChanged.removeListener(_onOverridesChanged);
    _minuteTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _onTimetableChanged() {
    _loadCachedTimetable(force: true);
  }

  void _onOverridesChanged() {
    _reloadOverlay();
  }

  CourseOverrideStore _overrideStoreFor(TimetableData data) {
    final code = data.effectiveTermCode;
    return CourseOverrideStore(
      account: widget.account,
      termCode: code.isEmpty ? null : code,
      migrateLegacy: _viewingTermCode == null,
    );
  }

  void _mergeKnownTerms(TimetableData data) {
    final byCode = <String, AcademicTerm>{
      for (final term in _knownTerms) term.code: term,
    };
    for (final term in data.availableTerms) {
      if (!AcademicTerm.isValidCode(term.code)) continue;
      final existing = byCode[term.code];
      byCode[term.code] = AcademicTerm(
        code: term.code,
        name: term.name.isEmpty ? AcademicTerm.formatName(term.code) : term.name,
        isCurrent: term.isCurrent || (existing?.isCurrent ?? false),
      );
    }
    final code = data.effectiveTermCode;
    if (AcademicTerm.isValidCode(code) && !byCode.containsKey(code)) {
      byCode[code] = AcademicTerm(
        code: code,
        name: data.termName.trim().isEmpty
            ? AcademicTerm.formatName(code)
            : data.termName.trim(),
        isCurrent: identical(data, _primaryData),
      );
    }
    final list = byCode.values.toList()
      ..sort((a, b) => b.code.compareTo(a.code));
    _knownTerms = list;
  }

  /// 冷启动 / 主题重挂载且 Provider 无缓存时：从磁盘读官方快照与覆盖层。
  Future<void> _bootstrap() async {
    final cached = await const TimetableStore().read(account: widget.account);
    if (!_active) return;
    if (cached != null && cached.sessions.isNotEmpty) {
      _overlay = await _overrideStoreFor(cached).read();
      if (!_active) return;
      _applyOfficial(cached, resetView: true);
    } else {
      _overlay = await const CourseOverrideStore().read();
      if (!_active) return;
      // 没有缓存：保持空课表（不显示示例课表），等 HomePage 自动同步后通过
      // timetableChanged 通知刷新；期间界面显示「正在同步」占位。
      _data = applyOverlay(_officialData, _overlay);
      setState(() {});
    }
  }

  /// 只补读覆盖层（Provider 已有官方数据但没有覆盖层时使用）。
  Future<void> _bootstrapOverlay() async {
    final overlay = await _overrideStoreFor(_officialData).read();
    if (!_active) return;
    _overlay = overlay;
    _recomputeOverlay();
  }

  Future<void> _loadCachedTimetable({bool force = false}) async {
    final cached = await const TimetableStore().read(account: widget.account);
    if (!_active || cached == null || identical(cached, _primaryData)) return;
    _primaryData = cached;
    _mergeKnownTerms(cached);
    if (_viewingTermCode != null) {
      if (mounted) setState(() {});
      return;
    }
    if (!force && _officialData.sessions.isNotEmpty) return;
    _overlay = await _overrideStoreFor(cached).read();
    if (!_active) return;
    _applyOfficial(cached, resetView: true);
  }

  /// 从磁盘重新读取覆盖层（设置里清除修改后会触发）。
  Future<void> _reloadOverlay() async {
    final overlay = await _overrideStoreFor(_officialData).read();
    if (!_active) return;
    _overlay = overlay;
    _recomputeOverlay();
  }

  /// 落官方快照：更新官方数据并重算展示数据；[resetView] 时刷新到当前教学周。
  void _applyOfficial(TimetableData official, {bool resetView = false}) {
    if (_viewingTermCode == null) {
      _primaryData = official;
    }
    _officialData = official;
    _mergeKnownTerms(official);
    _data = applyOverlay(_officialData, _overlay);
    if (_viewingTermCode == null) {
      ref.read(timetableAccountProvider.notifier).state = _scope;
      ref.read(timetableDataProvider.notifier).state = _officialData;
      ref.read(timetableOverlayProvider.notifier).state = _overlay;
    }
    final savedView = ref.read(timetableViewProvider);
    setState(() {
      if (resetView) {
        _week = _viewingTermCode != null
            ? 1
            : (savedView.week ??
                  TimetableSchedule(
                    _officialData,
                    weekStartSetting: ref.read(appSettingsProvider).weekStart,
                  ).displayWeekFor(DateTime.now()));
        _selectedDay = _viewingTermCode != null
            ? 1
            : (savedView.day ?? _selectedDay).clamp(1, 7);
        _selectedDate = _resolveSelectedDateInPage(_week, _selectedDay);
      }
    });
    unawaited(_migrateNoteKeys());
  }

  /// 提交覆盖层改动：重算展示数据、按学期落盘；仅当前学期更新 Provider 与小部件。
  void _commitOverlay(TimetableOverlay overlay) {
    _overlay = overlay;
    _data = applyOverlay(_officialData, _overlay);
    if (_viewingTermCode == null) {
      ref.read(timetableOverlayProvider.notifier).state = _overlay;
      ref.read(timetableDataProvider.notifier).state = _officialData;
    }
    setState(() {});
    unawaited(_overrideStoreFor(_officialData).save(_overlay));
    if (_viewingTermCode == null) {
      unawaited(TimetableWidgetService.sync(_data));
    }
  }

  void _recomputeOverlay() {
    _data = applyOverlay(_officialData, _overlay);
    if (_viewingTermCode == null) {
      ref.read(timetableOverlayProvider.notifier).state = _overlay;
    }
    setState(() {});
    if (_viewingTermCode == null) {
      unawaited(TimetableWidgetService.sync(_data));
    }
  }

  /// 记录当前视图状态，供主题重挂载后恢复。
  void _persistView() {
    ref.read(timetableViewProvider.notifier).state = _TimetableViewState(
      week: _week,
      day: _selectedDay,
      weekView: _weekView,
    );
  }

  Future<void> _loadNotes() async {
    final notes = await const CourseNoteStore().read();
    if (!mounted || notes.isEmpty) return;
    setState(() => _courseNotes = notes);
    unawaited(_migrateNoteKeys());
  }

  Future<void> _openCourse(CourseSession session, {DateTime? cellDate}) {
    final effectiveDate =
        cellDate ?? dateForWeekDayInLogicWeek(_week, session.day);
    final logicWeek = _logicWeekOfDate(effectiveDate);
    return showCourseDetail(
      context,
      session: session,
      initialNote: _noteFor(session),
      onNoteChanged: (text) => _saveNote(session, text),
      onEdit: () => _editCourse(session, cellDate: effectiveDate),
      onDeleteThisCourse: () => _deleteCourse(session, allWeeks: true),
      onDeleteThisWeek: () =>
          _deleteCourse(session, allWeeks: false, logicWeek: logicWeek),
    );
  }

  /// 逻辑周 [logicWeek]（周日～周六）内星期 [day]（1=周一…7=周日）的日期。
  DateTime? dateForWeekDayInLogicWeek(int logicWeek, int day) =>
      _schedule.dateForWeekDay(logicWeek, day);

  int _logicWeekOfDate(DateTime? date) {
    if (date == null) return _week;
    return _data.weekFor(date).clamp(1, _data.weekLimit);
  }

  /// 在显示页 [pageWeek] 中找到星期 [day] 对应的具体日期。
  DateTime _resolveSelectedDateInPage(int pageWeek, int day) {
    final days = _orderedDaysFor(ref.read(appSettingsProvider).weekStart);
    final index = days.indexOf(day).clamp(0, 6);
    final base = _schedule.weekStartFor(pageWeek);
    if (base == null) {
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day);
    }
    return base.add(Duration(days: index));
  }

  /// 备注按「课程名」共享；兼容旧数据里以课程 id 为键的备注。
  String _noteFor(CourseSession session) =>
      _courseNotes[courseNameKey(session)] ?? _courseNotes[session.id] ?? '';

  Future<void> _openExam(ExamEntry exam) {
    return showCourseDetail(context, exam: exam);
  }

  /// 手机端考试安排入口：底部弹窗列出全部考试，无需翻到考试周。
  Future<void> _openExamScheduleSheet() {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      showDragHandle: false,
      backgroundColor: AppColors.canvas,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.82,
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: _ExamScheduleSection(
                      exams: _allExams,
                      onOpenExam: _openExam,
                      onClose: () => Navigator.of(sheetContext).pop(),
                      mobile: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 手机端头部「考试」入口按钮：有未考考试时高亮并显示未考场数角标。
  Widget _examEntryButton() {
    final now = DateTime.now();
    final unfinishedCount = _allExams
        .where((exam) => !isExamEnded(exam, now))
        .length;
    final hasUnfinished = unfinishedCount > 0;
    return M3Pressable(
      child: Material(
        color: hasUnfinished ? AppColors.blueWash : AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _openExamScheduleSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.event_note_outlined,
                  size: 16,
                  color: hasUnfinished ? AppColors.campusBlue : AppColors.muted,
                ),
                const SizedBox(width: 4),
                Text(
                  '考试',
                  style: TextStyle(
                    color: hasUnfinished ? AppColors.campusBlue : AppColors.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (hasUnfinished) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.campusBlue,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$unfinishedCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 官方课程的原指纹：用官方快照按 id 反查，避免课程被改过 day/period 后失配。
  CourseSession? _officialSessionFor(CourseSession session) {
    for (final item in _officialData.sessions) {
      if (item.id == session.id) return item;
    }
    return null;
  }

  String _targetKeyFor(CourseSession session) {
    final official = _officialSessionFor(session);
    return courseKey(official ?? session);
  }

  Set<int> _officialWeeksFor(String targetKey) {
    final weeks = <int>{};
    for (final item in _officialData.sessions) {
      if (courseKey(item) == targetKey) weeks.addAll(item.weeks);
    }
    return weeks;
  }

  /// 打开空白格：右键/长按先框选该格，再新增一门课程。
  ///
  /// [cellDate] 是该格的真实日期；若最后一列周日属于下一逻辑周，
  /// 默认勾选的就是下一逻辑周（保存后课程恰好落回这一格）。
  Future<void> _openNewCourse(int day, int period, [DateTime? cellDate]) async {
    setState(() {
      _selectedCellDay = day;
      _selectedCellPeriod = period;
    });
    // 先让本帧把框选画出来，再弹出编辑卡片，避免“卡片先出现/框选被盖住”。
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (!mounted) return;
    final targetLogicWeek = cellDate != null
        ? _logicWeekOfDate(cellDate)
        : _week;
    final result = await showCourseEditor(
      context,
      presetDay: day,
      presetPeriod: period,
      presetWeek: targetLogicWeek,
      totalWeeks: _data.weekLimit,
      dayOrder: _orderedDaysFor(ref.read(appSettingsProvider).weekStart),
      dateForWeekDay: (week, d) => _schedule.dateForWeekDay(week, d),
      allWeeks: {for (var i = 1; i <= _data.weekLimit; i++) i},
      validate: (draft, scope, week) => _validateDraft(draft, null),
    );
    if (!mounted) return;
    setState(() {
      _selectedCellDay = null;
      _selectedCellPeriod = null;
    });
    if (result == null) return;
    final id = 'user-${DateTime.now().microsecondsSinceEpoch}';
    _commitOverlay(_overlay.addCourse(result.session.copyWith(id: id)));
  }

  Future<void> _editCourse(CourseSession session, {DateTime? cellDate}) async {
    final isUser = session.id.startsWith('user-');
    final targetKey = isUser ? '' : _targetKeyFor(session);
    final allWeeks = isUser
        ? {for (var i = 1; i <= _data.weekLimit; i++) i}
        : _officialWeeksFor(targetKey);
    final oldName = session.name.trim();
    final sourceLogicWeek = cellDate != null
        ? _logicWeekOfDate(cellDate)
        : _week;
    final result = await showCourseEditor(
      context,
      editing: session,
      presetWeek: sourceLogicWeek,
      totalWeeks: _data.weekLimit,
      dayOrder: _orderedDaysFor(ref.read(appSettingsProvider).weekStart),
      dateForWeekDay: (week, d) => _schedule.dateForWeekDay(week, d),
      allWeeks: allWeeks.isEmpty ? {...session.weeks} : allWeeks,
      validate: (draft, scope, week) => _validateDraft(
        draft,
        session,
        scope: scope,
        sourceWeek: week ?? sourceLogicWeek,
      ),
    );
    if (result == null || !mounted) return;
    final newName = result.session.name.trim();
    if (isUser) {
      _commitOverlay(
        _overlay.replaceAdded(result.session.copyWith(id: session.id)),
      );
    } else if (result.scope == 'all') {
      _commitOverlay(
        _overlay.modify(
          targetKey: targetKey,
          scope: 'all',
          replacement: result.session.copyWith(weeks: allWeeks),
        ),
      );
    } else {
      final sourceWeek = result.week ?? sourceLogicWeek;
      final targetWeek = result.targetWeek ?? sourceWeek;
      _commitOverlay(
        _overlay.modify(
          targetKey: targetKey,
          scope: 'week',
          week: sourceWeek,
          replacement: result.session.copyWith(weeks: {targetWeek}),
        ),
      );
      if (targetWeek != sourceWeek && mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('已移动到第 $targetWeek 周')));
      }
    }
    if (newName != oldName) {
      _migrateNoteName(oldName, newName);
    }
  }

  /// 课程改名时把旧名备注搬到新名（新名已有备注则不覆盖）。
  Future<void> _migrateNoteName(String oldName, String newName) async {
    final oldKey = oldName;
    if (oldKey == newName || !_courseNotes.containsKey(oldKey)) return;
    final next = Map<String, String>.from(_courseNotes);
    final value = next.remove(oldKey)!;
    if ((next[newName] ?? '').trim().isEmpty) next[newName] = value;
    if (mounted) setState(() => _courseNotes = next);
    await const CourseNoteStore().save(next);
  }

  Future<void> _deleteCourse(
    CourseSession session, {
    required bool allWeeks,
    int? logicWeek,
  }) async {
    final targetLogicWeek = logicWeek ?? _logicWeekOfDate(_selectedDate);
    final message = allWeeks
        ? '删除「${session.name}」的全部安排？'
        : '仅删除「${session.name}」第 $targetLogicWeek 周的安排？';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(allWeeks ? '删除本课程' : '删除本周'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final nameKey = courseNameKey(session);
    if (allWeeks) {
      // 「删除本课程」= 同名课程在所有周的所有安排一并删除。
      var overlay = _overlay;
      final originalKeys = <String>{};
      for (final item in _data.sessions) {
        if (courseNameKey(item) != nameKey) continue;
        if (item.id.startsWith('user-')) {
          overlay = overlay.removeAdded(item.id);
        } else {
          originalKeys.add(_targetKeyFor(item));
        }
      }
      for (final key in originalKeys) {
        overlay = overlay.delete(targetKey: key, scope: 'all');
      }
      _commitOverlay(overlay);
      return;
    }
    if (session.id.startsWith('user-')) {
      _commitOverlay(_overlay.removeAddedWeek(session.id, targetLogicWeek));
      return;
    }
    final targetKey = _targetKeyFor(session);
    _commitOverlay(
      _overlay.delete(
        targetKey: targetKey,
        scope: 'week',
        week: targetLogicWeek,
      ),
    );
  }

  /// 编辑时的冲突校验：先排除正在编辑的课程，再交给纯函数 [findConflicts]。
  Future<List<CourseConflict>> _validateDraft(
    CourseSession draft,
    CourseSession? editing, {
    String scope = 'all',
    int? sourceWeek,
  }) async {
    final base = <CourseSession>[];
    for (final item in _data.sessions) {
      if (editing != null && item.id == editing.id) {
        // 官方课程「仅本周」：保留除源周外的其余周，避免把源周自己当冲突。
        if (scope == 'week' &&
            sourceWeek != null &&
            !editing.id.startsWith('user-')) {
          final remaining = item.weeks.where((w) => w != sourceWeek).toSet();
          if (remaining.isNotEmpty) {
            base.add(item.copyWith(weeks: remaining));
          }
        }
        continue;
      }
      base.add(item);
    }
    return findConflicts(
      sessions: base,
      exams: _data.exams,
      candidate: draft,
      totalWeeks: _data.weekLimit,
      termStartDate: _data.termStartDate,
    );
  }

  Future<void> _saveNote(CourseSession session, String text) async {
    final trimmed = text.trim();
    final nameKey = courseNameKey(session);
    final next = Map<String, String>.from(_courseNotes);
    next.remove(session.id); // 清掉旧的按 id 键
    if (trimmed.isEmpty) {
      next.remove(nameKey);
    } else {
      next[nameKey] = trimmed;
    }
    if (mounted) setState(() => _courseNotes = next);
    await const CourseNoteStore().save(next);
  }

  /// 把旧的「按课程 id」备注键迁移为「按课程名」键（同一门课共享备注）。
  Future<void> _migrateNoteKeys() async {
    if (_courseNotes.isEmpty) return;
    final next = Map<String, String>.from(_courseNotes);
    var changed = false;
    for (final session in _data.sessions) {
      final id = session.id;
      if (!next.containsKey(id)) continue;
      final value = next.remove(id)!;
      final nameKey = courseNameKey(session);
      changed = true;
      if ((next[nameKey] ?? '').trim().isEmpty) next[nameKey] = value;
    }
    if (!changed) return;
    if (mounted) setState(() => _courseNotes = next);
    await const CourseNoteStore().save(next);
  }

  TimetableSchedule get _schedule {
    final start = ref.read(appSettingsProvider).weekStart;
    final cached = _cachedSchedule;
    if (cached != null &&
        identical(cached.data, _data) &&
        cached.weekStartSetting == start) {
      return cached;
    }
    return _cachedSchedule = TimetableSchedule(_data, weekStartSetting: start);
  }

  /// 显示页中包含今天的页周（周一显示页时周日归属上一页）。
  int get _todayDisplayWeek => _schedule.displayWeekFor(DateTime.now());

  /// 「下一节」：当前周里今天还没开始、或本周后续、或下周第一节课。
  (CourseSession, String)? get _nextSession => _schedule.nextSession();

  List<CourseSession> get _weekSessions => _schedule.weekSessions(_week);

  List<ExamEntry> get _allExams => _schedule.allExams;

  List<CourseSession> get _daySessions => _weekStart == null
      ? _data.forDay(_selectedDay, _week)
      : _schedule.sessionsOnDate(_selectedDate);

  List<ExamEntry> get _dayExams => _schedule.examsOnDate(_selectedDate);

  DateTime? get _weekStart => _schedule.weekStartFor(_week);

  void _changeWeek(int value) {
    final next = value.clamp(1, _data.weekLimit);
    if (next == _week) return;
    setState(() {
      _direction = next > _week ? 1 : -1;
      _week = next;
      _selectedDate = _resolveSelectedDateInPage(next, _selectedDay);
    });
    _persistView();
  }

  /// 回到今天：周视图回到当前逻辑周；日视图切回今天这一天。
  void _goToday() {
    final now = DateTime.now();
    final todayWeek = _schedule.displayWeekFor(now);
    setState(() {
      if (todayWeek != _week) {
        _direction = todayWeek > _week ? 1 : -1;
        _week = todayWeek;
      }
      _selectedDay = now.weekday.clamp(1, 7);
      _selectedDate = now;
    });
    _persistView();
  }

  void _onWeekDrag(DragEndDetails details) {
    // 阻尼加大：阈值从 ±400 提到 ±900（px/s），需要明显、快速的一次滑动才翻周。
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -900) {
      _changeWeek(_week + 1);
    } else if (velocity > 900) {
      _changeWeek(_week - 1);
    }
  }

  /// 日视图水平滑动：按显示顺序前后移动一天；到当前页末尾/开头时跨到下一页
  /// 第一天 / 上一页最后一天（与顶部 7 个连续日期标签严格一致）。
  void _onDayDrag(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() <= 400) return;
    final pageStart = _schedule.weekStartFor(_week);
    if (pageStart == null) return;
    final startDay = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
    );
    var index = startDay.difference(pageStart).inDays + (velocity < 0 ? 1 : -1);
    setState(() {
      if (index >= 7 && _week < _data.weekLimit) {
        _week += 1;
        _selectedDate = _resolveSelectedDateInPage(
          _week,
          _orderedDaysFor(ref.read(appSettingsProvider).weekStart).first,
        );
        _selectedDay = _selectedDate.weekday;
      } else if (index < 0 && _week > 1) {
        _week -= 1;
        final prevStart = _schedule.weekStartFor(_week) ?? pageStart;
        _selectedDate = prevStart.add(const Duration(days: 6));
        _selectedDay = _selectedDate.weekday;
      } else if (index >= 0 && index < 7) {
        _selectedDate = pageStart.add(Duration(days: index));
        _selectedDay = _selectedDate.weekday;
      }
    });
    _persistView();
  }

  Future<void> _returnToCurrentTerm() async {
    if (_viewingTermCode == null) return;
    _viewingTermCode = null;
    _overlay = await _overrideStoreFor(_primaryData).read();
    if (!_active) return;
    _officialData = _primaryData;
    _data = applyOverlay(_officialData, _overlay);
    ref.read(timetableAccountProvider.notifier).state = _scope;
    ref.read(timetableDataProvider.notifier).state = _officialData;
    ref.read(timetableOverlayProvider.notifier).state = _overlay;
    final now = DateTime.now();
    setState(() {
      _week = TimetableSchedule(
        _officialData,
        weekStartSetting: ref.read(appSettingsProvider).weekStart,
      ).displayWeekFor(now);
      _selectedDay = now.weekday.clamp(1, 7);
      _selectedDate = _resolveSelectedDateInPage(_week, _selectedDay);
    });
    _persistView();
  }

  Future<void> _switchToTerm(AcademicTerm target) async {
    final primaryCode = _primaryData.effectiveTermCode;
    final isPrimary =
        target.code == primaryCode ||
        (target.isCurrent && primaryCode.isEmpty);
    if (isPrimary) {
      await _returnToCurrentTerm();
      return;
    }
    if (_viewingTermCode == target.code) return;

    var loaded = await const TimetableStore().readTerm(
      target.code,
      account: widget.account,
    );
    if (loaded == null) {
      if (!mounted) return;
      loaded = await Navigator.of(context).push<TimetableData>(
        MaterialPageRoute(
          builder: (_) => YjsTimetablePage(
            termCode: target.code,
            termName: target.name,
          ),
        ),
      );
      if (loaded == null || !mounted) return;
      await const TimetableStore().saveTerm(loaded, account: widget.account);
    }
    if (!_active) return;
    _viewingTermCode = target.code;
    _mergeKnownTerms(loaded);
    _overlay = await _overrideStoreFor(loaded).read();
    if (!_active) return;
    _officialData = loaded;
    _data = applyOverlay(loaded, _overlay);
    setState(() {
      _week = 1;
      _selectedDay = 1;
      _selectedDate = _resolveSelectedDateInPage(1, 1);
    });
  }

  Future<void> _openTermPicker() async {
    if (_knownTerms.length <= 1) return;
    final activeCode = _viewingTermCode ?? _primaryData.effectiveTermCode;
    AcademicTerm? picked;
    if (!AppColors.isDesktop) {
      picked = await showModalBottomSheet<AcademicTerm>(
        context: context,
        useRootNavigator: true,
        backgroundColor: AppColors.canvas,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetContext) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '切换学期',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final term in _knownTerms)
                        ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  term.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.ink,
                                    fontSize: 14,
                                    fontWeight: term.code == activeCode
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (term.isCurrent) ...[
                                const SizedBox(width: 8),
                                _termBadge('当前学期', AppColors.campusBlue),
                              ],
                            ],
                          ),
                          trailing: term.code == activeCode
                              ? Icon(
                                  Icons.check_rounded,
                                  color: AppColors.campusBlue,
                                  size: 20,
                                )
                              : null,
                          onTap: () => Navigator.of(sheetContext).pop(term),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      picked = await showDialog<AcademicTerm>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: const Text('切换学期'),
          content: SizedBox(
            width: 340,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final term in _knownTerms)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(
                            term.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 13.5,
                              fontWeight: term.code == activeCode
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        if (term.isCurrent) ...[
                          const SizedBox(width: 8),
                          _termBadge('当前学期', AppColors.campusBlue),
                        ],
                      ],
                    ),
                    trailing: term.code == activeCode
                        ? Icon(
                            Icons.check_rounded,
                            color: AppColors.campusBlue,
                            size: 18,
                          )
                        : null,
                    onTap: () => Navigator.of(dialogContext).pop(term),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    if (picked != null && mounted) {
      await _switchToTerm(picked);
    }
  }

  Widget _termBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildTermSelector({required double fontSize, int maxLines = 1}) {
    final label = _data.termName.trim().isEmpty
        ? '研究生课程表'
        : _data.termName.trim();
    final canSwitch = _knownTerms.length > 1;
    final inVacation =
        _viewingTermCode == null &&
        _officialData.termStartDate != null &&
        !_schedule.isDateInTerm(DateTime.now());

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        InkWell(
          onTap: canSwitch ? _openTermPicker : null,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.muted,
                      fontSize: fontSize,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (canSwitch) ...[
                  const SizedBox(width: 2),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: fontSize + 4,
                    color: AppColors.muted,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_viewingTermCode != null) ...[
          _termBadge('其他学期', AppColors.muted),
          GestureDetector(
            onTap: _returnToCurrentTerm,
            child: Text(
              '返回当前',
              style: TextStyle(
                color: AppColors.campusBlue,
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ] else if (inVacation)
          _termBadge('假期中', AppColors.campusBlue),
      ],
    );
  }

  Future<void> _syncTimetable() async {
    final result = await Navigator.of(context).push<TimetableData>(
      MaterialPageRoute(
        builder: (_) => YjsTimetablePage(
          termCode: _viewingTermCode,
          termName: _viewingTermCode != null ? _data.termName : null,
        ),
      ),
    );
    if (result == null || !mounted) return;
    // 手动同步仅在同一学期下沿用已有考试，避免换学期后旧考试串台。
    var imported = result;
    if (imported.exams.isEmpty &&
        _officialData.exams.isNotEmpty &&
        imported.isSameTerm(_officialData)) {
      imported = imported
          .copyWith(
            termStartDate: imported.termStartDate ?? _officialData.termStartDate,
            exams: _officialData.exams,
          )
          .withExamWeeksCovered();
    }
    if (_viewingTermCode == null) {
      await const TimetableStore().save(imported, account: widget.account);
    } else {
      await const TimetableStore().saveTerm(imported, account: widget.account);
      if (!_active) return;
      _mergeKnownTerms(imported);
      _overlay = await _overrideStoreFor(imported).read();
      if (!_active) return;
      _officialData = imported;
      _data = applyOverlay(imported, _overlay);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeCampus = ref.watch(activeCampusScheduleProvider);
    PeriodTimes.setActiveCampus(activeCampus);
    final days = _orderedDaysFor(ref.watch(appSettingsProvider).weekStart);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (widget.mobile) return _buildMobile(context, days);
        final viewportHeight =
            constraints.maxHeight.isFinite && constraints.maxHeight > 0
            ? constraints.maxHeight
            : 800.0;
        final slotHeight = _slotHeightFor(viewportHeight);
        return ScrollConfiguration(
          // The Material desktop default scrollbar is a thick grey bar that
          // fights the hairline system. Disable it and paint our own 4px rail.
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ScrollbarTheme(
            data: ScrollbarThemeData(
              thumbColor: WidgetStateProperty.resolveWith<Color?>((states) {
                final active =
                    states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.dragged);
                return (active ? AppColors.muted : AppColors.faint).withValues(
                  alpha: active ? 0.55 : 0.32,
                );
              }),
              trackColor: const WidgetStatePropertyAll(Colors.transparent),
            ),
            child: Scrollbar(
              controller: _scrollController,
              thickness: 4,
              radius: const Radius.circular(2),
              interactive: true,
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: EdgeInsets.fromLTRB(
                  widget.compact ? 20 : 36,
                  widget.compact ? 8 : (showWindowsTitleBar ? 8 : 20),
                  widget.compact ? 20 : 36,
                  widget.compact ? 24 : 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(context),
                    SizedBox(height: widget.compact ? 18 : 12),
                    _buildSummary(),
                    SizedBox(height: widget.compact ? 16 : 12),
                    if (_weekView)
                      _buildWeekView(slotHeight, days: days)
                    else
                      _buildDayAgenda(days: days),
                    if (!widget.compact && _weekView) ...[
                      const SizedBox(height: 8),
                      _ExamScheduleSection(
                        exams: _allExams,
                        onOpenExam: _openExam,
                      ),
                    ],
                    SizedBox(height: widget.compact ? 18 : 12),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 手机端满屏布局：头部固定（仅学期+同步、周切换/今天/视图切换一行），
  /// 周视图独占剩余高度并精确换算节高，让 7 天 × 12 节一次性完整显示。
  Widget _buildMobile(BuildContext context, List<int> days) {
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: _buildHeader(context),
    );
    final Widget content = !_weekView
        ? KeyedSubtree(
            key: const ValueKey<bool>(false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragEnd: _onDayDrag,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 16),
                child: _buildDayAgenda(days: days),
              ),
            ),
          )
        : KeyedSubtree(
            key: const ValueKey<bool>(true),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: LayoutBuilder(
                builder: (context, gridConstraints) {
                  final slotHeight = _mobileSlotHeight(
                    gridConstraints.maxHeight,
                  );
                  if (slotHeight < 24) {
                    return SingleChildScrollView(
                      child: _buildWeekView(
                        24.0,
                        fitWidth: true,
                        gutterWidth: 34,
                        dense: true,
                        days: days,
                      ),
                    );
                  }
                  return _buildWeekView(
                    slotHeight,
                    fitWidth: true,
                    gutterWidth: 34,
                    dense: true,
                    days: days,
                  );
                },
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        const SizedBox(height: 8),
        Expanded(
          child: M3FadeThroughSwitcher(
            alignment: Alignment.topCenter,
            child: content,
          ),
        ),
      ],
    );
  }

  /// 手机端周视图节高：把 12 节精确铺满可用高度（含表头与两条休息带），
  /// 不取整、不设上限 —— 否则剩余像素会在第 12 节下堆成一条空白行。
  /// 减去的 2.0 是网格外框上下各 1px 的边框（BoxDecoration.border 会作为
  /// 内边距吃掉子节点 2px，算漏就会触发 2px 溢出）。
  double _mobileSlotHeight(double gridViewportHeight) {
    return (gridViewportHeight - _headerHeight - 2 * _breakGap - 2.0) /
        PeriodTimes.periodsPerDay;
  }

  Widget _buildEmptyTimetable() {
    final viewingOther = _viewingTermCode != null;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.calendar_month_outlined, size: 40, color: AppColors.faint),
          const SizedBox(height: 12),
          Text(
            viewingOther ? '${_data.termName} 暂无排课记录' : '暂无课表数据',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            viewingOther ? '可切换回当前学期，或点右上角「同步」刷新' : '正在同步，或点右上角「同步」获取你的课表',
            style: TextStyle(color: AppColors.faint, fontSize: 11),
          ),
          if (viewingOther) ...[
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: _returnToCurrentTerm,
              child: const Text('返回当前学期'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWeekView(
    double slotHeight, {
    bool fitWidth = false,
    double gutterWidth = _timeGutterWidth,
    bool dense = false,
    required List<int> days,
  }) {
    if (_data.sessions.isEmpty) return _buildEmptyTimetable();
    final pager = _WeekPager(
      week: _week,
      direction: _direction,
      pageBuilder: (week) => _WeekGrid(
        weekStart: _schedule.weekStartFor(week),
        sessionsForDate: _schedule.sessionsOnDate,
        sessionsForDay: (day) => _data.forDay(day, week),
        examsForDate: _schedule.examsOnDate,
        onWeekDrag: _onWeekDrag,
        slotHeight: slotHeight,
        gutterWidth: gutterWidth,
        dense: dense,
        days: days,
        onOpenCourse: (session, date) => _openCourse(session, cellDate: date),
        onOpenExam: _openExam,
        notedCourseIds: _courseNotes.keys.toSet(),
        onCellLongPress: _openNewCourse,
        onCellSecondaryTap: _openNewCourse,
        onEditCourse: (session, date) => _editCourse(session, cellDate: date),
        selectedDay: _selectedCellDay,
        selectedPeriod: _selectedCellPeriod,
      ),
    );
    if (!widget.compact || fitWidth) return pager;
    // 窄窗口也保留完整的周视图；宽度不够时允许横向滚动，
    // 而不是直接退化成单日列表。
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < 620 ? 620.0 : constraints.maxWidth;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: width, child: pager),
        );
      },
    );
  }

  Widget _buildDayAgenda({required List<int> days}) {
    if (_data.sessions.isEmpty) return _buildEmptyTimetable();
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: double.infinity,
        child: _DayAgenda(
          weekStart: _weekStart,
          selectedDate: _selectedDate,
          selectedDay: _selectedDay,
          sessions: _daySessions,
          exams: _dayExams,
          days: days,
          onOpenCourse: (session, date) => _openCourse(session, cellDate: date),
          onOpenExam: _openExam,
          onEditCourse: (session, date) => _editCourse(session, cellDate: date),
          notedCourseIds: _courseNotes.keys.toSet(),
          onDayChanged: (day) {
            setState(() => _selectedDay = day);
            _persistView();
          },
          onDateChanged: (date) {
            setState(() {
              _selectedDate = date;
              _selectedDay = date.weekday;
            });
            _persistView();
          },
        ),
      ),
    );
  }

  /// Fit all 12 periods into the default 1280x800 window: the grid itself
  /// gets whatever vertical budget is left after the page chrome, bounded so
  /// the cards stay legible and never become taller than the old design.
  double _slotHeightFor(double viewportHeight) {
    if (widget.compact) return _maxSlotHeight;
    // 330 是标题/摘要/间距、底部状态栏与考试安排标题的实测占用，
    // 让默认窗口里既能放下 12 节，也能完整看到下方考试列表的开头。
    const chrome = 330.0;
    final raw =
        (viewportHeight - chrome - _headerHeight - 2 * _breakGap) /
        PeriodTimes.periodsPerDay;
    return raw.clamp(_minSlotHeight, _maxSlotHeight).floorToDouble();
  }

  Widget _buildHeader(BuildContext context) {
    if (widget.compact) return _buildCompactHeader(context);

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '我的课表',
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontSize: 24, height: 1.2, letterSpacing: -0.3),
        ),
        const SizedBox(height: 5),
        _buildTermSelector(fontSize: 11, maxLines: 2),
      ],
    );

    final controls = Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _WeekStepper(
          week: _week,
          totalWeeks: _data.weekLimit,
          onChanged: _changeWeek,
        ),
        OutlinedButton.icon(
          onPressed: _goToday,
          icon: Icon(Icons.today_outlined, size: 15),
          label: Text('今天'),
          style: OutlinedButton.styleFrom(
            backgroundColor: AppColors.surface,
            foregroundColor: AppColors.ink,
            side: BorderSide.none,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            minimumSize: const Size(0, 36),
            textStyle: TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
          ),
        ),
        _ViewToggle(
          weekView: _weekView,
          onChanged: (value) {
            setState(() => _weekView = value);
            ref.read(appSettingsProvider.notifier).setTimetableWeekView(value);
            _persistView();
          },
        ),
        FilledButton.icon(
          onPressed: _syncTimetable,
          icon: Icon(Icons.sync_rounded, size: 15),
          label: Text('同步课表'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            minimumSize: const Size(0, 36),
            textStyle: TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Flexible(flex: 2, child: title),
        const SizedBox(width: 12),
        Flexible(flex: 5, child: controls),
      ],
    );
  }

  /// 手机端头部：第一行「学期 + 文字「同步」按钮」（不显示「我的课表」），
  /// 第二行把周切换 / 今天 / 周-日视图切换压到同一行。
  Widget _buildCompactHeader(BuildContext context) {
    if (!AppColors.isDesktop) {
      final now = DateTime.now();
      final isTodayView = _weekView
          ? _week == _todayDisplayWeek
          : (_selectedDate.year == now.year &&
                _selectedDate.month == now.month &&
                _selectedDate.day == now.day);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '课表',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 26,
                        height: 1.15,
                        letterSpacing: -0.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_data.termName.trim().isNotEmpty ||
                        _knownTerms.length > 1) ...[
                      const SizedBox(height: 3),
                      _buildTermSelector(fontSize: 12),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _examEntryButton(),
              const SizedBox(width: 6),
              M3Pressable(
                child: Material(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _syncTimetable,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.sync_rounded,
                            size: 16,
                            color: AppColors.campusBlue,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '同步',
                            style: TextStyle(
                              color: AppColors.campusBlue,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _WeekStepper(
                week: _week,
                totalWeeks: _data.weekLimit,
                onChanged: _changeWeek,
                dense: true,
              ),
              const SizedBox(width: 8),
              Material(
                color: isTodayView ? AppColors.blueWash : AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _goToday,
                  child: SizedBox(
                    height: 36,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Center(
                        child: Text(
                          '今天',
                          style: TextStyle(
                            color: isTodayView
                                ? AppColors.campusBlue
                                : AppColors.ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const Spacer(),
              _ViewToggle(
                weekView: _weekView,
                onChanged: (value) {
                  setState(() => _weekView = value);
                  ref
                      .read(appSettingsProvider.notifier)
                      .setTimetableWeekView(value);
                  _persistView();
                },
                dense: true,
              ),
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _buildTermSelector(fontSize: 11),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _syncTimetable,
              icon: const Icon(Icons.sync_rounded, size: 14),
              label: const Text('同步'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.campusBlue,
                side: BorderSide(color: AppColors.line),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _WeekStepper(
              week: _week,
              totalWeeks: _data.weekLimit,
              onChanged: _changeWeek,
              dense: true,
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              onPressed: _goToday,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.ink,
                side: BorderSide(color: AppColors.line),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                textStyle: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('今天'),
            ),
            const Spacer(),
            _ViewToggle(
              weekView: _weekView,
              onChanged: (value) {
                setState(() => _weekView = value);
                ref
                    .read(appSettingsProvider.notifier)
                    .setTimetableWeekView(value);
                _persistView();
              },
              dense: true,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSummary() {
    final sessions = _weekSessions;
    final periods = sessions.fold<int>(0, (sum, item) => sum + item.span);
    final next = _nextSession;
    // 同一门课一周可能排多次（如周一、周五各一节），摘要按课程名去重。
    final courseCount = sessions.map((s) => s.name).toSet().length;
    final inVacation =
        _viewingTermCode == null &&
        _officialData.termStartDate != null &&
        !_schedule.isDateInTerm(DateTime.now());
    final items = [
      ('$courseCount', '门课程'),
      ('$periods', '节课时'),
      (
        next == null
            ? (inVacation ? '假期中' : '没有课')
            : '${next.$2}${_weekdays[next.$1.day - 1]} '
                  '${PeriodTimes.startLabel(next.$1.startPeriod)}',
        '下一节',
      ),
    ];

    // 单条摘要带替代三张同质卡片：数字是内容，卡片不是。
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i != 0)
              Container(
                width: 1,
                height: 24,
                margin: const EdgeInsets.symmetric(horizontal: 14),
                color: AppColors.line,
              ),
            Expanded(
              child: Text.rich(
                // 数值与“门/节”使用同一字号，避免“门”落到更小的字号
                // 而显得像另一个字形（5 门课程要读得自然）。
                TextSpan(
                  children: [
                    TextSpan(
                      text: items[i].$1,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    TextSpan(
                      // 中文数量短语不加空格：5门课程、14节课时。
                      // 第三项是「周五 08:30 下一节」，保留一个空格断句。
                      text: i == 2 ? ' ${items[i].$2}' : items[i].$2,
                      style: TextStyle(
                        color: AppColors.muted,
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
