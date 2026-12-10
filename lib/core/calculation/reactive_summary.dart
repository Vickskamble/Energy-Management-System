import '../../domain/entities/energy_log_entity.dart';

/// Daily rkVAh difference for one reading: current register − previous
/// register of the same meter.
class ReactiveDailyDelta {
  const ReactiveDailyDelta({
    required this.lag,
    required this.lead,
    this.spanDays = 1,
    this.leadPerDayAvg,
    this.lagPerDayAvg,
  });

  final double lag;
  final double lead;

  /// Calendar days between this reading and the previous one.
  final int spanDays;

  /// Trailing average of ΔLead per day up to and including this reading.
  final double? leadPerDayAvg;

  /// Trailing average of ΔLag per day up to and including this reading.
  final double? lagPerDayAvg;

  double get lagPerDay => spanDays <= 0 ? lag : lag / spanDays;
  double get leadPerDay => spanDays <= 0 ? lead : lead / spanDays;

  /// A cumulative register cannot move backwards, and a jump larger than
  /// 500 raw units in one interval is always an entry error (e.g. the
  /// 2026-08-02 Lead = 69,167 typo).
  bool get isDataIssue =>
      lag < -0.005 ||
      lead < -0.005 ||
      lag.abs() > ReactiveSummary.dataIssueAbsDelta ||
      lead.abs() > ReactiveSummary.dataIssueAbsDelta;

  bool get isOverCompensating {
    if (isDataIssue) return false;
    final avg = leadPerDayAvg;
    if (avg == null) return false;
    return avg >= ReactiveSummary.leadAlertPerDay &&
        avg > (lagPerDayAvg ?? 0);
  }
}

/// How the reactive registers were behaving at the latest reading.
enum ReactiveCompensationState {
  /// Not enough readings to judge.
  unknown,

  /// Lag rising, Lead flat — normal inductive load.
  healthy,

  /// Lead starting to creep up, not yet a full alert.
  watch,

  /// Lead rising faster than Lag — capacitors over-compensating.
  overCompensated,
}

/// One-line diagnosis shared by Reports, Analysis, Reading History and the PDF.
class ReactiveCompensationAssessment {
  const ReactiveCompensationAssessment({
    required this.state,
    required this.critical,
    required this.title,
    required this.detail,
    required this.action,
  });

  final ReactiveCompensationState state;
  final bool critical;
  final String title;
  final String detail;
  final String action;

  bool get isAlert =>
      state == ReactiveCompensationState.overCompensated;

  bool get isHealthy => state == ReactiveCompensationState.healthy;

  bool get isWatch => state == ReactiveCompensationState.watch;
}

