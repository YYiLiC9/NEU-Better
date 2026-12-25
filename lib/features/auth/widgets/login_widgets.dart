part of '../login_page.dart';

class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0B4F9C), Color(0xFF082E5C)],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              right: -170,
              top: 120,
              child: _Ring(size: 380, opacity: 0.16),
            ),
            Positioned(
              right: -100,
              top: 180,
              child: _Ring(size: 260, opacity: 0.11),
            ),
            Positioned(
              left: -30,
              bottom: -80,
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Colors.white.withValues(alpha: 0.08),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final inset = (constraints.maxWidth * 0.12).clamp(38.0, 76.0);
                final mottoSize = (constraints.maxWidth * 0.10).clamp(
                  40.0,
                  54.0,
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SingleChildScrollView(
                          padding: EdgeInsets.symmetric(
                            horizontal: inset,
                            vertical: 24,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const _BrandLockup(),
                              const SizedBox(height: 44),
                              const Text(
                                'NORTHEASTERN UNIVERSITY',
                                style: TextStyle(
                                  color: Color(0xBFFFFFFF),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 2.0,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                '自强不息\n知行合一',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: mottoSize,
                                  height: 1.24,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                ),
                              ),
                              const SizedBox(height: 18),
                              const Text(
                                '一个为东北大学学生做的\n开源校园客户端。',
                                style: TextStyle(
                                  color: Color(0xCCFFFFFF),
                                  fontSize: 15,
                                  height: 1.65,
                                ),
                              ),
                              const SizedBox(height: 24),
                              const Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _BrandFeature(
                                    icon: Icons.calendar_month_outlined,
                                    label: '课表',
                                  ),
                                  _BrandFeature(
                                    icon: Icons.bolt_outlined,
                                    label: '寝室用电',
                                  ),
                                  _BrandFeature(
                                    icon: Icons.mail_outline_rounded,
                                    label: '校园邮件',
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
                      child: const Text(
                        '非官方 · 开源 · AGPL-3.0',
                        style: TextStyle(
                          color: Color(0x80FFFFFF),
                          fontSize: 9,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _BrandLockup extends StatelessWidget {
  const _BrandLockup({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tile = compact ? 30.0 : 42.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: tile,
          height: tile,
          padding: EdgeInsets.all(compact ? 5 : 7),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(compact ? 9 : 12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: Image.asset(
            'assets/app_icon.png',
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          ),
        ),
        SizedBox(width: compact ? 8 : 11),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'NEU Better Pro',
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 12 : 14,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.1,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'CAMPUS CLIENT',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.58),
                fontSize: compact ? 7 : 8,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.5,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _BrandFeature extends StatelessWidget {
  const _BrandFeature({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white.withValues(alpha: 0.72)),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.80),
              fontSize: 9.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// MIUIX / Xiaomi Account 风格移动端顶部品牌区：无装饰背景，纯净留白。
class _MiuixLoginHeader extends StatelessWidget {
  const _MiuixLoginHeader();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 60,
          height: 60,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            boxShadow: AppColors.isDark
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x0D000000),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
          ),
          child: Image.asset(
            'assets/app_icon.png',
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'NEU Better',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '东北大学校园统一身份认证',
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '自强不息　知行合一',
          style: TextStyle(
            color: AppColors.faint,
            fontSize: 12,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

class _MobileHero extends StatelessWidget {
  const _MobileHero({required this.showMotto, this.topInset = 0});

  final bool showMotto;
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final isM3 = !AppColors.isDesktop;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: double.infinity,
      width: double.infinity,
      decoration: isM3
          ? BoxDecoration(color: scheme.primary)
          : const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF0B4F9C), Color(0xFF082E5C)],
              ),
            ),
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          if (isM3)
            Positioned(
              left: -60,
              top: -50,
              child: Container(
                width: 210,
                height: 210,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
          const Positioned(
            right: -120,
            top: 4,
            child: _Ring(size: 210, opacity: 0.16),
          ),
          const Positioned(
            right: -60,
            top: 44,
            child: _Ring(size: 140, opacity: 0.1),
          ),
          if (showMotto)
            Align(
              alignment: const Alignment(-1, -0.32),
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, topInset, 20, 0),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _BrandLockup(compact: true),
                    SizedBox(height: 14),
                    Text(
                      'NORTHEASTERN UNIVERSITY',
                      style: TextStyle(
                        color: Color(0xB3FFFFFF),
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.4,
                      ),
                    ),
                    SizedBox(height: 9),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '自强不息　知行合一',
                        maxLines: 1,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        color: AppColors.muted,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, color: AppColors.danger, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: AppColors.danger,
                fontSize: 11,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.size, required this.opacity});

  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: opacity)),
      ),
    );
  }
}
