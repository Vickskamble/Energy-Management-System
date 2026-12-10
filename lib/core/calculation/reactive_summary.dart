import '../../domain/entities/energy_log_entity.dart';

/// One meter's opening/closing rkVAh (reactive) register pair for a
/// filtered period.
///
/// The meter keeps two separate cumulative registers — [rkvarhLag] and
/// [rkvarhLead]. Their difference is the net reactive energy accumulated
/// at the meter: negative means leading (capacitive), positive means
/// lagging (inductive).
class ReactiveMeterSummary {
  const ReactiveMeterSummary({
    required this.meterName,
    required this.openingAt,
    required this.closingAt,
    required this.openingLag,
    required this.openingLead,
    required this.closingLag,
    required this.closingLead,
  });

  final String meterName;
  final DateTime openingAt;
  final DateTime closingAt;
  final double openingLag;
  final double openingLead;
  final double closingLag;
  final double closingLead;

  /// True when the meter actually reported a reactive register.
  bool get hasData => closingLag > 0 || closingLead > 0;

  /// Net cumulative reactive register: Lag − Lead.
  double get cumulativeDifference => closingLag - closingLead;

  /// Register movement across the filtered period.
  double get periodLag => closingLag - openingLag;
  double get periodLead => closingLead - openingLead;
}

/// Aggregated rkVAh Lead/Lag view used by Reports, Analysis and Reading
/// History so every page shows the same numbers for the same filter.
class ReactiveSummary {
  const ReactiveSummary({required this.meters});

  final List<ReactiveMeterSummary> meters;

  bool get hasData => meters.isNotEmpty;

  double get openingLag =>
      meters.fold<double>(0, (sum, m) => sum + m.openingLag);
  double get openingLead =>
      meters.fold<double>(0, (sum, m) => sum + m.openingLead);
  double get closingLag =>
      meters.fold<double>(0, (sum, m) => sum + m.closingLag);
  double get closingLead =>
      meters.fold<double>(0, (sum, m) => sum + m.closingLead);

  /// Net cumulative reactive energy: Lag − Lead.
  double get cumulativeDifference => closingLag - closingLead;

  /// Register movement across the filtered period.
  double get periodLag => closingLag - openingLag;
  double get periodLead => closingLead - openingLead;

  bool get isLeading => cumulativeDifference < -0.005;
  bool get isLagging => cumulativeDifference > 0.005;

  String get statusLabel {
    if (isLeading) return 'Leading (net)';
    if (isLagging) return 'Lagging (net)';
    return 'Balanced';
  }

  /// Builds the summary from any log list. Meters that never reported a
  /// reactive register are ignored so legacy rows do not pollute the totals.
  factory ReactiveSummary.fromLogs(Iterable<EnergyLogEntity> logs) {
    final grouped = <String, List<EnergyLogEntity>>{};
    for (final log in logs) {
      if (log.rkvarhLag <= 0 && log.rkvarhLead <= 0) continue;
      grouped.putIfAbsent(log.meterName, () => <EnergyLogEntity>[]).add(log);
    }

    final meters = <ReactiveMeterSummary>[];
    for (final entry in grouped.entries) {
      final sorted = List<EnergyLogEntity>.from(entry.value)
        ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
      final first = sorted.first;
      final last = sorted.last;
      final summary = ReactiveMeterSummary(
        meterName: entry.key,
        openingAt: first.loggedAt,
        closingAt: last.loggedAt,
        openingLag: first.rkvarhLag,
        openingLead: first.rkvarhLead,
        closingLag: last.rkvarhLag,
        closingLead: last.rkvarhLead,
      );
      if (summary.hasData) meters.add(summary);
    }

    meters.sort((a, b) => a.meterName.compareTo(b.meterName));
    return ReactiveSummary(meters: meters);
  }
}