/// Single source of truth for the over-compensation alert.
///
/// Thresholds come from the Aug–Dec 2026 register history of this meter:
/// * Normal inductive load: Lead is flat (median 0.2, p90 < 1.6 u/day).
/// * Abnormal (from 30-Oct-2026): Lead rises 11–19 u/day while Lag slows to
///   4–10 u/day and Lead stays above Lag.
ReactiveCompensationAssessment assessReactiveCompensation({
  required double? leadPerDayAvg,
  required double? lagPerDayAvg,
  required int validIntervals,
  int leadStreak = 0,
}) {
  if (validIntervals < 3 || leadPerDayAvg == null) {
    return const ReactiveCompensationAssessment(
      state: ReactiveCompensationState.unknown,
      critical: false,
      title: 'Reactive trend needs more readings',
      detail:
          'At least three readings are needed to detect over-compensation '
          'reliably.',
      action: 'Record the next meter readings.',
    );
  }

  final lead = leadPerDayAvg;
  final lag = lagPerDayAvg ?? 0;
  final critical =
      lead >= ReactiveSummary.leadCriticalPerDay ||
      leadStreak >= ReactiveSummary.alertStreak + 2;
  final leadText = '+${lead.toStringAsFixed(1)} u/day';
  final lagText = '+${lag.toStringAsFixed(1)} u/day';

  if ((lead >= ReactiveSummary.leadAlertPerDay && lead > lag) ||
      leadStreak >= ReactiveSummary.alertStreak) {
    return ReactiveCompensationAssessment(
      state: ReactiveCompensationState.overCompensated,
      critical: critical,
      title:
          critical ? 'Over-compensation — critical' : 'Over-compensation detected',
      detail:
          'Lead register is rising $leadText while Lag is $lagText. '
          'Capacitors are supplying more reactive power than the load needs.',
      action:
          'Check the APFC panel / capacitor contactor and switch off the '
          'stuck step.',
    );
  }

  if (lead >= ReactiveSummary.leadNormalPerDay) {
    return ReactiveCompensationAssessment(
      state: ReactiveCompensationState.watch,
      critical: false,
      title: 'Lead register slightly rising',
      detail:
          'Lead is moving $leadText (Lag $lagText). Not critical yet, but a '
          'capacitor step may be staying on.',
      action: 'Keep an eye on the next 2–3 readings.',
    );
  }

  return ReactiveCompensationAssessment(
    state: ReactiveCompensationState.healthy,
    critical: false,
    title: 'Reactive trend normal',
    detail:
        'Lead is flat at $leadText; Lag is rising $lagText — normal inductive '
        'load.',
    action: 'No action needed.',
  );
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
    this.leadPerDayAvg,
    this.lagPerDayAvg,
    this.validIntervals = 0,
    this.leadStreak = 0,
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

  /// Trailing (last 7 intervals) average ΔLead per day.
  final double? leadPerDayAvg;

  /// Trailing (last 7 intervals) average ΔLag per day.
  final double? lagPerDayAvg;

  /// Number of intervals with a usable Lead rate.
  final int validIntervals;

  /// Consecutive recent intervals where Lead was above the alert threshold
  /// and above Lag (used to alert within 3 days of a capacitor sticking on).
  final int leadStreak;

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

  ReactiveCompensationAssessment get compensation => assessReactiveCompensation(
        leadPerDayAvg: leadPerDayAvg,
        lagPerDayAvg: lagPerDayAvg,
        validIntervals: validIntervals,
        leadStreak: leadStreak,
      );
}

/// Aggregated rkVAh Lead/Lag view used by Reports, Analysis and Reading
/// History so every page shows the same numbers for the same filter.
class ReactiveSummary {
  const ReactiveSummary({required this.meters});

  final List<ReactiveMeterSummary> meters;

  // ── Alert thresholds (raw register units per calendar day) ────────
  /// Lead below this is a flat, healthy register.
  static const double leadNormalPerDay = 2.0;

  /// Lead at/above this, and above Lag, is over-compensation.
  static const double leadAlertPerDay = 5.0;

  /// Sustained Lead at/above this is critical.
  static const double leadCriticalPerDay = 10.0;

  /// Consecutive over-compensating intervals that force an alert.
  static const int alertStreak = 3;

  /// Trailing window (intervals) used for the average rate.
  static const int rateWindow = 7;

  /// Any single-interval register jump above this is treated as bad data.
  static const double dataIssueAbsDelta = 500.0;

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

  /// Trailing average ΔLead per day, summed across meters.
  double? get leadPerDayAvg {
    if (!meters.any((m) => m.leadPerDayAvg != null)) return null;
    return meters.fold<double>(0, (sum, m) => sum + (m.leadPerDayAvg ?? 0));
  }

  /// Trailing average ΔLag per day, summed across meters.
  double? get lagPerDayAvg {
    if (!meters.any((m) => m.lagPerDayAvg != null)) return null;
    return meters.fold<double>(0, (sum, m) => sum + (m.lagPerDayAvg ?? 0));
  }

  int get validIntervals =>
      meters.fold<int>(0, (sum, m) => sum + m.validIntervals);

  int get leadStreak =>
      meters.fold<int>(0, (best, m) => m.leadStreak > best ? m.leadStreak : best);

  /// Register movement across the whole filtered period.
  double get periodLag => closingLag - openingLag;
  double get periodLead => closingLead - openingLead;

  /// Shared over-compensation assessment for the whole filter.
  ReactiveCompensationAssessment get compensation => assessReactiveCompensation(
        leadPerDayAvg: leadPerDayAvg,
        lagPerDayAvg: lagPerDayAvg,
        validIntervals: validIntervals,
        leadStreak: leadStreak,
      );

