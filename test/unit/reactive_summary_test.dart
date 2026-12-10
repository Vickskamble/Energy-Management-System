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
    test('uses the latest register values and Lag − Lead difference', () {
      final summary = ReactiveSummary.fromLogs([
        log(
          id: '1',
          meter: 'Main',
          at: DateTime(2026, 12, 1),
          lag: 100,
          lead: 300,
        ),
        log(
          id: '2',
          meter: 'Main',
          at: DateTime(2026, 12, 10),
          lag: 150,
          lead: 360,
        ),
      ]);

      expect(summary.hasData, isTrue);
      expect(summary.meters, hasLength(1));
      expect(summary.closingLag, 150);
      expect(summary.closingLead, 360);
      expect(summary.cumulativeDifference, -210);
      expect(summary.isLeading, isTrue);
      expect(summary.isLagging, isFalse);
      expect(summary.statusLabel, 'Leading (net)');
      expect(summary.periodLag, 50);
      expect(summary.periodLead, 60);
    });

    test('sorts readings regardless of input order', () {
      final summary = ReactiveSummary.fromLogs([
        log(
          id: 'late',
          meter: 'Main',
          at: DateTime(2026, 12, 10),
          lag: 150,
          lead: 360,
        ),
        log(
          id: 'early',
          meter: 'Main',
          at: DateTime(2026, 12, 1),
          lag: 100,
          lead: 300,
        ),
      ]);

      expect(summary.meters.single.openingLag, 100);
      expect(summary.meters.single.closingLag, 150);
    });

    test('aggregates multiple meters and ignores zero reactive registers', () {
      final summary = ReactiveSummary.fromLogs([
        log(id: 'a1', meter: 'A', at: DateTime(2026, 12, 1), lag: 10, lead: 20),
        log(id: 'a2', meter: 'A', at: DateTime(2026, 12, 5), lag: 30, lead: 40),
        log(id: 'b1', meter: 'B', at: DateTime(2026, 12, 1), lag: 5, lead: 1),
        log(id: 'b2', meter: 'B', at: DateTime(2026, 12, 5), lag: 15, lead: 3),
        log(
          id: 'zero',
          meter: 'Legacy',
          at: DateTime(2026, 12, 5),
          lag: 0,
          lead: 0,
        ),
      ]);

      expect(summary.meters, hasLength(2));
      expect(summary.closingLag, 45);
      expect(summary.closingLead, 43);
      expect(summary.cumulativeDifference, 2);
      expect(summary.isLagging, isTrue);
      expect(summary.statusLabel, 'Lagging (net)');
      expect(summary.periodLag, 30);
      expect(summary.periodLead, 22);
    });

    test('reports no data when every register is zero', () {
      final summary = ReactiveSummary.fromLogs([
        log(
          id: 'zero',
          meter: 'Main',
          at: DateTime(2026, 12, 1),
          lag: 0,
          lead: 0,
        ),
      ]);

      expect(summary.hasData, isFalse);
      expect(summary.meters, isEmpty);
      expect(summary.cumulativeDifference, 0);
      expect(summary.statusLabel, 'Balanced');
    });
  });
}
