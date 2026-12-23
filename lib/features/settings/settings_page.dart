import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_motion.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/shared_axis_switcher.dart';
import '../../core/settings/app_settings.dart';
import '../../core/update/update_service.dart';
import '../../core/update/update_flow.dart';
import '../timetable/course_override_store.dart';
import '../notifications/notification_settings_page.dart';
import '../timetable/timetable_models.dart';
import '../timetable/timetable_overlay.dart';
import '../timetable/timetable_store.dart';
import 'widgets/theme_palette_section.dart';

part 'widgets/settings_widgets.dart';

/// 手机端内嵌设置页：作为底部导航「设置」的常驻主界面。
///
/// 使用顶部「大类标签」切换同类设置：外观 / 课表 / 通知 / 通用。
class MobileSettingsPage extends ConsumerStatefulWidget {
  const MobileSettingsPage({super.key, required this.onLogout});

  final VoidCallback onLogout;

  @override
  ConsumerState<MobileSettingsPage> createState() => _MobileSettingsPageState();
}

class _MobileSettingsPageState extends ConsumerState<MobileSettingsPage> {
  int _category = 0;
  bool _forward = true;

  static const _tabs = <(IconData, String)>[
    (Icons.palette_outlined, '外观'),
    (Icons.calendar_today_outlined, '课表'),
    (Icons.notifications_active_outlined, '通知'),
    (Icons.settings_outlined, '通用'),
  ];

  void _selectCategory(int index) {
    if (index == _category) return;
    setState(() {
      _forward = index >= _category;
      _category = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.read(appSettingsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
          child: Row(
            children: [
              Text(
                '设置',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            itemCount: _tabs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) => _MobileSettingsTab(
              icon: _tabs[index].$1,
              label: _tabs[index].$2,
              selected: _category == index,
              onTap: () => _selectCategory(index),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: SharedAxisSwitcher(
            forward: _forward,
            child: ListView(
              key: ValueKey<int>(_category),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: _buildPane(settings, controller),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildPane(
    AppSettingsController settings,
    AppSettingsController controller,
  ) {
    switch (_category) {
      case 0:
        return [
          _SettingsGroupCard(
            title: '主题',
            icon: Icons.palette_outlined,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: _ThemeModeSelector(
                value: settings.themePreference,
                onChanged: controller.setThemePreference,
              ),
            ),
          ),
          const SizedBox(height: 16),
          ThemePaletteSection(controller: controller),
        ];
      case 1:
        return [
          _SettingsGroupCard(
            title: '每周起始日',
            icon: Icons.calendar_today_outlined,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: _WeekStartSelector(
                value: settings.weekStart,
                onChanged: controller.setWeekStart,
              ),
            ),
          ),
          const SizedBox(height: 20),
          const _CourseOverlaySection(),
        ];
      case 2:
        return [
          _SettingsGroupCard(
            title: '系统通知',
            icon: Icons.notifications_active_outlined,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: const NotificationSettingsContent(),
            ),
          ),
        ];
      default:
        return [
          _SettingsGroupCard(
            title: '更新',
            icon: Icons.system_update_alt_rounded,
            child: Column(
              children: [
                _SwitchRow(
                  icon: Icons.autorenew_rounded,
                  title: '自动检查更新（来源 GitHub）',
                  value: settings.autoUpdate,
                  onChanged: controller.setAutoUpdate,
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: AppColors.muted,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '当前版本 v${UpdateService.currentVersion}',
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => checkForUpdates(context, manual: true),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('检查更新'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.campusBlue,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const _Footnote(),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              onPressed: widget.onLogout,
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: const Text('退出登录'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                side: BorderSide(
                  color: Theme.of(
                    context,
                  ).colorScheme.error.withValues(alpha: 0.45),
                ),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ];
    }
  }
}

class _MobileSettingsTab extends StatelessWidget {
  const _MobileSettingsTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(
        color: selected ? Colors.transparent : scheme.outlineVariant,
      ),
    );
    return M3Pressable(
      child: AnimatedContainer(
        duration: AppMotion.short4,
        curve: AppMotion.emphasized,
        decoration: ShapeDecoration(
          color: selected
              ? scheme.secondaryContainer
              : scheme.surfaceContainerLow,
          shape: shape,
        ),
        child: Material(
          color: Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: shape,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 17,
                    color: selected
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: selected
                          ? scheme.onSecondaryContainer
                          : scheme.onSurfaceVariant,
                      fontSize: 13,
                      fontWeight: selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