  bool get hasAlert => compensation.isAlert;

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
      final rates = _ReactiveRateSeries();
      for (var i = 1; i < sorted.length; i++) {
        rates.add(sorted[i - 1], sorted[i]);
      }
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
        leadPerDayAvg: rates.leadAvg,
        lagPerDayAvg: rates.lagAvg,
        validIntervals: rates.validIntervals,
        leadStreak: rates.leadStreak,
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
  /// entry (nothing to compare against). [ReactiveDailyDelta.leadPerDayAvg]
  /// and [ReactiveDailyDelta.lagPerDayAvg] carry the trailing rate so a row
  /// can be highlighted with the same rule as the summary banner.
  static Map<String, ReactiveDailyDelta> dailyDeltasByLogId(
    Iterable<EnergyLogEntity> logs,
  ) {
    final deltas = <String, ReactiveDailyDelta>{};
    for (final entry in _groupByMeter(logs).entries) {
      final sorted = List<EnergyLogEntity>.from(entry.value)
        ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
      final rates = _ReactiveRateSeries();
      for (var i = 1; i < sorted.length; i++) {
        final previous = sorted[i - 1];
        final current = sorted[i];
        final previousHasRegister =
            previous.rkvarhLag > 0 || previous.rkvarhLead > 0;
        final currentHasRegister =
            current.rkvarhLag > 0 || current.rkvarhLead > 0;
        if (!previousHasRegister || !currentHasRegister) continue;
        rates.add(previous, current);
        deltas[current.id] = ReactiveDailyDelta(
          lag: current.rkvarhLag - previous.rkvarhLag,
          lead: current.rkvarhLead - previous.rkvarhLead,
          spanDays: current.loggedAt
              .difference(previous.loggedAt)
              .inDays
              .clamp(1, 31),
          leadPerDayAvg: rates.leadAvg,
          lagPerDayAvg: rates.lagAvg,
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

/// Rolling per-day rates for one meter, with bad readings excluded so a typo
/// cannot corrupt the alert.
class _ReactiveRateSeries {
  final List<double> _lead = [];
  final List<double> _lag = [];
  int validIntervals = 0;
  int leadStreak = 0;

  void add(EnergyLogEntity previous, EnergyLogEntity current) {
    final previousHasRegister =
        previous.rkvarhLag > 0 || previous.rkvarhLead > 0;
    final currentHasRegister =
        current.rkvarhLag > 0 || current.rkvarhLead > 0;
    if (!previousHasRegister || !currentHasRegister) {
      leadStreak = 0;
      return;
    }

    final span = current.loggedAt
        .difference(previous.loggedAt)
        .inDays
        .clamp(1, 31);
    final dLead = current.rkvarhLead - previous.rkvarhLead;
    final dLag = current.rkvarhLag - previous.rkvarhLag;

    final leadBad =
        dLead < -0.005 || dLead.abs() > ReactiveSummary.dataIssueAbsDelta;
    final lagBad =
        dLag < -0.005 || dLag.abs() > ReactiveSummary.dataIssueAbsDelta;

    if (!leadBad) {
      final leadRate = dLead / span;
      final lagRate = lagBad ? 0.0 : dLag / span;
      _lead.add(leadRate);
      validIntervals++;
      if (lagBad ||
          leadRate < ReactiveSummary.leadAlertPerDay ||
          leadRate <= lagRate) {
        leadStreak = 0;
      } else {
        leadStreak++;
      }
    } else {
      leadStreak = 0;
    }
    if (!lagBad) _lag.add(dLag / span);
  }

  double? get leadAvg => _avgTail(_lead);
  double? get lagAvg => _avgTail(_lag);

  double? _avgTail(List<double> values) {
    if (values.isEmpty) return null;
    final tail = values.length > ReactiveSummary.rateWindow
        ? values.sublist(values.length - ReactiveSummary.rateWindow)
        : values;
    return tail.reduce((a, b) => a + b) / tail.length;
  }
}
