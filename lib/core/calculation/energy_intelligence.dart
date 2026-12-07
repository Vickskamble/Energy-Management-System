import '../../domain/entities/energy_log_entity.dart';
import 'bill_breakdown.dart';

/// One PF measurement for the trend chart / anomaly list.
class PfSample {
  final DateTime date;
  final double pf;
  const PfSample(this.date, this.pf);
}

/// Management-summary status traffic light.
enum SigStatus { green, yellow, red }

class IntelligenceFinding {
  final SigStatus status;
  final String text;
  const IntelligenceFinding(this.status, this.text);
}

class CostShareRow {
  final String label;
  final double amount;
  double percent;
  CostShareRow(this.label, this.amount, this.percent);
}

class OpportunityRow {
  final String area;
  final SigStatus status;
  final String statusLabel;
  final String potential;
  final String note;
  const OpportunityRow({
    required this.area,
    required this.status,
    required this.statusLabel,
    required this.potential,
    required this.note,
  });
}

class TopDay {
  final DateTime date;

  /// Consumption normalised per recorded day (MF-adjusted kWh). For a
  /// multi-day cumulative reading this is `rawKwh / spanDays`, so a 5-day
  /// lump cannot masquerade as the single highest day.
  final double kwh;

  /// Number of calendar days the reading actually covers (1 = single day).
  final int spanDays;

  /// Un-normalised (MF-adjusted) kWh of the reading.
  final double rawKwh;

  const TopDay(
    this.date,
    this.kwh, {
    this.spanDays = 1,
    this.rawKwh = 0,
  });

  bool get isMultiDay => spanDays > 1;
}

/// A daily rkVAh lead/lag drift observation (over-compensation detector).
class ReactiveDriftEvent {
  final DateTime date;

  /// Δ rkVAh Lead per calendar day (raw meter units).
  final double leadPerDay;

  /// Δ rkVAh Lag per calendar day (raw meter units).
  final double lagPerDay;
  final int spanDays;

  const ReactiveDriftEvent({
    required this.date,
    required this.leadPerDay,
    required this.lagPerDay,
    required this.spanDays,
  });
}

/// Single source of truth for every executive KPI and automated insight.
///
/// Everything an executive report needs is derived ONCE from the raw logs +
/// the billing breakdown, so the summary, trend, anomalies, cost analysis,
/// incentives, opportunities and the conclusion all agree with each other.
class EnergyIntelligence {
  final List<EnergyLogEntity> logs;
  final BillBreakdown b;

  /// Active energy (raw Σ kWh, without the meter factor) — the executive
  /// "consumption" figure.
  final double totalKwh;

  /// Billed units (Σ kVAh × meter factor) — what the bill is actually on.
  final double billedUnits;

  // ── Power Factor ────────────────────────────────────────────────
  final double avgPf;
  final double bestPf;
  final double worstPf;
  final List<PfSample> pfSeries;
  final List<PfSample> lowPfEvents;

  // ── Demand ──────────────────────────────────────────────────────
  final double measuredPeakMd;
  final double billingDemand;
  final double contractDemand;
  final double billingUtilPct;
  final double peakUtilPct;

  // ── Consumption events ──────────────────────────────────────────
  final List<TopDay> topDays;

  /// Every recorded day, normalised for multi-day gaps (chronological).
  final List<TopDay> daySeries;
  final int missingDayCount;

  // ── Reactive drift (over-compensation / stuck contactor) ────────
  final double leadDriftPerDay;
  final double lagDriftPerDay;
  final List<ReactiveDriftEvent> driftEvents;

  // ── PF penalty / loss (kVAh − kWh) ──────────────────────────────
  final double pfLossUnits;
  final double pfLossCost;

  // ── Cost ────────────────────────────────────────────────────────
  final List<CostShareRow> costShare;
  final double incentivesTotal;

  // ── Confidence ──────────────────────────────────────────────────
  final double confidenceScore;
  final int flaggedInvalid;

  // ── Outputs ─────────────────────────────────────────────────────
  final List<IntelligenceFinding> findings;
  final List<OpportunityRow> opportunities;

  /// Thresholds used across the engine (single source of truth).
  /// kVAh billing penalises every drop below unity, so the low-PF watch
  /// level is 0.985; the billing rebate/penalty bands stay at 0.95 / 0.90.
  static const double pfLowWarn = 0.985;
  static const double pfLowAlert = 0.90;

  /// Over-compensation trigger — Δ rkVAh Lead above this per calendar day
  /// (raw meter units) signals a stuck capacitor contactor.
  static const double leadDriftAlertPerDay = 5.0;

