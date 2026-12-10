import 'package:flutter/material.dart';

import '../calculation/reactive_summary.dart';
import '../theme/app_colors.dart';

/// Shared over-compensation banner used by Reports, Analysis and Reading
/// History so the warning looks identical on mobile and desktop.
class ReactiveAlertBanner extends StatelessWidget {
  const ReactiveAlertBanner({
    super.key,
    required this.assessment,
    this.compact = false,
  });

  final ReactiveCompensationAssessment assessment;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!assessment.isAlert) return const SizedBox.shrink();

    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = assessment.critical ? AppColors.danger : AppColors.warning;
    final textColor = AppColors.statusText(base, dark);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: compact ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: base.withValues(alpha: dark ? 0.16 : 0.08),
        border: Border.all(color: base.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            assessment.critical
                ? Icons.warning_rounded
                : Icons.warning_amber_rounded,
            size: compact ? 18 : 20,
            color: textColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  assessment.title,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w800,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  assessment.detail,
                  style: TextStyle(
                    fontSize: compact ? 10.5 : 11,
                    color: dark
                        ? AppColors.textOnDark
                        : AppColors.textPrimary,
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Action: ${assessment.action}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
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

/// Small pill for per-meter rows and table status.
class ReactiveStatusChip extends StatelessWidget {
  const ReactiveStatusChip({super.key, required this.assessment});

  final ReactiveCompensationAssessment assessment;

  @override
  Widget build(BuildContext context) {
    if (!assessment.isAlert && !assessment.isWatch) {
      return const SizedBox.shrink();
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = assessment.isAlert
        ? (assessment.critical ? AppColors.danger : AppColors.warning)
        : AppColors.info;
    final textColor = AppColors.statusText(base, dark);
    final label = assessment.isAlert ? 'OVER-COMP' : 'WATCH';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: base.withValues(alpha: dark ? 0.18 : 0.10),
        border: Border.all(color: base.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
          color: textColor,
        ),
      ),
    );
  }
}
