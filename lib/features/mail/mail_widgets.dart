import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import 'mail_format.dart';

const String kAppBranchLabel = String.fromEnvironment('APP_BRANCH_LABEL');

class MailSenderAvatar extends StatelessWidget {
  const MailSenderAvatar({
    super.key,
    required this.sender,
    this.size = 38,
    this.highlight = false,
  });

  final String sender;
  final double size;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final bg = highlight
        ? AppColors.campusBlue.withValues(alpha: 0.16)
        : AppColors.surfaceAlt;
    final fg = highlight ? AppColors.campusBlueDeep : AppColors.muted;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.34),
      ),
      alignment: Alignment.center,
      child: Text(
        mailSenderAvatarLabel(sender),
        maxLines: 1,
        style: TextStyle(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class MailBranchBadge extends StatelessWidget {
  const MailBranchBadge({super.key});

  @override
  Widget build(BuildContext context) {
    if (kAppBranchLabel.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: ShapeDecoration(
        color: AppColors.blueWash,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.alt_route_rounded,
            size: 12,
            color: AppColors.campusBlueDeep,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              kAppBranchLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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
  }
}
