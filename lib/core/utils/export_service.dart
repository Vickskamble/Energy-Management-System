import 'dart:typed_data';
import 'package:intl/intl.dart';
import '../../domain/entities/energy_log_entity.dart';
import '../calculation/energy_calculator.dart';
import '../calculation/reactive_summary.dart';
import 'excel_export_service.dart';
import 'export_service_io.dart'
    if (dart.library.js_interop) 'export_service_web.dart'
    as save;

class ExportService {
  static const _xlsxMime =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  Future<void> exportCsv(
    List<EnergyLogEntity> logs, {
    Map<String, ReactiveDailyDelta>? deltas,
  }) async {
    final dateFmt = DateFormat('yyyy-MM-dd HH:mm');
    final buffer = StringBuffer();

    buffer.writeln(
      'ID,Meter,Reading kWh,Consumed kWh,Reading kVAh,Consumed kVAh,'
      'rkVAh Lag,rkVAh Lead,rkVAh Lag difference,rkVAh Lead difference,'
      'Power Factor,MD (kVA),Contract Demand (kVA),Est. Bill (Rs),'
      'Logged At,Synced',
    );

    for (final log in logs) {
      final delta = deltas?[log.id];
      buffer.writeln(
        [
          _escapeCsv(log.id),
          _escapeCsv(log.meterName),
          log.currentKwh?.toStringAsFixed(2) ?? '',
          log.kwh.toStringAsFixed(2),
          log.currentKvah?.toStringAsFixed(2) ?? '',
          log.kvah.toStringAsFixed(2),
          log.rkvarhLag.toStringAsFixed(2),
          log.rkvarhLead.toStringAsFixed(2),
          // Lag and Lead each keep their OWN difference — never Lag − Lead.
          _escapeCsv(delta?.lag.toStringAsFixed(2) ?? ''),
          _escapeCsv(delta?.lead.toStringAsFixed(2) ?? ''),
          log.powerFactor.toStringAsFixed(3),
          (log.mdRecorded * log.multiplyingFactor).toStringAsFixed(2),
          log.contractDemand.toStringAsFixed(2),
          EnergyCalculator.calculatePerReadingBill(log).toStringAsFixed(2),
          _escapeCsv(dateFmt.format(log.loggedAt)),
          log.isSynced ? 'Yes' : 'No',
        ].join(','),
      );
    }

    await save.saveCsv(buffer.toString(), 'ems_readings_export.csv');
  }

  /// Excel (.xlsx) export — one `Readings` sheet with the same columns as the
  /// Reading History table (separate Δ Lag / Δ Lead, status flag, row tint).
  ///
  /// [deltas] should be the meter's full-history map from
  /// [ReactiveSummary.dailyDeltasByLogId] so a filtered export keeps the true
  /// previous-reading difference for each row.
  Future<void> exportXlsx(
    List<EnergyLogEntity> logs, {
    Map<String, ReactiveDailyDelta>? deltas,
  }) async {
    final bytes = ExcelExportService.buildReadingsWorkbook(
      logs: logs,
      deltas: deltas,
    );
    final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    await save.saveBytes(bytes, 'ems_readings_$stamp.xlsx', _xlsxMime);
  }

  String _escapeCsv(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  /// Saves the Excel import sample template (see
  /// [ExcelImportService.generateSampleTemplate]).
  Future<void> exportSampleTemplate(Uint8List bytes) async {
    await save.saveBytes(bytes, 'ems_import_template.xlsx', _xlsxMime);
  }
}
