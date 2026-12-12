import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ems/core/calculation/reactive_summary.dart';
import 'package:ems/core/utils/excel_export_service.dart';
import 'package:ems/domain/entities/energy_log_entity.dart';

EnergyLogEntity _log({
  required String id,
  required DateTime at,
  double kwh = 195.9,
  double kvah = 210.0,
  double lag = 4910.0,
  double lead = 7602.9,
  double? currentKwh = 9000.0,
  double? currentKvah = 9500.0,
  double md = 150.0,
  double pf = 0.97,
  double mf = 5.0,
  double bill = 1234.5,
}) {
  return EnergyLogEntity(
    id: id,
    meterName: 'Meter-01',
    kwh: kwh,
    kvah: kvah,
    rkvarhLag: lag,
    rkvarhLead: lead,
    powerFactor: pf,
    mdRecorded: md,
    contractDemand: 400,
    estimatedBill: bill,
    loggedAt: at,
    multiplyingFactor: mf,
    currentKwh: currentKwh,
    currentKvah: currentKvah,
  );
}

void main() {
  group('ExcelExportService.buildReadingsWorkbook', () {
    test('writes one Readings sheet with Date + Time columns', () {
      final bytes = ExcelExportService.buildReadingsWorkbook(
        logs: [
          _log(id: 'a', at: DateTime(2026, 12, 10, 6, 0)),
          _log(id: 'b', at: DateTime(2026, 12, 10, 17, 0)),
        ],
      );

      expect(bytes, isNotEmpty);
      final excel = Excel.decodeBytes(bytes);
      expect(excel.tables.containsKey('Readings'), isTrue);

      final rows = excel.tables['Readings']!.rows;
      expect(rows.length, 3);

      String cell(int row, int col) =>
          rows[row][col]?.value.toString().trim() ?? '';

      // Header row 1 — multiple readings per day need an explicit time.
      expect(cell(0, 0), 'Date');
      expect(cell(0, 1), 'Time');
      expect(cell(0, 2), 'Meter');

      expect(cell(1, 0), '10-12-2026');
      expect(cell(1, 1), '06:00');
      expect(cell(2, 1), '17:00');
    });

    test('consumed units and MD are shown MF-applied like the table, '
        'while the register stays raw', () {
      final bytes = ExcelExportService.buildReadingsWorkbook(
        logs: [_log(id: 'a', at: DateTime(2026, 12, 10, 6, 0))],
      );
      final rows = Excel.decodeBytes(bytes).tables['Readings']!.rows;
      String cell(int row, int col) =>
          rows[row][col]?.value.toString().trim() ?? '';

      double num(int col) => double.parse(cell(1, col));

      expect(num(3), closeTo(9000.0, 0.001)); // raw register
      expect(num(4), closeTo(979.5, 0.001)); // 195.9 × MF 5
      expect(num(6), closeTo(1050.0, 0.001)); // 210 × MF 5
      expect(num(14), closeTo(750.0, 0.001)); // MD 150 × MF 5
      expect(num(15), closeTo(5.0, 0.001)); // MF column
    });

    test('keeps Δ Lag and Δ Lead in their own columns and flags the status', () {
      final bytes = ExcelExportService.buildReadingsWorkbook(
        logs: [
          _log(id: 'normal', at: DateTime(2026, 12, 8)),
          _log(id: 'over', at: DateTime(2026, 12, 10)),
          _log(id: 'bad', at: DateTime(2026, 12, 11)),
        ],
        deltas: {
          'normal': const ReactiveDailyDelta(lag: 16.6, lead: 0.2),
          'over': const ReactiveDailyDelta(
            lag: 20.8,
            lead: 9.4,
            spanDays: 2,
            leadPerDayAvg: 10.3,
            lagPerDayAvg: 8.45,
          ),
          'bad': const ReactiveDailyDelta(lag: 0, lead: -12.5),
        },
      );

      final rows = Excel.decodeBytes(bytes).tables['Readings']!.rows;
      String cell(int row, int col) =>
          rows[row][col]?.value.toString().trim() ?? '';

      expect(cell(0, 9), 'Δ rkVAh Lag');
      expect(cell(0, 10), 'Δ rkVAh Lead');

      // Separate differences — never Lag − Lead.
      expect(double.parse(cell(1, 9)), closeTo(16.6, 0.001));
      expect(double.parse(cell(1, 10)), closeTo(0.2, 0.001));
      expect(double.parse(cell(2, 9)), closeTo(20.8, 0.001));
      expect(double.parse(cell(2, 10)), closeTo(9.4, 0.001));
      expect(cell(3, 10), '-12.5');

      expect(cell(1, 17), 'OK');
      expect(cell(2, 17), 'Over-compensation');
      expect(cell(3, 17), 'Data issue');
    });

    test('handles logs with no register values (legacy rows)', () {
      final bytes = ExcelExportService.buildReadingsWorkbook(
        logs: [
          _log(
            id: 'legacy',
            at: DateTime(2026, 12, 1),
            currentKwh: null,
            currentKvah: null,
          ),
        ],
      );
      final rows = Excel.decodeBytes(bytes).tables['Readings']!.rows;
      expect(rows[1][3]?.value, isNull); // Reading kWh empty
      expect(rows[1][5]?.value, isNull); // Reading kVAh empty
    });
  });
}
