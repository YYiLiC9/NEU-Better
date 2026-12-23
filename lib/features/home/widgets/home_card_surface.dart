import 'package:flutter/material.dart';

import '../../../app/widgets/m3_surfaces.dart';

/// 首页卡片的统一交互面：Material Design 3 SurfaceCard。
class HomeCardSurface extends StatelessWidget {
  const HomeCardSurface({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  static const double _radius = 16;

  @override
  Widget build(BuildContext context) {
    return M3SurfaceCard(radius: _radius, onTap: onTap, child: child);
  }
}
