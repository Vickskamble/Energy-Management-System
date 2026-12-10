import '../../domain/entities/energy_log_entity.dart';

/// Daily rkVAh difference for one reading: current register − previous
/// register of the same meter.
class ReactiveDailyDelta {
  const ReactiveDailyDelta({required this.lag, required this.lead});

  final double lag;
  final double lead;
}

/// One meter's closing rkVAh register pair for a filtered period, plus the
/// immediately previous reading so the latest daily difference can be shown.
///
/// The meter keeps two separate cumulative registers — [rkvarhLag] and
/// [rkvarhLead]. Differences are always calculated separately per register
/// (current reading − previous reading), never Lag − Lead.
class ReactiveMeterSummary {
  const ReactiveMeterSummary({
    required this.meterName,
    required this.openingAt,
    required this.closingAt,
    required this.openingLag,
    required this.openingLead,
    required this.closingLag,
    required this.closingLead,
    this.previousAt,
    this.previousLag,
    this.previousLead,
  });

  final String meterName;
  final DateTime openingAt;
  final DateTime closingAt;
  final double openingLag;
  final double openingLead;
  final double closingLag;
  final double closingLead;

  /// The reading immediately before [closingAt] (null when only one reading).
  final DateTime? previousAt;
  final double? previousLag;
  final double? previousLead;

  /// True when the meter actually reported a reactive register.
  bool get hasData => closingLag > 0 || closingLead > 0;

  /// Latest daily difference: closing register − previous register.
  double? get lagDelta =>
      previousLag == null ? null : closingLag - previousLag!;
  double? get leadDelta =>
      previousLead == null ? null : closingLead - previousLead!;

  /// Register movement across the whole filtered period.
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

  /// Latest daily difference summed across meters (null when no meter has a
  /// previous reading).
  double? get lagDelta {
    if (!meters.any((m) => m.lagDelta != null)) return null;
    return meters.fold<double>(0, (sum, m) => sum + (m.lagDelta ?? 0));
  }

  double? get leadDelta {
    if (!meters.any((m) => m.leadDelta != null)) return null;
    return meters.fold<double>(0, (sum, m) => sum + (m.leadDelta ?? 0));
  }

  /// Register movement across the whole filtered period.
  double get periodLag => closingLag - openingLag;
  double get periodLead => closingLead - openingLead;

  /// Builds the summary from any log list. Meters that never reported a
  /// reactive register are ignored so legacy rows do not pollute the totals.
  factory ReactiveSummary.fromLogs(Iterable<EnergyLogEntity> logs) {
    final grouped = _groupByMeter(logs);
    final meters = <ReactiveMeterSummary>[];

    for (final entry in grouped.entries) {
      final sorted = List<EnergyLogEntity>.from(entry.value)
        ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
      final first = sorted.first;
      final last = sorted.last;
      final previous = sorted.length > 1 ? sorted[sorted.length - 2] : null;
      final summary = ReactiveMeterSummary(
        meterName: entry.key,
        openingAt: first.loggedAt,
        closingAt: last.loggedAt,
        openingLag: first.rkvarhLag,
        openingLead: first.rkvarhLead,
        closingLag: last.rkvarhLag,
        closingLead: last.rkvarhLead,
        previousAt: previous?.loggedAt,
        previousLag: previous?.rkvarhLag,
        previousLead: previous?.rkvarhLead,
      );
      if (summary.hasData) meters.add(summary);
    }

    meters.sort((a, b) => a.meterName.compareTo(b.meterName));
    return ReactiveSummary(meters: meters);
  }

  /// Per-reading daily difference keyed by log id.
  ///
  /// Each entry is `current register − previous register` for that meter,
  /// with Lag and Lead kept separate. The first reading of a meter has no
  /// entry (nothing to compare against).
  static Map<String, ReactiveDailyDelta> dailyDeltasByLogId(
    Iterable<EnergyLogEntity> logs,
  ) {
    final deltas = <String, ReactiveDailyDelta>{};
    for (final entry in _groupByMeter(logs).entries) {
      final sorted = List<EnergyLogEntity>.from(entry.value)
        ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
      for (var i = 1; i < sorted.length; i++) {
        final previous = sorted[i - 1];
        final current = sorted[i];
        final previousHasRegister =
            previous.rkvarhLag > 0 || previous.rkvarhLead > 0;
        final currentHasRegister =
            current.rkvarhLag > 0 || current.rkvarhLead > 0;
        if (!previousHasRegister || !currentHasRegister) continue;
        deltas[current.id] = ReactiveDailyDelta(
          lag: current.rkvarhLag - previous.rkvarhLag,
          lead: current.rkvarhLead - previous.rkvarhLead,
        );
      }
    }
    return deltas;
  }

  static Map<String, List<EnergyLogEntity>> _groupByMeter(
    Iterable<EnergyLogEntity> logs,
  ) {
    final grouped = <String, List<EnergyLogEntity>>{};
    for (final log in logs) {
      if (log.rkvarhLag <= 0 && log.rkvarhLead <= 0) continue;
      grouped.putIfAbsent(log.meterName, () => <EnergyLogEntity>[]).add(log);
    }
    return grouped;
  }
}
