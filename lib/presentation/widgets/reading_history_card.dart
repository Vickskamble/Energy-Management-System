import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/calculation/reactive_summary.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/entities/energy_log_entity.dart';

/// One reading as a self-contained card, used by Reading History on narrow
/// (mobile) screens where the 15-column table would clip its text.
///
/// Every field the desktop table shows is rendered as a label + value pair.
/// There are no fixed heights and no ellipsis, and values wrap, so long meter
/// names and large numbers stay fully readable at any screen width or text
/// scale.
class ReadingHistoryCard extends StatelessWidget {
  const ReadingHistoryCard({
    super.key,
    required this.log,
    this.delta,
    this.onTap,
    this.onDelete,
  });

  final EnergyLogEntity log;
  final ReactiveDailyDelta? delta;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dim = AppColors.dim(context);
    final mf = log.multiplyingFactor;

    final issue = delta?.isDataIssue ?? false;
    final alert = delta?.isOverCompensating ?? false;
    final edge = issue
        ? AppColors.danger
        : alert
        ? AppColors.warning
        : null;

    final pf = log.powerFactor > 0
        ? log.powerFactor
        : (log.kvah > 0 ? (log.kwh / log.kvah).clamp(0.0, 1.0) : 0.0);

    final hasSolar = log.generationKwh != null || log.exportKwh != null;
    final hasTurbine = log.turbineKwh != null || log.turbineExportKwh != null;
    final typeLabel = hasSolar && hasTurbine
        ? 'Solar + Turbine'
        : hasSolar
        ? 'Solar'
        : hasTurbine
        ? 'Turbine'
        : 'Grid';

    final fields = <_CardField>[
      _CardField('kWh', (log.kwh * mf).toStringAsFixed(2)),
      _CardField('kVAh', (log.kvah * mf).toStringAsFixed(2)),
      _CardField('rkVAh Lag', log.rkvarhLag.toStringAsFixed(2)),
      _CardField('rkVAh Lead', log.rkvarhLead.toStringAsFixed(2)),
      _CardField(
        'Δ rkVAh Lag',
        _signed(delta?.lag),
        color: _deltaColor(
          delta?.lag,
          AppColors.warning,
          issue: issue,
          alert: alert,
        ),
      ),
      _CardField(
        'Δ rkVAh Lead',
        _signed(delta?.lead),
        color: _deltaColor(
          delta?.lead,
          AppColors.kpiPower,
          issue: issue,
          alert: alert,
        ),
      ),
      _CardField('PF', pf.toStringAsFixed(3)),
      _CardField('MD', (log.mdRecorded * mf).toStringAsFixed(2)),
      _CardField('Cur kWh', log.currentKwh?.toStringAsFixed(1) ?? '-'),
      _CardField('Cur kVAh', log.currentKvah?.toStringAsFixed(1) ?? '-'),
      _CardField('MF', '${_trimNumber(mf)}x'),
      _CardField('Bill (Rs)', log.estimatedBill.toStringAsFixed(2)),
      if (hasSolar) ...[
        _CardField(
          'Solar gen kWh',
          log.generationKwh?.toStringAsFixed(2) ?? '-',
        ),
        _CardField(
          'Solar export kWh',
          log.exportKwh?.toStringAsFixed(2) ?? '-',
        ),
      ],
      if (hasTurbine) ...[
        _CardField(
          'Turbine gen kWh',
          log.turbineKwh?.toStringAsFixed(2) ?? '-',
        ),
        _CardField(
          'Turbine export kWh',
          log.turbineExportKwh?.toStringAsFixed(2) ?? '-',
        ),
      ],
    ];

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
              border: Border.all(color: _borderColor(isDark)),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
                  child: _cardBody(context, dim, fields, typeLabel, issue, alert),
                ),
              ),
            ),
          ),
          if (edge != null)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 3,
              child: ColoredBox(color: edge),
            ),
        ],
      ),
    );
  }

  Widget _cardBody(
    BuildContext context,
    Color dim,
    List<_CardField> fields,
    String typeLabel,
    bool issue,
    bool alert,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    DateFormat('dd-MM-yyyy · HH:mm').format(log.loggedAt),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  // Meter name wraps instead of being cut off.
                  Text(
                    log.meterName,
                    style: TextStyle(fontSize: 12, color: dim),
                  ),
                  const SizedBox(height: 4),
                  _typePill(typeLabel),
                ],
              ),
            ),
            if (onDelete != null)
              IconButton(
                icon: const Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: AppColors.danger,
                ),
                tooltip: 'Delete',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: onDelete,
              ),
          ],
        ),
        if (issue || alert) ...[
          const SizedBox(height: 6),
          Text(
            issue
                ? 'Data issue — register moved backwards or jumped '
                      'abnormally'
                : 'Over-compensation — Lead rising '
                      '${(delta?.leadPerDayAvg ?? 0).toStringAsFixed(1)} '
                      'u/day (7-reading avg)',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: issue ? AppColors.danger : AppColors.warning,
            ),
          ),
        ],
        if ((delta?.spanDays ?? 1) > 1) ...[
          const SizedBox(height: 4),
          Text(
            'Δ is over ${delta!.spanDays} days (avg '
            '${delta!.leadPerDay.toStringAsFixed(1)} Lead / '
            '${delta!.lagPerDay.toStringAsFixed(1)} Lag per day)',
            style: TextStyle(fontSize: 11, color: dim),
          ),
        ],
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final spacing = 10.0;
            final width = (constraints.maxWidth - spacing) / 2;
            return Wrap(
              spacing: spacing,
              runSpacing: 8,
              children: [
                for (final field in fields)
                  SizedBox(
                    width: width > 0 ? width : constraints.maxWidth,
                    child: field.build(dim),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  static Color _borderColor(bool isDark) =>
      isDark ? AppColors.borderDark : AppColors.borderLight;

  static Widget _typePill(String typeLabel) {
    final Color fg;
    switch (typeLabel) {
      case 'Solar':
        fg = AppColors.success;
      case 'Turbine':
        fg = const Color(0xFF0EA5E9);
      case 'Solar + Turbine':
        fg = AppColors.warning;
      default:
        fg = AppColors.primary;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        typeLabel,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }

  static String _signed(double? value) => value == null
      ? '—'
      : '${value > 0 ? '+' : ''}${value.toStringAsFixed(2)}';

  static Color _deltaColor(
    double? value,
    Color positiveColor, {
    required bool issue,
    required bool alert,
  }) {
    if (issue || alert) return AppColors.danger;
    if (value == null) return AppColors.textSecondary;
    return value < -0.005 ? AppColors.danger : positiveColor;
  }

  static String _trimNumber(double value) {
    final text = value.toStringAsFixed(2);
    return text.endsWith('.00') ? text.substring(0, text.length - 3) : text;
  }
}

class _CardField {
  const _CardField(this.label, this.value, {this.color});

  final String label;
  final String value;
  final Color? color;

  Widget build(Color dim) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 10.5, height: 1.2, color: dim)),
        const SizedBox(height: 1),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
