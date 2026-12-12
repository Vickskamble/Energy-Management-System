import 'dart:typed_data';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart';
import '../../domain/entities/energy_log_entity.dart';
import '../calculation/reactive_summary.dart';

/// Builds the `.xlsx` workbook used by Reading History → Export Excel.
///
/// One worksheet (`Readings`) that mirrors the on-screen table (consumed
/// units / MD already multiplied by the meter's MF, exactly like the app),
/// plus separate Date + Time columns because multiple ToD readings can exist
/// on the same day.
///
/// rkVAh Lag and Lead keep their own separate difference columns
/// (`current register − previous register`) — never Lag − Lead.
class ExcelExportService {
  ExcelExportService._();

  static const _sheetName = 'Readings';

  static const _headers = <String>[
    'Date',
    'Time',
    'Meter',
    'Reading kWh',
    'Consumed kWh',
    'Reading kVAh',
    'Consumed kVAh',
    'rkVAh Lag (reg)',
    'rkVAh Lead (reg)',
    'Δ rkVAh Lag',
    'Δ rkVAh Lead',
    'Δ Lag /day',
    'Δ Lead /day',
    'PF',
    'MD (kVA)',
    'MF',
    'Est. Bill (Rs)',
    'Status',
    'Synced',
  ];

  /// Column widths (Excel units) matching [_headers] order.
  static const _widths = <double>[
    12, 7, 20, 13, 13, 13, 13, 14, 14, 13, 13, 11, 11, 8, 11, 6, 14, 20, 8,
  ];

  static const _statusOk = 'OK';
  static const _statusOver = 'Over-compensation';
  static const _statusIssue = 'Data issue';

  /// [deltas] comes from [ReactiveSummary.dailyDeltasByLogId] — keyed by
  /// reading id, computed over the meter's full history so a filtered export
  /// still shows each row's true difference.
  static Uint8List buildReadingsWorkbook({
    required List<EnergyLogEntity> logs,
    Map<String, ReactiveDailyDelta>? deltas,
  }) {
    final excel = Excel.createExcel();
    excel.rename(excel.getDefaultSheet() ?? 'Sheet1', _sheetName);
    final sheet = excel[_sheetName];

    final dateFmt = DateFormat('dd-MM-yyyy');
    final timeFmt = DateFormat('HH:mm');

    sheet.appendRow([
      for (final h in _headers) TextCellValue(h),
    ]);
    for (var c = 0; c < _widths.length; c++) {
      sheet.setColumnWidth(c, _widths[c]);
    }

    final headerStyle = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
      backgroundColorHex: ExcelColor.fromHexString('#1F3864'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
    );
    for (var c = 0; c < _headers.length; c++) {
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0))
          .cellStyle = headerStyle;
    }

    // Quadrant tint so over-compensation / bad rows stand out at a glance.
    final overStyle = CellStyle(
      backgroundColorHex: ExcelColor.fromHexString('#FFF4E5'),
    );
    final issueStyle = CellStyle(
      backgroundColorHex: ExcelColor.fromHexString('#FDE7E9'),
    );

    var row = 1;
    for (final log in logs) {
      final delta = deltas?[log.id];
      final status = _statusFor(delta);
      final mf = log.multiplyingFactor;
      final pf = log.powerFactor > 0
          ? log.powerFactor
          : (log.kvah > 0 ? (log.kwh / log.kvah).clamp(0.0, 1.0) : 0.0);

      sheet.appendRow([
        TextCellValue(dateFmt.format(log.loggedAt)),
        TextCellValue(timeFmt.format(log.loggedAt)),
        TextCellValue(log.meterName),
        _num(log.currentKwh),
        DoubleCellValue(log.kwh * mf),
        _num(log.currentKvah),
        DoubleCellValue(log.kvah * mf),
        DoubleCellValue(log.rkvarhLag),
        DoubleCellValue(log.rkvarhLead),
        _num(delta?.lag),
        _num(delta?.lead),
        _num(delta?.lagPerDay),
        _num(delta?.leadPerDay),
        DoubleCellValue(double.parse(pf.toStringAsFixed(3))),
        DoubleCellValue(log.mdRecorded * mf),
        DoubleCellValue(mf),
        DoubleCellValue(log.estimatedBill),
        TextCellValue(status),
        TextCellValue(log.isSynced ? 'Yes' : 'No'),
      ]);

      final style = status == _statusIssue
          ? issueStyle
          : status == _statusOver
              ? overStyle
              : null;
      if (style != null) {
        for (var c = 0; c < _headers.length; c++) {
          sheet
              .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: row))
              .cellStyle = style;
        }
      }
      row++;
    }

    final bytes = excel.encode();
    return Uint8List.fromList(bytes ?? const <int>[]);
  }

  static String _statusFor(ReactiveDailyDelta? delta) {
    if (delta == null) return _statusOk;
    if (delta.isDataIssue) return _statusIssue;
    if (delta.isOverCompensating) return _statusOver;
    return _statusOk;
  }

  static CellValue? _num(double? value) =>
      value == null ? null : DoubleCellValue(value);
}
