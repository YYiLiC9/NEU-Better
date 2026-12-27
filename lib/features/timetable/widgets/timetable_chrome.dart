part of '../timetable_page.dart';

class _WeekStepper extends StatelessWidget {
  const _WeekStepper({
    required this.week,
    required this.totalWeeks,
    required this.onChanged,
    this.dense = false,
  });

  final int week;
  final int totalWeeks;
  final ValueChanged<int> onChanged;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: dense ? 36 : 36,
      padding: EdgeInsets.symmetric(horizontal: dense ? 2 : 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: week <= 1 ? null : () => onChanged(week - 1),
            icon: Icon(
              Icons.chevron_left_rounded,
              size: dense ? 18 : 18,
            ),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: dense ? 26 : 28,
              height: 28,
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: dense ? 46 : 58),
            child: AnimatedSwitcher(
              duration: AppMotion.short4,
              switchInCurve: AppMotion.emphasizedDecelerate,
              switchOutCurve: AppMotion.emphasizedAccelerate,
              transitionBuilder: (child, animation) =>
                  FadeTransition(opacity: animation, child: child),
              child: Text(
                '第 $week 周',
                key: ValueKey<int>(week),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: dense ? 11 : 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: week >= totalWeeks ? null : () => onChanged(week + 1),
            icon: Icon(
              Icons.chevron_right_rounded,
              size: dense ? 18 : 18,
            ),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: dense ? 26 : 28,
              height: 28,
            ),
          ),
        ],
      ),
    );
  }
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({
    required this.weekView,
    required this.onChanged,
    this.dense = false,
  });

  final bool weekView;
  final ValueChanged<bool> onChanged;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return M3SegmentedPill<bool>(
      options: const [(true, '周视图'), (false, '日视图')],
      value: weekView,
      onChanged: onChanged,
      height: 36,
      compact: dense,
      animate: false,
    );
  }
}

/// One page of the week pager: the outgoing and incoming weeks are laid out
/// at full width and translated together, with a `ClipRect` + per-page
/// `RepaintBoundary` making absolutely sure no residue from the previous
/// week can paint outside the grid.
class _WeekPager extends StatefulWidget {
  const _WeekPager({
    required this.week,
    required this.direction,
    required this.pageBuilder,
  });

  final int week;
  final int direction;
  final Widget Function(int week) pageBuilder;

  @override
  State<_WeekPager> createState() => _WeekPagerState();
}

class _WeekPagerState extends State<_WeekPager>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.medium2,
  );
  late int _previousWeek = widget.week;
  late int _previousDirection = widget.direction;
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted && _animating) {
        setState(() => _animating = false);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _WeekPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.week != widget.week) {
      _previousWeek = oldWidget.week;
      _previousDirection = widget.direction;
      _animating = true;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Build both pages exactly once per week change; only the transform is
    // recomputed on each animation tick, so the grids never rebuild per frame.
    final incomingPage = RepaintBoundary(
      key: ValueKey('week-${widget.week}'),
      child: widget.pageBuilder(widget.week),
    );
    final outgoingPage = _animating
        ? RepaintBoundary(
            key: ValueKey('week-$_previousWeek'),
            child: widget.pageBuilder(_previousWeek),
          )
        : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return ClipRect(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              if (!_animating || outgoingPage == null) return incomingPage;
              final t = AppMotion.emphasizedDecelerate.transform(
                _controller.value,
              );
              final outgoingShift = -_previousDirection * width * t;
              final incomingShift = _previousDirection > 0
                  ? width * (1 - t)
                  : -width * (1 - t);
              return Stack(
                alignment: Alignment.topLeft,
                clipBehavior: Clip.none,
                children: [
                  Transform.translate(
                    offset: Offset(outgoingShift, 0),
                    child: Opacity(
                      opacity: (1.0 - 0.45 * t).clamp(0.0, 1.0),
                      child: SizedBox(
                        width: width,
                        child: IgnorePointer(child: outgoingPage),
                      ),
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(incomingShift, 0),
                    child: SizedBox(width: width, child: incomingPage),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