  EnergyIntelligence._({
    required this.logs,
    required this.b,
    required this.totalKwh,
    required this.billedUnits,
    required this.avgPf,
    required this.bestPf,
    required this.worstPf,
    required this.pfSeries,
    required this.lowPfEvents,
    required this.measuredPeakMd,
    required this.billingDemand,
    required this.contractDemand,
    required this.billingUtilPct,
    required this.peakUtilPct,
    required this.topDays,
    required this.daySeries,
    required this.missingDayCount,
    required this.leadDriftPerDay,
    required this.lagDriftPerDay,
    required this.driftEvents,
    required this.pfLossUnits,
    required this.pfLossCost,
    required this.costShare,
    required this.incentivesTotal,
    required this.confidenceScore,
    required this.flaggedInvalid,
    required this.findings,
    required this.opportunities,
  });

  factory EnergyIntelligence.from(List<EnergyLogEntity> logs, BillBreakdown b) {
    final totalKwh = logs.fold<double>(0, (s, l) => s + l.kwh);
    final totalKvah = logs.fold<double>(0, (s, l) => s + l.kvah);

    // Per-reading PF (EMS measured basis) — matches the audit's billing method.
    final measured = <PfSample>[];
    var flaggedInvalid = 0;
    for (final l in logs) {
      final pf = l.kvah > 0 ? (l.kwh / l.kvah).clamp(0.0, 1.0) : 0.0;
      measured.add(PfSample(l.loggedAt, pf));
      if (l.kwh > 0 && l.kvah > 0 && l.kwh > l.kvah) flaggedInvalid++;
    }
    measured.sort((a, x) => a.date.compareTo(x.date));

    var bestPf = 0.0, worstPf = 0.0;
    if (measured.isNotEmpty) {
      bestPf = measured.map((s) => s.pf).reduce((a, x) => x > a ? x : a);
      worstPf = measured.map((s) => s.pf).reduce((a, x) => (x < a ? x : a));
    }

    final lowPfEvents = measured
        .where((s) => s.pf > 0 && s.pf < EnergyIntelligence.pfLowWarn)
        .toList();

    // Aggregate PF — utility billing method (ΣkWh ÷ ΣkVAh).
    final avgPf = totalKvah > 0 ? (totalKwh / totalKvah).clamp(0.0, 1.0) : 0.0;

    // ── Demand ────────────────────────────────────────────────────
    final measuredPeakMd = logs.fold<double>(
      0,
      (peak, l) => l.mdRecorded * l.multiplyingFactor > peak
          ? l.mdRecorded * l.multiplyingFactor
          : peak,
    );
    final billingUtilPct = b.contractDemand > 0
        ? b.billingDemand / b.contractDemand * 100
        : 0.0;
    final peakUtilPct = b.contractDemand > 0
        ? measuredPeakMd / b.contractDemand * 100
        : 0.0;

    // ── Day series (multi-day readings normalised) ────────────────
    // A skipped reading day makes the next log a multi-day cumulative
    // entry. Normalise it to a per-day average so gap days (holidays,
    // weekends) don't own the "top energy day" charts.
    final byDay = <String, double>{};
    for (final l in logs) {
      final d = DateTime(l.loggedAt.year, l.loggedAt.month, l.loggedAt.day);
      final key = d.toIso8601String();
      byDay.update(
        key,
        (v) => v + l.kwh * l.multiplyingFactor,
        ifAbsent: () => l.kwh * l.multiplyingFactor,
      );
    }
    final chronological = byDay.keys.map(DateTime.parse).toList()
      ..sort((a, x) => a.compareTo(x));
    final daySeries = <TopDay>[];
    for (var idx = 0; idx < chronological.length; idx++) {
      final day = chronological[idx];
      final raw = byDay[day.toIso8601String()] ?? 0.0;
      final span = idx == 0
          ? 1
          : (day.difference(chronological[idx - 1]).inDays).clamp(1, 31);
      daySeries.add(TopDay(
        day,
        span > 1 ? raw / span : raw,
        spanDays: span,
        rawKwh: raw,
      ));
    }
    final topDays = [...daySeries]
      ..sort((a, x) => x.kwh.compareTo(a.kwh));
    final topDayList = topDays.take(5).toList();

    // Calendar gaps in the recorded window (only meaningful when a daily
    // reading model is present — at least 2 distinct days in the window).
    int missingDayCount = 0;
    if (byDay.length >= 2) {
      final range =
          chronological.last.difference(chronological.first).inDays;
      missingDayCount = range - (chronological.length - 1);
      if (missingDayCount < 0) missingDayCount = 0;
    }

    // ── Reactive drift — Δ rkVAh Lead/Lag per calendar day ────────
    // A stuck capacitor contactor shows up as rkVAh Lead climbing every
    // day even with no load change. Consecutive cumulative readings give
    // the raw daily drift; > 5 raw units/day raises an alert.
    final driftEvents = <ReactiveDriftEvent>[];
    final leadRates = <double>[];
    final lagRates = <double>[];
    final byDate = [...logs]
      ..sort((a, x) => a.loggedAt.compareTo(x.loggedAt));
    for (var idx = 1; idx < byDate.length; idx++) {
      final prev = byDate[idx - 1];
      final cur = byDate[idx];
      final span = cur.loggedAt
          .difference(prev.loggedAt)
          .inDays
          .clamp(1, 31);
      final dLead = cur.rkvarhLead - prev.rkvarhLead;
      final dLag = cur.rkvarhLag - prev.rkvarhLag;
      // Ignore meter resets/anomalies (negative deltas) and zero baselines.
      if (prev.rkvarhLead > 0 && dLead >= 0) {
        final rate = dLead / span;
        leadRates.add(rate);
        if (rate > EnergyIntelligence.leadDriftAlertPerDay) {
          driftEvents.add(ReactiveDriftEvent(
            date: cur.loggedAt,
            leadPerDay: rate,
            lagPerDay: prev.rkvarhLag > 0 && dLag >= 0 ? dLag / span : 0,
            spanDays: span,
          ));
        }
      }
      if (prev.rkvarhLag > 0 && dLag >= 0) {
        lagRates.add(dLag / span);
      }
    }
    double avgOf(List<double> v, {int last = 7}) {
      if (v.isEmpty) return 0;
      final tail = v.length > last ? v.sublist(v.length - last) : v;
      return tail.reduce((a, x) => a + x) / tail.length;
    }

    final leadDriftPerDay = avgOf(leadRates);
    final lagDriftPerDay = avgOf(lagRates);

    // ── PF penalty / loss (billed kVAh − billed kWh) ──────────────
    var billedKwh = 0.0;
    var billedKvah = 0.0;
    for (final l in logs) {
      billedKwh += l.kwh * l.multiplyingFactor;
      billedKvah += l.kvah * l.multiplyingFactor;
    }
    final pfLossUnits = (billedKvah - billedKwh).clamp(0.0, double.infinity);
    final lossRate = b.totalUnits > 0
        ? (b.energyCharges + b.facCharges + b.wheelingCharges) /
            b.totalUnits
        : 0.0;
    final pfLossCost = pfLossUnits * lossRate;

    // ── Cost share (gross charges before incentives/deductions) ───
    final costShare = <CostShareRow>[
      if (b.energyCharges != 0)
        CostShareRow('Energy Charges', b.energyCharges, 0),
      if (b.demandCharges != 0)
        CostShareRow('Demand Charges', b.demandCharges, 0),
      if (b.facCharges != 0) CostShareRow('FAC', b.facCharges, 0),
      if (b.wheelingCharges != 0)
        CostShareRow('Wheeling', b.wheelingCharges, 0),
      if (b.electricityDuty != 0)
        CostShareRow('Electricity Duty', b.electricityDuty, 0),
      if (b.taxes != 0) CostShareRow('Taxes', b.taxes, 0),
      if (b.todCharges != 0) CostShareRow('TOD', b.todCharges, 0),
      if (b.fixedCharge != 0) CostShareRow('Fixed Charge', b.fixedCharge, 0),
      if (b.arrearsDpc != 0) CostShareRow('Arrears/DPC', b.arrearsDpc, 0),
    ];
    final grossTotal = costShare.fold<double>(0, (s, c) => s + c.amount);
    for (final c in costShare) {
      c.percent = grossTotal > 0 ? c.amount / grossTotal * 100 : 0.0;
    }

    // ── Incentives earned (rebates that reduce the bill) ──────────
    final incentivesTotal =
        b.pfRebate +
        b.lfIncentive +
        b.icrRebate +
        b.ppdRebate +
        b.bulkRebate +
        b.regionSubsidy +
        b.rebateSection106 +
        b.goMSubsidyFixed +
        b.goMSubsidyTod;

    // ── Confidence score ──────────────────────────────────────────
    var score = 100.0;
    score -= flaggedInvalid * 10;
    score -= lowPfEvents.length * 2;
    score -= (missingDayCount * 1).clamp(0, 10);
    if (avgPf > 0 && avgPf < EnergyIntelligence.pfLowWarn) score -= 5;
    if (measuredPeakMd > b.contractDemand && b.contractDemand > 0) score -= 5;
    final confidenceScore = score.clamp(0.0, 100.0);

    // ── Management findings ───────────────────────────────────────
    final findings = <IntelligenceFinding>[];
    if (avgPf >= EnergyIntelligence.pfLowWarn) {
      findings.add(
        IntelligenceFinding(
          SigStatus.green,
          'PF performance generally healthy (${avgPf.toStringAsFixed(3)})',
        ),
      );
    } else {
      findings.add(
        IntelligenceFinding(
          SigStatus.yellow,
          'Intermittent low-PF events detected (worst ${worstPf.toStringAsFixed(3)})',
        ),
      );
    }
    if (billingUtilPct >= 85) {
      findings.add(
        IntelligenceFinding(
          SigStatus.red,
          'Demand utilization ${billingUtilPct.toStringAsFixed(0)}% - close to contract',
        ),
      );
    } else if (billingUtilPct >= 65) {
      findings.add(
        IntelligenceFinding(
          SigStatus.yellow,
          'Demand utilization ${billingUtilPct.toStringAsFixed(0)}%',
        ),
      );
    } else {
      findings.add(
        IntelligenceFinding(
          SigStatus.green,
          'Demand utilization ${billingUtilPct.toStringAsFixed(0)}% - headroom available',
        ),
      );
    }
    if (flaggedInvalid > 0) {
      findings.add(
        IntelligenceFinding(
          SigStatus.red,
          '$flaggedInvalid reading(s) with kWh > kVAh - requires validation',
        ),
      );
    } else if (missingDayCount > 0) {
      findings.add(
        IntelligenceFinding(
          SigStatus.yellow,
          '$missingDayCount calendar day(s) without a reading - gaps in consumption record',
        ),
      );
    } else {
      findings.add(
        IntelligenceFinding(
          SigStatus.green,
          'Consumption record consistent (no missing readings)',
        ),
      );
    }
    if (incentivesTotal > 0) {
      findings.add(
        IntelligenceFinding(
          SigStatus.green,
          'Prompt Payment Discount (PPD) & rebates credited: '
          'Rs. ${incentivesTotal.toStringAsFixed(0)}',
        ),
      );
    } else {
      findings.add(
        IntelligenceFinding(
          SigStatus.yellow,
          'No PPD / rebates applied this period',
        ),
      );
    }
    // PF loss = billed kVAh above the active kWh — the real cost of a PF
    // below unity under kVAh billing (shown separately from PPD).
    if (pfLossUnits > 0) {
      findings.add(
        IntelligenceFinding(
          pfLossCost > 0 ? SigStatus.yellow : SigStatus.green,
          'PF loss ${pfLossUnits.toStringAsFixed(1)} kVAh (kVAh − kWh)'
          '${pfLossCost > 0 ? ' ≈ Rs. ${pfLossCost.toStringAsFixed(0)}' : ''}',
        ),
      );
    }
    if (driftEvents.isNotEmpty) {
      findings.add(
        IntelligenceFinding(
          SigStatus.red,
          'Over-compensation alert: Δ rkVAh Lead '
          '${leadDriftPerDay.toStringAsFixed(1)} u/day '
          '(> ${EnergyIntelligence.leadDriftAlertPerDay.toStringAsFixed(0)} u/day) — '
          'check capacitor contactor / APFC panel',
        ),
      );
    }

    // ── Opportunities ─────────────────────────────────────────────
    final opportunities = <OpportunityRow>[];
    if (driftEvents.isNotEmpty) {
      opportunities.add(
        OpportunityRow(
          area: 'Reactive Drift',
          status: SigStatus.red,
          statusLabel: 'Alert',
          potential: 'High',
          note:
              'rkVAh Lead rising ${leadDriftPerDay.toStringAsFixed(1)} u/day — '
              'over-compensation / stuck contactor suspected',
        ),
      );
    }
    if (lowPfEvents.isNotEmpty) {
      opportunities.add(
        OpportunityRow(
          area: 'Power Factor',
          status: SigStatus.red,
          statusLabel: 'Analyze',
          potential: 'Potential',
          note:
              '${lowPfEvents.length} low-PF event(s) below ${pfLowWarn.toStringAsFixed(2)} - APFC / capacitor check recommended',
        ),
      );
    } else {
      opportunities.add(
        OpportunityRow(
          area: 'Power Factor',
          status: SigStatus.green,
          statusLabel: 'Healthy',
          potential: 'None',
          note:
              'Average PF ${avgPf.toStringAsFixed(3)} - no intervention needed',
        ),
      );
    }
    if (peakUtilPct >= 100) {
      opportunities.add(
        OpportunityRow(
          area: 'Peak Demand',
          status: SigStatus.red,
          statusLabel: 'Review',
          potential: 'High',
          note:
              'Measured peak ${measuredPeakMd.toStringAsFixed(1)} kVA touches contract ${b.contractDemand.toStringAsFixed(0)} kVA',
        ),
      );
    } else if (peakUtilPct >= 80) {
      opportunities.add(
        OpportunityRow(
          area: 'Peak Demand',
          status: SigStatus.yellow,
          statusLabel: 'Monitor',
          potential: 'Potential',
          note:
              'Measured peak ${measuredPeakMd.toStringAsFixed(1)} kVA is ${peakUtilPct.toStringAsFixed(0)}% of contract',
        ),
      );
    } else {
      opportunities.add(
        OpportunityRow(
          area: 'Peak Demand',
          status: SigStatus.green,
          statusLabel: 'Monitor',
          potential: 'Low',
          note:
              'Peak utilisation ${peakUtilPct.toStringAsFixed(0)}% - room before contract upgrade',
        ),
      );
    }
    if (b.todCharges != 0 && grossTotal > 0) {
      final todShare = b.todCharges / grossTotal * 100;
      opportunities.add(
        OpportunityRow(
          area: 'TOD Consumption',
          status: todShare >= 15 ? SigStatus.yellow : SigStatus.green,
          statusLabel: todShare >= 15 ? 'Review' : 'OK',
          potential: todShare >= 15 ? 'Potential' : 'Low',
          note:
              'TOD represents ${todShare.toStringAsFixed(1)}% of gross charges - shift load from peak zones where possible',
        ),
      );
    }
    if (topDays.length >= 2) {
      final dayValues = daySeries.map((d) => d.kwh).toList();
      final avgDay = dayValues.isEmpty
          ? 0.0
          : dayValues.reduce((a, x) => a + x) / dayValues.length;
      final minDay = dayValues.isEmpty
          ? 0.0
          : dayValues.reduce((a, x) => x < a ? x : a);
      final baseRatio = avgDay > 0 ? minDay / avgDay : 0.0;
      if (baseRatio < 0.5) {
        opportunities.add(
          OpportunityRow(
            area: 'Base Load',
            status: SigStatus.yellow,
            statusLabel: 'Monitor',
            potential: 'Potential',
            note:
                'Lowest day is ${(baseRatio * 100).toStringAsFixed(0)}% of average - review non-production base load',
          ),
        );
      } else {
        opportunities.add(
          OpportunityRow(
            area: 'Base Load',
            status: SigStatus.green,
            statusLabel: 'OK',
            potential: 'Low',
            note: 'Base load consistent across days',
          ),
        );
      }
    }
    opportunities.add(
      OpportunityRow(
        area: 'Incentives',
        status: incentivesTotal > 0 ? SigStatus.green : SigStatus.yellow,
        statusLabel: incentivesTotal > 0 ? 'Active' : 'Check',
        potential: incentivesTotal > 0
            ? 'Rs. ${incentivesTotal.toStringAsFixed(0)}'
            : 'Potential',
        note: incentivesTotal > 0
            ? 'PPD & rebate credits applied'
            : 'Verify eligibility for PPD / rebates',
      ),
    );

    return EnergyIntelligence._(
      logs: logs,
      b: b,
      totalKwh: totalKwh,
      billedUnits: b.totalUnits,
      avgPf: avgPf,
      bestPf: bestPf,
      worstPf: worstPf,
      pfSeries: measured,
      lowPfEvents: lowPfEvents,
      measuredPeakMd: measuredPeakMd,
      billingDemand: b.billingDemand,
      contractDemand: b.contractDemand,
      billingUtilPct: billingUtilPct,
      peakUtilPct: peakUtilPct,
      topDays: topDayList,
      daySeries: daySeries,
      missingDayCount: missingDayCount,
      leadDriftPerDay: leadDriftPerDay,
      lagDriftPerDay: lagDriftPerDay,
      driftEvents: driftEvents,
      pfLossUnits: pfLossUnits,
      pfLossCost: pfLossCost,
      costShare: costShare,
      incentivesTotal: incentivesTotal,
      confidenceScore: confidenceScore,
      flaggedInvalid: flaggedInvalid,
      findings: findings,
      opportunities: opportunities,
    );
  }
}
