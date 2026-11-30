part of '../home_page.dart';

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/app_icon.png',
          width: 34,
          height: 34,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
        const SizedBox(width: 10),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'NEU Better',
                  maxLines: 1,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'NORTHEASTERN UNIVERSITY',
                  maxLines: 1,
                  style: TextStyle(
                    color: AppColors.faint,
                    fontSize: 9,
                    letterSpacing: 0.7,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    this.active = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return _SidebarItemFrame(
      active: active,
      onTap: onTap,
      icon: Icon(icon),
      label: label,
    );
  }
}

class _PluginNavItem extends StatelessWidget {
  const _PluginNavItem({
    required this.label,
    required this.icon,
    this.badge,
    this.active = false,
    this.showDragHandle = false,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final String? badge;
  final bool active;
  final bool showDragHandle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return _SidebarItemFrame(
      active: active,
      onTap: onTap,
      icon: badge != null
          ? SizedBox(
              width: 19,
              height: 19,
              child: Center(
                child: Builder(
                  builder: (context) => Text(
                    badge!,
                    style: TextStyle(
                      color: IconTheme.of(context).color,
                      fontSize: 15,
                      height: 1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            )
          : Icon(icon),
      label: label,
      trailing: SizedBox(
        width: 16,
        height: 16,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          opacity: showDragHandle ? 1 : 0,
          child: const Icon(Icons.drag_indicator, size: 16),
        ),
      ),
    );
  }
}

class _SidebarItemFrame extends StatefulWidget {
  const _SidebarItemFrame({
    required this.active,
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
  });

  final bool active;
  final Widget icon;
  final String label;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  State<_SidebarItemFrame> createState() => _SidebarItemFrameState();
}

class _SidebarItemFrameState extends State<_SidebarItemFrame> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final foreground = active
        ? Colors.white
        : (_hover ? AppColors.campusBlue : AppColors.muted);
    return Semantics(
      button: true,
      selected: active,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          child: Material(
            color: active ? AppColors.campusBlue : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(9),
              splashColor: Colors.transparent,
              hoverColor: Colors.transparent,
              focusColor: Colors.transparent,
              highlightColor: Colors.transparent,
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: Row(
                  children: [
                    IconTheme(
                      data: IconThemeData(size: 19, color: foreground),
                      child: widget.icon,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active
                              ? Colors.white
                              : (_hover
                                    ? AppColors.campusBlue
                                    : AppColors.muted),
                          fontSize: 12,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (widget.trailing != null) ...[
                      const SizedBox(width: 4),
                      IconTheme(
                        data: IconThemeData(
                          color: active ? Colors.white70 : AppColors.faint,
                        ),
                        child: widget.trailing!,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarCaption extends StatelessWidget {
  const _SidebarCaption(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(25, 6, 25, 6),
      child: Text(
        label,
        style: TextStyle(
          color: AppColors.faint,
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.4,
        ),
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.session,
    required this.onLogout,
    required this.onSettings,
  });

  final AuthSession session;
  final VoidCallback onLogout;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final label = session.accountLabel.trim();
    final initial = label.isEmpty ? 'N' : label.characters.first;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.lineSoft),
      ),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.blueWash,
                child: Text(
                  initial,
                  style: TextStyle(
                    color: AppColors.campusBlue,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label.isEmpty ? '已连接学校账号' : label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '研究生 · 已登录',
                      style: TextStyle(color: AppColors.muted, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Tooltip(
                message: '设置',
                child: InkWell(
                  onTap: onSettings,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Icon(
                      Icons.settings_outlined,
                      size: 18,
                      color: AppColors.muted,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 30,
            child: TextButton(
              onPressed: onLogout,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.muted,
                padding: EdgeInsets.zero,
                textStyle: TextStyle(fontSize: 11.5),
              ),
              child: Text('退出登录'),
            ),
          ),
        ],
      ),
    );
  }
}
