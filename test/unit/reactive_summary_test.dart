import 'package:flutter_test/flutter_test.dart';
import 'package:ems/core/calculation/reactive_summary.dart';
import 'package:ems/domain/entities/energy_log_entity.dart';

EnergyLogEntity log({
  required String id,
  required String meter,
  required DateTime at,
  required double lag,
  required double lead,
}) {
  return EnergyLogEntity(
    id: id,
    meterName: meter,
    kwh: 100,
    kvah: 105,
    rkvarhLag: lag,
    rkvarhLead: lead,
    powerFactor: 0.95,
    mdRecorded: 10,
    contractDemand: 100,
    estimatedBill: 0,
    loggedAt: at,
    multiplyingFactor: 5,
  );
}

void main() {
  group('ReactiveSummary', () {
    test('keeps Lag and Lead daily differences separate', () {
      final summary = ReactiveSummary.fromLogs([
        log(id: '1', meter: 'Main', at: DateTime(2026, 12, 1), lag: 100, lead: 300),
        log(id: '2', meter: 'Main', at: DateTime(2026, 12, 10), lag: 150, lead: 360),
      ]);

      expect(summary.hasData, isTrue);
      expect(summary.meters, hasLength(1));
      expect(summary.closingLag, 150);
      expect(summary.closingLead, 360);
      // Last reading minus previous reading, per register.
      expect(summary.lagDelta, 50);
      expect(summary.leadDelta, 60);
      expect(summary.periodLag, 50);
      expect(summary.periodLead, 60);
    });

    test('sorts readings regardless of input order', () {
      final summary = ReactiveSummary.fromLogs([
        log(id: 'late', meter: 'Main', at: DateTime(2026, 12, 10), lag: 150, lead: 360),
        log(id: 'early', meter: 'Main', at: DateTime(2026, 12, 1), lag: 100, lead: 300),
      ]);

      expect(summary.meters.single.openingLag, 100);
      expect(summary.meters.single.closingLag, 150);
      expect(summary.meters.single.lagDelta, 50);
      expect(summary.meters.single.leadDelta, 60);
    });

    test('aggregates multiple meters and ignores zero reactive registers', () {
      final summary = ReactiveSummary.fromLogs([
        log(id: 'a1', meter: 'A', at: DateTime(2026, 12, 1), lag: 10, lead: 20),
        log(id: 'a2', meter: 'A', at: DateTime(2026, 12, 5), lag: 30, lead: 40),
        log(id: 'b1', meter: 'B', at: DateTime(2026, 12, 1), lag: 5, lead: 1),
        log(id: 'b2', meter: 'B', at: DateTime(2026, 12, 5), lag: 15, lead: 3),
        log(id: 'zero', meter: 'Legacy', at: DateTime(2026, 12, 5), lag: 0, lead: 0),
      ]);

      expect(summary.meters, hasLength(2));
      expect(summary.closingLag, 45);
      expect(summary.closingLead, 43);
      expect(summary.lagDelta, 30); // 20 + 10
      expect(summary.leadDelta, 22); // 20 + 2
    });

    test('reports no daily difference when only one reading exists', () {
      final summary = ReactiveSummary.fromLogs([
        log(id: 'only', meter: 'Main', at: DateTime(2026, 12, 1), lag: 10, lead: 20),
      ]);

      expect(summary.hasData, isTrue);
      expect(summary.lagDelta, isNull);
      expect(summary.leadDelta, isNull);
      expect(summary.meters.single.previousAt, isNull);
    });

    test('reports no data when every register is zero', () {
      final summary = ReactiveSummary.fromLogs([
        log(id: 'zero', meter: 'Main', at: DateTime(2026, 12, 1), lag: 0, lead: 0),
      ]);

      expect(summary.hasData, isFalse);
      expect(summary.meters, isEmpty);
      expect(summary.lagDelta, isNull);
      expect(summary.leadDelta, isNull);
    });

    test('dailyDeltasByLogId returns current minus previous per reading', () {
      final deltas = ReactiveSummary.dailyDeltasByLogId([
        log(id: '1', meter: 'Main', at: DateTime(2026, 12, 1), lag: 100, lead: 300),
        log(id: '2', meter: 'Main', at: DateTime(2026, 12, 2), lag: 106, lead: 309),
        log(id: '3', meter: 'Main', at: DateTime(2026, 12, 4), lag: 118, lead: 330),
      ]);

      expect(deltas.containsKey('1'), isFalse);
      expect(deltas['2']!.lag, 6);
      expect(deltas['2']!.lead, 9);
      expect(deltas['3']!.lag, 12);
      expect(deltas['3']!.lead, 21);
    });

    test('dailyDeltasByLogId compares only within the same meter', () {
      final deltas = ReactiveSummary.dailyDeltasByLogId([
        log(id: 'a1', meter: 'A', at: DateTime(2026, 12, 1), lag: 10, lead: 20),
        log(id: 'b1', meter: 'B', at: DateTime(2026, 12, 1), lag: 5, lead: 1),
        log(id: 'a2', meter: 'A', at: DateTime(2026, 12, 2), lag: 12, lead: 25),
        log(id: 'b2', meter: 'B', at: DateTime(2026, 12, 2), lag: 8, lead: 4),
      ]);

      expect(deltas['a1'], isNull);
      expect(deltas['b1'], isNull);
      expect(deltas['a2']!.lag, 2);
      expect(deltas['a2']!.lead, 5);
      expect(deltas['b2']!.lag, 3);
      expect(deltas['b2']!.lead, 3);
    });

    test('detects sustained over-compensation when Lead beats Lag', () {
      final logs = <EnergyLogEntity>[];
      for (var d = 1; d <= 8; d++) {
        logs.add(log(
          id: 'd$d',
          meter: 'Main',
          at: DateTime(2026, 11, d),
          lag: 100 + (d - 1) * 6,
          lead: 300 + (d - 1) * 15,
        ));
      }
      final summary = ReactiveSummary.fromLogs(logs);

      expect(summary.compensation.state,
          ReactiveCompensationState.overCompensated);
      expect(summary.compensation.critical, isTrue); // Lead ~15 u/day
      expect(summary.hasAlert, isTrue);
      expect(summary.leadPerDayAvg, closeTo(15, 0.01));
      expect(summary.lagPerDayAvg, closeTo(6, 0.01));
    });

    test('normal inductive load with a flat Lead register is not flagged', () {
      final logs = <EnergyLogEntity>[];
      for (var d = 1; d <= 8; d++) {
        logs.add(log(
          id: 'd$d',
          meter: 'Main',
          at: DateTime(2026, 9, d),
          lag: 3200 + (d - 1) * 16,
          lead: 6900 + (d - 1) * 0.2,
        ));
      }
      final summary = ReactiveSummary.fromLogs(logs);

      expect(summary.compensation.state, ReactiveCompensationState.healthy);
      expect(summary.hasAlert, isFalse);
    });

    test('a single high Lead day does not raise an alert', () {
      final logs = <EnergyLogEntity>[];
      for (var d = 1; d <= 10; d++) {
        logs.add(log(
          id: 'd$d',
          meter: 'Main',
          at: DateTime(2026, 9, d),
          lag: 3200 + (d - 1) * 16,
          lead: 6900 + (d == 6 ? 6 : (d - 1) * 0.2),
        ));
      }
      final summary = ReactiveSummary.fromLogs(logs);

      expect(summary.hasAlert, isFalse);
    });

    test('three consecutive Lead days alert even when the average is diluted',
        () {
      final logs = <EnergyLogEntity>[];
      var lead = 6900.0;
      for (var d = 1; d <= 12; d++) {
        lead += d >= 10 ? 6 : 0.2;
        logs.add(log(
          id: 'd$d',
          meter: 'Main',
          at: DateTime(2026, 10, d),
          lag: 4000 + (d - 1) * 4,
          lead: lead,
        ));
      }
      final summary = ReactiveSummary.fromLogs(logs);

      // The 7-reading average is only ~2.7 u/day, but three consecutive
      // over-compensating intervals must still raise the alert.
      expect(summary.leadPerDayAvg, lessThan(5));
      expect(summary.leadStreak, greaterThanOrEqualTo(3));
      expect(summary.compensation.state,
          ReactiveCompensationState.overCompensated);
    });

    test('negative register movement is flagged as a data issue', () {
      final deltas = ReactiveSummary.dailyDeltasByLogId([
        log(id: '1', meter: 'Main', at: DateTime(2026, 8, 13), lag: 3336, lead: 6935.3),
        log(id: '2', meter: 'Main', at: DateTime(2026, 8, 14), lag: 3331.1, lead: 6935.8),
      ]);

      expect(deltas['2']!.lag, closeTo(-4.9, 0.001));
      expect(deltas['2']!.isDataIssue, isTrue);
      expect(deltas['2']!.isOverCompensating, isFalse);
    });

    test('multi-day gap is normalised to a per-day rate', () {
      final deltas = ReactiveSummary.dailyDeltasByLogId([
        log(id: '1', meter: 'Main', at: DateTime(2026, 11, 7), lag: 4672.3, lead: 7107.1),
        log(id: '2', meter: 'Main', at: DateTime(2026, 11, 12), lag: 4711.9, lead: 7201.5),
      ]);

      expect(deltas['2']!.spanDays, 5);
      expect(deltas['2']!.lagPerDay, closeTo(7.92, 0.01));
      expect(deltas['2']!.leadPerDay, closeTo(18.88, 0.01));
    });

    test('dailyDeltasByLogId marks over-compensating rows', () {
      final logs = <EnergyLogEntity>[];
      for (var d = 1; d <= 8; d++) {
        logs.add(log(
          id: 'd$d',
          meter: 'Main',
          at: DateTime(2026, 11, d),
          lag: 4600 + (d - 1) * 6,
          lead: 7000 + (d - 1) * 15,
        ));
      }
      final deltas = ReactiveSummary.dailyDeltasByLogId(logs);

      expect(deltas['d1'], isNull);
      expect(deltas['d8']!.isOverCompensating, isTrue);
      expect(deltas['d8']!.isDataIssue, isFalse);
    });

    test('real Dec-2026 readings raise the over-compensation alert', () {
      final readings = <List<Object>>[
        [DateTime(2026, 11, 29), 4821.5, 7489.3],
        [DateTime(2026, 11, 30), 4827.5, 7502.6],
        [DateTime(2026, 12, 1), 4831.7, 7517.1],
        [DateTime(2026, 12, 3), 4849.2, 7535.1],
        [DateTime(2026, 12, 4), 4856.6, 7546.8],
        [DateTime(2026, 12, 5), 4865.6, 7558.1],
        [DateTime(2026, 12, 6), 4873.5, 7569.3],
        [DateTime(2026, 12, 7), 4881.8, 7580.8],
        [DateTime(2026, 12, 8), 4889.2, 7593.5],
        [DateTime(2026, 12, 10), 4910.0, 7602.9],
      ];
      final summary = ReactiveSummary.fromLogs([
        for (var i = 0; i < readings.length; i++)
          log(
            id: 'r$i',
            meter: 'MainFeeder',
            at: readings[i][0] as DateTime,
            lag: readings[i][1] as double,
            lead: readings[i][2] as double,
          ),
      ]);

      expect(summary.leadPerDayAvg, closeTo(10.3, 0.1));
      expect(summary.compensation.state,
          ReactiveCompensationState.overCompensated);
      expect(summary.compensation.critical, isTrue);
    });

    test('real Sep-2026 readings stay healthy (Lead register flat)', () {
      final readings = <List<Object>>[
        [DateTime(2026, 9, 12), 3695.6, 6955.7],
        [DateTime(2026, 9, 13), 3709.7, 6956.0],
        [DateTime(2026, 9, 14), 3726.3, 6956.3],
        [DateTime(2026, 9, 15), 3750.2, 6956.9],
        [DateTime(2026, 9, 16), 3766.0, 6957.2],
        [DateTime(2026, 9, 17), 3817.6, 6957.6],
        [DateTime(2026, 9, 18), 3828.6, 6957.8],
        [DateTime(2026, 9, 19), 3842.6, 6957.8],
      ];
      final summary = ReactiveSummary.fromLogs([
        for (var i = 0; i < readings.length; i++)
          log(
            id: 'r$i',
            meter: 'MainFeeder',
            at: readings[i][0] as DateTime,
            lag: readings[i][1] as double,
            lead: readings[i][2] as double,
          ),
      ]);

      expect(summary.compensation.state, ReactiveCompensationState.healthy);
      expect(summary.hasAlert, isFalse);
    });
  });
}
