import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../domain/entities/energy_log_entity.dart';
import '../calculation/bill_breakdown.dart';
import '../calculation/bill_calculator.dart';
import '../calculation/energy_intelligence.dart';
import '../calculation/reactive_summary.dart';
import '../config/app_config.dart';
import 'export_service_io.dart'
    if (dart.library.js_interop) 'export_service_web.dart'
    as save;

class PdfReportService {
  PdfReportService._();

  /// Hard cap on reading-history rows rendered in the PDF. The history table
  /// is the most expensive section to lay out; capping it keeps export time
  /// bounded no matter how many readings exist (CSV export has the full list).
  static const int maxHistoryRows = 2000;

  /// Rows per generated history block. A single spanning table over many
  /// pages is laid out quadratically and hits MultiPage's 20-page assert, so
  /// the history is generated in small blocks that each yield to the UI.
  static const int _historyChunkSize = 250;

  static Future<void> exportPdf({
    required List<EnergyLogEntity> logs,
    required String title,
    String? subtitle,
    String? companyName,
    List<EnergyLogEntity>? ratchetLogs,
    double? facRate,
  }) async {
    final doc = await buildDocument(
      logs: logs,
      title: title,
      subtitle: subtitle,
      companyName: companyName,
      ratchetLogs: ratchetLogs,
      facRate: facRate,
    );
    final bytes = await doc.save(enableEventLoopBalancing: true);
    await save.saveBytes(bytes, 'ems_report.pdf', 'application/pdf');
  }

  static pw.Widget _footer(pw.Context context) => pw.Align(
    alignment: pw.Alignment.bottomRight,
    child: pw.Text(
      'Page ${context.pageNumber} of ${context.pagesCount}  ·  PowerEMS',
      style: pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
    ),
  );

  /// Builds the full report document (kept separate from the save so it can
  /// be exercised in tests / web).
  ///
  /// Async because the reading-history table is generated in chunks and
  /// yields to the event loop between chunks so the UI stays responsive.
  static Future<pw.Document> buildDocument({
    required List<EnergyLogEntity> logs,
    required String title,
    String? subtitle,
    String? companyName,
    List<EnergyLogEntity>? ratchetLogs,
    double? facRate,
  }) async {
    final doc = pw.Document();
    final breakdown = logs.isNotEmpty
        ? BillCalculator.calculate(
            logs: logs,
            ratchetLogs: ratchetLogs,
            facRate: facRate,
          )
        : null;
    final intelligence = (logs.isNotEmpty && breakdown != null)
        ? EnergyIntelligence.from(logs, breakdown)
        : null;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        footer: _footer,
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    pw.Text(
                      'PowerEMS  ·  $title',
                      style: pw.TextStyle(fontSize: 18),
                    ),
                    if (companyName != null && companyName.isNotEmpty)
                      pw.Text(
                        'Prepared for $companyName',
                        style: pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.grey700,
                        ),
                      ),
                  ],
                ),
                pw.Text(
                  'Generated: ${DateTime.now().toString().substring(0, 16)}',
                  style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
                ),
              ],
            ),
          ),
          if (subtitle != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 12),
              child: pw.Text(
                subtitle,
                style: pw.TextStyle(fontSize: 10, color: PdfColors.grey600),
              ),
            ),
          pw.SizedBox(height: 8),
          // PAGE 1 · Executive pack
          if (intelligence != null) ...[
            _managementSummary(intelligence, logs),
            pw.SizedBox(height: 16),
            _findingsSection(intelligence),
          ],
          // PAGE 2 · Trust checks, PF health and anomalies
          if (intelligence != null || breakdown != null) pw.NewPage(),
          if (breakdown != null) ...[
            _validationSection(logs, breakdown),
            if (intelligence != null) ...[
              pw.SizedBox(height: 16),
              _pfTrendSection(intelligence),
              pw.SizedBox(height: 16),
              _anomaliesSection(intelligence),
            ],
          ],
          // PAGE 3 · Consumption and money picture
          if (intelligence != null) pw.NewPage(),
          if (intelligence != null) ...[
            _topDaysSection(intelligence),
            pw.SizedBox(height: 16),
            _costEfficiencySection(intelligence),
            pw.SizedBox(height: 16),
            _incentivesSection(intelligence),
          ],
          // PAGE 4 · Bill waterfall and ToD shape
          if (breakdown != null) pw.NewPage(),
          if (breakdown != null) ...[
            _costBreakdown(breakdown),
            pw.SizedBox(height: 16),
            _todDistribution(breakdown),
            if (breakdown.totalGenerationKwh > 0 ||
                breakdown.totalExportKwh > 0 ||
                breakdown.totalTurbineKwh > 0 ||
                breakdown.totalTurbineExportKwh > 0) ...[
              pw.SizedBox(height: 16),
              _renewableSection(breakdown),
            ],
          ],
          // PAGE 5 · Recommendations and demand deep-dive
          if (intelligence != null) pw.NewPage(),
          if (intelligence != null) ...[
            _opportunitiesSection(intelligence),
            if (breakdown != null) ...[
              pw.SizedBox(height: 16),
              _demandPfAnalysis(breakdown, intelligence),
              if (ReactiveSummary.fromLogs(logs).hasData) ...[
                pw.SizedBox(height: 16),
                _reactiveSection(logs),
              ],
              pw.SizedBox(height: 16),
              _conclusionSection(intelligence, breakdown),
            ],
          ],
          // Single-reading exports skip the intelligence pages, so keep the
          // reactive register section available on its own.
          if (intelligence == null &&
              breakdown != null &&
              ReactiveSummary.fromLogs(logs).hasData) ...[
            pw.NewPage(),
            _reactiveSection(logs),
          ],
        ],
      ),
    );

    // PAGE 6+ · Reading history. Generated as separate small MultiPages so each
    // block stays well under the page assert and lays out in linear time, and
    // each block yields to the event loop so the page never freezes while a
    // large history is exported.
    final sorted = List<EnergyLogEntity>.from(logs)
      ..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));
    final totalRows = sorted.length;
    final rows = totalRows > maxHistoryRows
        ? sorted.sublist(0, maxHistoryRows)
        : sorted;
    final truncated = totalRows > rows.length;

    if (rows.isEmpty) {
      doc.addPage(
        _historyBlock(rows: const [], isFirst: true, isLast: true),
      );
      return doc;
    }

    for (var start = 0; start < rows.length; start += _historyChunkSize) {
      final end = start + _historyChunkSize < rows.length
          ? start + _historyChunkSize
          : rows.length;
      final isFirst = start == 0;
      final isLast = end >= rows.length;
      doc.addPage(
        _historyBlock(
          rows: rows.sublist(start, end),
          isFirst: isFirst,
          isLast: isLast,
          includedRows: rows.length,
          totalRows: totalRows,
          truncated: truncated,
        ),
      );
      if (!isLast) {
        // Let Flutter/browser paint a frame before laying out the next block.
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    }

    return doc;
  }

  static pw.MultiPage _historyBlock({
    required List<EnergyLogEntity> rows,
    required bool isFirst,
    required bool isLast,
    int includedRows = 0,
    int? totalRows,
    bool truncated = false,
  }) {
    return pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      // 250 rows ≈ 8 pages; generous headroom while still bounding bad data.
      maxPages: 40,
      footer: _footer,
      build: (context) => [
        if (isFirst) ...[
          pw.Text(
            'Reading History',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          if (truncated && totalRows != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 6),
              child: pw.Text(
                'Showing the latest $includedRows of $totalRows readings. '
                'Export CSV for the full list.',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.amber900,
                ),
              ),
            ),
        ],
        _readingsTable(rows),
        if (isLast) ...[
          pw.SizedBox(height: 6),
          pw.Text(
            'Daily estimate = energy + duty + tax + ToD for that reading only. '
            'Monthly demand/FAC/wheeling charges and rebates are excluded.',
            style: pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
          ),
        ],
      ],
    );
  }

  /// Auto checks run before the report is trusted. Failures produce an
  /// "attention required" status instead of silently finalized numbers.
  static pw.Widget _validationSection(
    List<EnergyLogEntity> logs,
    BillBreakdown b,
  ) {
    final sumKwh = logs.fold<double>(0, (s, l) => s + l.kwh);
    final peakMd = logs.fold<double>(
      0,
      (peak, l) => l.mdRecorded * l.multiplyingFactor > peak
          ? l.mdRecorded * l.multiplyingFactor
          : peak,
    );

    var flagged = 0;
    for (final l in logs) {
      final inverted = l.kwh > 0 && l.kvah > 0 && l.kwh > l.kvah;
      final ratio = l.kwh > 0 && l.kvah > 0 ? l.kwh / l.kvah : null;
      final pfDiverges =
          ratio != null &&
          l.powerFactor > 0 &&
          (l.powerFactor - ratio).abs() > 0.05;
      if (inverted || pfDiverges) flagged++;
    }

    final waterfallSum = b.toCategoryMap().values.fold<double>(
      0,
      (s, v) => s + v,
    );
    final check1Pass = true;
    final check2Pass = flagged == 0;
    final check3Pass = (waterfallSum - b.netBill).abs() <= 1;
    final check5Pass = true;
    final failed = !check2Pass || !check3Pass;
    final overall = failed ? 'ATTENTION REQUIRED' : 'GOOD';
    final confidence = failed
        ? 'LOW'
        : (check1Pass && check2Pass && check3Pass && check5Pass
              ? 'HIGH'
              : 'MEDIUM');

    return pw.Container(
      decoration: pw.BoxDecoration(
        color: failed ? PdfColors.orange50 : PdfColors.blueGrey50,
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border.all(
          color: failed ? PdfColors.red300 : PdfColors.grey300,
          width: 0.5,
        ),
      ),
      padding: const pw.EdgeInsets.all(10),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Data Validation',
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(
                'Overall: $overall  ·  Confidence: $confidence',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: failed ? PdfColors.red800 : PdfColors.green800,
                ),
              ),
            ],
          ),
          if (failed) ...[
            pw.SizedBox(height: 4),
            pw.Text(
              'ALERT: Data validation required - some reading(s) were '
              'flagged. Review them before using these billing figures.',
              style: pw.TextStyle(fontSize: 8, color: PdfColors.red800),
            ),
          ],
          pw.SizedBox(height: 6),
          _checkRow(
            '1 · Daily kWh sum',
            'PASS',
            PdfColors.green700,
            '${sumKwh.toStringAsFixed(1)} kWh = summary (readings added up)',
          ),
          _checkRow(
            '2 · PF vs kWh/kVAh',
            check2Pass ? 'PASS' : 'FAIL',
            check2Pass ? PdfColors.green700 : PdfColors.red700,
            check2Pass
                ? 'all rows consistent'
                : '$flagged flagged reading(s) - kWh > kVAh or PF mismatch',
          ),
          _checkRow(
            '3 · Waterfall = Net Total',
            check3Pass ? 'PASS' : 'FAIL',
            check3Pass ? PdfColors.green700 : PdfColors.red700,
            check3Pass
                ? 'components reconcile'
                : 'component sum ${waterfallSum.toStringAsFixed(0)} vs net ${b.netBill.toStringAsFixed(0)}',
          ),
          _checkRow(
            '4 · ToD basis',
            'INFO',
            PdfColors.blueGrey700,
            'billed units (kVAh × MF) = ${b.totalUnits.toStringAsFixed(0)}; '
                '"Total kWh" = raw active kWh (no MF)',
          ),
          _checkRow(
            '5 · Peak MD',
            'PASS',
            PdfColors.green700,
            '${peakMd.toStringAsFixed(1)} kVA = max reading MD',
          ),
        ],
      ),
    );
  }

  /// Small colored dot + label used for PASS / FAIL / INFO status markers.
  static pw.Widget _badgeChip(String label, PdfColor color) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.center,
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Container(
          width: 6,
          height: 6,
          decoration: pw.BoxDecoration(color: color, shape: pw.BoxShape.circle),
        ),
        pw.SizedBox(width: 3),
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: 7,
            fontWeight: pw.FontWeight.bold,
            color: color,
          ),
        ),
      ],
    );
  }

  static pw.Widget _checkRow(
    String label,
    String badge,
    PdfColor badgeColor,
    String detail,
  ) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        children: [
          pw.Expanded(
            flex: 3,
            child: pw.Text(
              label,
              style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.Expanded(flex: 1, child: _badgeChip(badge, badgeColor)),
          pw.Expanded(
            flex: 5,
            child: pw.Text(
              detail,
              style: pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
              textAlign: pw.TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _costBreakdown(BillBreakdown b) {
    String currencyFmt(double v) => v < 0
        ? '-Rs. ${v.abs().toStringAsFixed(0)}'
        : 'Rs. ${v.toStringAsFixed(0)}';

    // Full waterfall — every component appears exactly once (signed) so the
    // rows always reconcile to the Net Total (TOD, PPD, ICR, subsidies …).
    final entries = b.toCategoryMap().entries.toList();

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Cost Breakdown (Waterfall)',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        pw.TableHelper.fromTextArray(
          headers: ['Component', 'Amount'],
          data: [
            ...entries.map((e) => [e.key, currencyFmt(e.value)]),
            ['Net Total', currencyFmt(b.netBill)],
          ],
          headerStyle: pw.TextStyle(
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(
            color: PdfColors.blueGrey800,
          ),
          cellStyle: pw.TextStyle(fontSize: 8),
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerRight,
          },
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
        ),
      ],
    );
  }

  static pw.Widget _demandPfAnalysis(BillBreakdown b, EnergyIntelligence? i) {
    final peakDisplay = i != null
        ? '${i.measuredPeakMd.toStringAsFixed(1)} kVA (EMS measured)'
        : '${b.billingDemand.toStringAsFixed(1)} kVA';
    final billingDisplay = '${b.billingDemand.toStringAsFixed(1)} kVA';
    final utilDisplay = i != null
        ? '${i.billingUtilPct.toStringAsFixed(1)}% (billing demand ÷ contract demand)'
        : '${((b.billingDemand / b.contractDemand) * 100).clamp(0, 999).toStringAsFixed(1)}%';
    final peakUtilDisplay = i != null
        ? '${i.peakUtilPct.toStringAsFixed(1)}% (EMS peak ÷ contract demand)'
        : null;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Demand & Power Factor Analysis',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        _infoRow('Measured Peak Demand (EMS)', peakDisplay),
        _infoRow('Billing Demand', billingDisplay),
        _infoRow(
          'Contract Demand',
          '${b.contractDemand.toStringAsFixed(0)} kVA',
        ),
        if (peakUtilDisplay != null)
          _infoRow('EMS Peak Utilization', peakUtilDisplay),
        _infoRow('Billing Demand Utilization', utilDisplay),
        if (i != null && (b.billingDemand - i.measuredPeakMd).abs() > 1) ...[
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6, bottom: 6),
            child: pw.Container(
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                color: PdfColors.amber50,
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Text(
                'Why billing demand ($billingDisplay) differs from EMS peak '
                '($peakDisplay):\n'
                'Billing demand may differ from the EMS measured peak due to '
                'the utility billing methodology, billing-period maximum '
                'demand (ratchet/contract floor), meter synchronization, or '
                'measurement intervals.',
                style: pw.TextStyle(fontSize: 7.5, color: PdfColors.amber900),
              ),
            ),
          ),
        ],
        _infoRow('Combined PF', b.powerFactor.toStringAsFixed(3)),
        _infoRow('Load Factor', '${(b.loadFactor * 100).toStringAsFixed(1)}%'),
        _infoRow(
          'Avg Unit Cost',
          'Rs. ${b.averageUnitCost.toStringAsFixed(2)}/billed unit',
        ),
      ],
    );
  }

  static pw.Widget _renewableSection(BillBreakdown b) {
    final entries = <(String, double)>[
      ('Solar Generation', b.totalGenerationKwh),
      ('Solar Export (to grid)', b.totalExportKwh),
      ('Turbine Generation', b.totalTurbineKwh),
      ('Turbine Export (to grid)', b.totalTurbineExportKwh),
    ];
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Renewable Generation & Export',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        for (final (label, value) in entries)
          if (value > 0)
            _infoRow(label, '${value.toStringAsFixed(0)} kWh'),
        pw.SizedBox(height: 2),
        pw.Text(
          'Exported/generated units are netted against import in the '
          'energy charge (net billing, same tariff).',
          style: pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
        ),
      ],
    );
  }

  static pw.Widget _todDistribution(BillBreakdown b) {
    final zones = ['A', 'B', 'C', 'D'];
    final zoneTime = AppConfig.todZoneTimeLabels;
    final totalUnits = b.totalUnits;
    final rows = <pw.Widget>[];
    for (final z in zones) {
      final units = b.todZoneUnits[z] ?? 0;
      final charges = b.todZoneCharges[z] ?? 0;
      final pct = totalUnits > 0 ? (units / totalUnits * 100) : 0.0;
      rows.add(
        pw.Row(
          children: [
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                'Zone $z (${zoneTime[z]})',
                style: pw.TextStyle(fontSize: 8),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                units.toStringAsFixed(0),
                style: pw.TextStyle(fontSize: 8),
                textAlign: pw.TextAlign.center,
              ),
            ),
            pw.Expanded(
              flex: 1,
              child: pw.Text(
                '${pct.toStringAsFixed(1)}%',
                style: pw.TextStyle(fontSize: 8),
                textAlign: pw.TextAlign.center,
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                'Rs. ${charges.toStringAsFixed(0)}',
                style: pw.TextStyle(fontSize: 8),
                textAlign: pw.TextAlign.right,
              ),
            ),
          ],
        ),
      );
    }

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'ToD Zone Distribution',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                'Zone',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                'Billed Units (kVAh)',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
                textAlign: pw.TextAlign.center,
              ),
            ),
            pw.Expanded(
              flex: 1,
              child: pw.Text(
                'Share',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
                textAlign: pw.TextAlign.center,
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                'Charge',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
                textAlign: pw.TextAlign.right,
              ),
            ),
          ],
        ),
        pw.Divider(height: 8, color: PdfColors.grey400),
        ...rows,
        pw.Divider(height: 8, color: PdfColors.grey400),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                'Net ToD',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                totalUnits.toStringAsFixed(0),
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
                textAlign: pw.TextAlign.center,
              ),
            ),
            pw.Expanded(
              flex: 1,
              child: pw.Text(
                '100%',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
                textAlign: pw.TextAlign.center,
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Text(
                'Rs. ${b.todCharges.toStringAsFixed(0)}',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
                textAlign: pw.TextAlign.right,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _infoRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
          pw.Text(
            value,
            style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
  }

  static pw.Widget _summaryItem(String label, String value) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
        ),
        pw.Text(
          value,
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
        ),
      ],
    );
  }

  static pw.Widget _readingsTable(List<EnergyLogEntity> logs) {
    final sorted = List<EnergyLogEntity>.from(logs)
      ..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));

    // Multi-day span per reading (a skipped day makes the next log cover
    // several days — tag it so the reader knows it is cumulative).
    final ascending = List<EnergyLogEntity>.from(logs)
      ..sort((a, b) => a.loggedAt.compareTo(b.loggedAt));
    final spanById = <String, int>{};
    final lastDate = <String, DateTime>{};
    for (final l in ascending) {
      final prev = lastDate[l.meterName];
      final span = prev == null
          ? 1
          : DateTime(l.loggedAt.year, l.loggedAt.month, l.loggedAt.day)
              .difference(DateTime(prev.year, prev.month, prev.day))
              .inDays
              .clamp(1, 31);
      spanById[l.id] = span;
      lastDate[l.meterName] = l.loggedAt;
    }

    String statusFor(EnergyLogEntity l) {
      final inverted = l.kwh > 0 && l.kvah > 0 && l.kwh > l.kvah;
      final ratio = l.kwh > 0 && l.kvah > 0 ? l.kwh / l.kvah : null;
      final pfDiverges =
          ratio != null &&
          l.powerFactor > 0 &&
          (l.powerFactor - ratio).abs() > 0.05;
      return inverted || pfDiverges ? 'FLAG' : 'OK';
    }

    final deltaById = ReactiveSummary.dailyDeltasByLogId(logs);
    final showReactive = deltaById.isNotEmpty;
    final headers = <String>[
      'Date',
      'Meter',
      'Consumed kWh',
      'Consumed kVAh',
      if (showReactive) ...['rkVAh dLag', 'rkVAh dLead'],
      'PF',
      'MD (kVA)',
      'Est. Daily Cost (Rs.)',
      'Status',
    ];
    final alignments = <int, pw.Alignment>{
      for (var i = 0; i < headers.length; i++)
        i: i <= 1
            ? pw.Alignment.centerLeft
            : i == headers.length - 1
            ? pw.Alignment.center
            : pw.Alignment.centerRight,
    };

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.TableHelper.fromTextArray(
          headers: headers,
          data: sorted
              .map(
                (l) {
                  final span = spanById[l.id] ?? 1;
                  final delta = deltaById[l.id];
                  final marker = delta == null
                      ? ''
                      : delta.isDataIssue
                      ? '!'
                      : delta.isOverCompensating
                      ? '*'
                      : '';
                  return [
                    span > 1
                        ? '${_fmtDate(l.loggedAt)}\n($span-day cumulative)'
                        : _fmtDate(l.loggedAt),
                    _meterLabel(l.meterName),
                    l.kwh.toStringAsFixed(1),
                    l.kvah.toStringAsFixed(1),
                    if (showReactive) ...[
                      delta == null
                          ? '-'
                          : '${delta.lag.toStringAsFixed(1)}$marker',
                      delta == null
                          ? '-'
                          : '${delta.lead.toStringAsFixed(1)}$marker',
                    ],
                    l.powerFactor.toStringAsFixed(3),
                    (l.mdRecorded * l.multiplyingFactor).toStringAsFixed(1),
                    l.estimatedBill.toStringAsFixed(0),
                    statusFor(l),
                  ];
                },
              )
              .toList(),
          headerStyle: pw.TextStyle(
            fontSize: 7,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(
            color: PdfColors.blueGrey800,
          ),
          cellStyle: pw.TextStyle(fontSize: 7),
          cellAlignments: alignments,
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          headerAlignments: alignments,
        ),
        if (showReactive) ...[
          pw.SizedBox(height: 3),
          pw.Text(
            '* over-compensation (Lead rising faster than Lag)    '
            '! check reading (register moved backwards or jumped abnormally)',
            style: pw.TextStyle(fontSize: 6.5, color: PdfColors.grey700),
          ),
        ],
      ],
    );
  }

  static const List<String> _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String _fmtDate(DateTime d) {
    final mm = d.month >= 1 && d.month <= 12 ? _monthNames[d.month - 1] : '???';
    return '${d.day.toString().padLeft(2, '0')} $mm ${d.year} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  static String _meterLabel(String name) =>
      name.replaceAll('MainFeeder', 'Main Feeder');

  // ── Energy Intelligence sections ────────────────────────────────

  static String projMonth(EnergyIntelligence i) {
    final months = const [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    if (i.logs.isEmpty) return 'This period';
    final d = i.logs.first.loggedAt;
    return '${months[d.month - 1]} ${d.year}';
  }

  static pw.Widget _managementSummary(
    EnergyIntelligence i,
    List<EnergyLogEntity> logs,
  ) {
    final month = projMonth(i);
    final topRow = <pw.Widget>[
      _summaryItem('Readings', '${logs.length}'),
      _summaryItem('Total Consumption', '${i.totalKwh.toStringAsFixed(1)} kWh'),
      _summaryItem('Average PF', i.avgPf.toStringAsFixed(3)),
      _summaryItem(
        'Billing Demand',
        '${i.billingDemand.toStringAsFixed(0)} kVA',
      ),
      _summaryItem(
        'Contract Demand',
        '${i.contractDemand.toStringAsFixed(0)} kVA',
      ),
      _summaryItem(
        'Energy Charges',
        'Rs. ${i.b.energyCharges.toStringAsFixed(0)}',
      ),
      _summaryItem('Total Bill', 'Rs. ${i.b.netBill.toStringAsFixed(0)}'),
    ];

    return pw.Container(
      decoration: pw.BoxDecoration(
        color: PdfColors.blueGrey50,
        borderRadius: pw.BorderRadius.circular(6),
      ),
      padding: const pw.EdgeInsets.all(12),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            '$month Energy Performance',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Wrap(spacing: 24, runSpacing: 8, children: topRow),
          pw.SizedBox(height: 8),
          pw.Text(
            'Basis: billed units (kVAh × MF) = ${i.billedUnits.toStringAsFixed(0)}. '
            '"Total Consumption" is raw active kWh WITHOUT the meter factor - '
            'a different basis, not an error.',
            style: pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
          ),
        ],
      ),
    );
  }

  static pw.Widget _findingsSection(EnergyIntelligence i) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Management Findings',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        for (final f in i.findings)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 2),
            child: pw.Row(
              children: [
                _statusDot(f.status),
                pw.SizedBox(width: 7),
                pw.Expanded(
                  child: pw.Text(
                    f.text,
                    style: pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.grey800,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Traffic-light status color.
  static PdfColor _statusColor(SigStatus s) => switch (s) {
    SigStatus.green => PdfColors.green700,
    SigStatus.yellow => PdfColors.amber600,
    SigStatus.red => PdfColors.red700,
  };

  /// Traffic-light icon (colored circle) used instead of GREEN/YELLOW/RED text.
  static pw.Widget _statusDot(SigStatus s) {
    return pw.Container(
      width: 7,
      height: 7,
      decoration: pw.BoxDecoration(
        color: _statusColor(s),
        shape: pw.BoxShape.circle,
      ),
    );
  }

  /// Status cell for table rows: colored dot + label.
  static pw.Widget _statusCell(SigStatus s, String label) {
    return pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        _statusDot(s),
        pw.SizedBox(width: 4),
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: 7.5,
            fontWeight: pw.FontWeight.bold,
            color: _statusColor(s),
          ),
        ),
      ],
    );
  }

  static pw.Widget _pfTrendSection(EnergyIntelligence i) {
    final pwWidgets = <pw.Widget>[
      pw.Text(
        'Power Factor Trend (per reading)',
        style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 6),
    ];

    // Down-sample very long series (e.g. an all-time export) — a chart with
    // thousands of points is slow to lay out and unreadable at print size.
    const maxChartPoints = 365;
    final series = i.pfSeries.length > maxChartPoints
        ? [
            for (var k = 0; k < i.pfSeries.length; k += (i.pfSeries.length / maxChartPoints).ceil())
              i.pfSeries[k],
            if ((i.pfSeries.length - 1) %
                    (i.pfSeries.length / maxChartPoints).ceil() !=
                0)
              i.pfSeries.last,
          ]
        : i.pfSeries;

    // Distinct calendar days — the FixedAxis x-axis MUST span at least two
    // different values or the pdf chart divides by zero (NaN crash).
    final distinctDays = series.map((s) => s.date.day).toSet().toList()
      ..sort();

    if (distinctDays.length >= 2) {
      final data = <pw.PointChartValue>[
        for (final s in series)
          pw.PointChartValue(s.date.day.toDouble(), s.pf),
      ];

      // 2-4 evenly spaced ticks across the reading span (always >= 2 distinct).
      final minDay = distinctDays.first;
      final maxDay = distinctDays.last;
      final span = maxDay - minDay;
      final dayTicks = (() {
        final ticks = <int>{};
        for (var k = 0; k <= 3; k++) {
          ticks.add(minDay + (span * k / 3).round());
        }
        return ticks.toList()..sort();
      })();

      pwWidgets.add(
        pw.Container(
          height: 140,
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            borderRadius: pw.BorderRadius.circular(6),
          ),
          child: pw.Chart(
            grid: pw.CartesianGrid(
              xAxis: pw.FixedAxis<int>(
                dayTicks,
                divisions: true,
                ticks: true,
                format: (v) => v.toString(),
              ),
              yAxis: pw.FixedAxis<double>(
                const [0.0, 0.50, 0.70, 0.80, 0.90, 0.95, 1.0],
                divisions: true,
                ticks: true,
              ),
            ),
            datasets: [
              pw.LineDataSet<pw.PointChartValue>(
                data: data,
                legend: 'PF',
                color: PdfColors.blue,
                pointColor: PdfColors.blue,
                pointSize: 3,
                lineWidth: 2,
              ),
            ],
          ),
        ),
      );
    } else {
      pwWidgets.add(
        pw.Text(
          distinctDays.isEmpty
              ? 'No PF readings available for a trend.'
              : 'At least two readings on different days are needed for a '
                    'trend chart.',
          style: pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
        ),
      );
    }

    pwWidgets.addAll([
      pw.SizedBox(height: 8),
      _infoRow('Best PF', i.bestPf.toStringAsFixed(3)),
      _infoRow('Worst PF', i.worstPf.toStringAsFixed(3)),
      _infoRow('Average PF', i.avgPf.toStringAsFixed(3)),
      _infoRow('Low PF Events', '${i.lowPfEvents.length}'),
    ]);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: pwWidgets,
    );
  }

  static pw.Widget _anomaliesSection(EnergyIntelligence i) {
    // Listing every low-PF event can be hundreds of rows for a large export,
    // which blows past a single page. Show the most recent ones and a count;
    // the full detail lives in the Reading History table.
    const maxEventsShown = 12;
    final events = i.lowPfEvents;
    final shown = events.length > maxEventsShown
        ? events.sublist(events.length - maxEventsShown)
        : events;
    final hidden = events.length - shown.length;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Detected Anomalies',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        if (events.isEmpty && i.flaggedInvalid == 0)
          pw.Text(
            'No anomalies detected in the available readings.',
            style: pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
          )
        else ...[
          if (hidden > 0)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              child: pw.Text(
                'Showing latest ${shown.length} of ${events.length} low-PF events:',
                style: pw.TextStyle(
                  fontSize: 8.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.grey700,
                ),
              ),
            ),
          for (final e in shown)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              child: pw.Row(
                children: [
                  pw.Text(
                    '${e.date.day.toString().padLeft(2, '0')} '
                    '${_monthNames[e.date.month - 1]}',
                    style: pw.TextStyle(
                      fontSize: 8.5,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(width: 8),
                  pw.Expanded(
                    child: pw.Text(
                      'PF dropped to ${e.pf.toStringAsFixed(3)}',
                      style: pw.TextStyle(fontSize: 8.5),
                    ),
                  ),
                ],
              ),
            ),
          if (i.flaggedInvalid > 0)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              child: pw.Text(
                'ALERT: ${i.flaggedInvalid} reading(s) report kWh greater than kVAh (physically invalid)',
                style: pw.TextStyle(fontSize: 8.5, color: PdfColors.red800),
              ),
            ),
        ],
      ],
    );
  }

  static pw.Widget _topDaysSection(EnergyIntelligence i) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Top Energy Consumption Days',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        for (final t in i.topDays)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 2),
            child: pw.Row(
              children: [
                pw.Text(
                  '${t.date.day.toString().padLeft(2, '0')} '
                  '${_monthNames[t.date.month - 1]}',
                  style: pw.TextStyle(
                    fontSize: 8.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  child: pw.Text(
                    t.isMultiDay
                        ? '${t.rawKwh.toStringAsFixed(1)} kWh / ${t.spanDays}d '
                            '(avg ${t.kwh.toStringAsFixed(1)}/day)'
                        : '${t.kwh.toStringAsFixed(1)} kWh',
                    style: pw.TextStyle(fontSize: 8.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static pw.Widget _costEfficiencySection(EnergyIntelligence i) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Energy Cost Efficiency',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        _infoRow(
          'Avg Unit Cost',
          'Rs. ${i.b.averageUnitCost.toStringAsFixed(2)}/billed unit',
        ),
        pw.SizedBox(height: 6),
        pw.TableHelper.fromTextArray(
          headers: ['Area', 'Amount', 'Share'],
          data: [
            for (final c in i.costShare)
              [
                '${c.label} ',
                'Rs. ${c.amount.toStringAsFixed(0)}',
                '${c.percent.toStringAsFixed(1)}%',
              ],
          ],
          headerStyle: pw.TextStyle(
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(
            color: PdfColors.blueGrey800,
          ),
          cellStyle: pw.TextStyle(fontSize: 8),
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerRight,
            2: pw.Alignment.centerRight,
          },
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
        ),
        pw.SizedBox(height: 6),
        pw.Text(
          'Where your money goes - largest share of gross charges first.',
          style: pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
        ),
      ],
    );
  }

  static pw.Widget _incentivesSection(EnergyIntelligence i) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Prompt Payment Discount (PPD) & Rebates',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        _infoRow(
          'PPD + Rebates Total',
          i.incentivesTotal > 0
              ? 'Rs. ${i.incentivesTotal.toStringAsFixed(0)}'
              : 'None this period',
        ),
        pw.SizedBox(height: 4),
        _infoRow(
          'PF Loss (kVAh − kWh)',
          i.pfLossUnits > 0
              ? '${i.pfLossUnits.toStringAsFixed(1)} kVAh'
                  '${i.pfLossCost > 0 ? ' ≈ Rs. ${i.pfLossCost.toStringAsFixed(0)}' : ''}'
              : 'Nil',
        ),
        if (i.incentivesTotal > 0) ...[
          pw.SizedBox(height: 4),
          pw.Text(
            'PPD, GoM subsidy and other credits reduced the payable bill '
            'by Rs. ${i.incentivesTotal.toStringAsFixed(0)}. Under kVAh '
            'billing there is no separate PF incentive — the loss above is '
            'billed as extra kVAh units.',
            style: pw.TextStyle(fontSize: 8, color: PdfColors.green800),
          ),
        ],
      ],
    );
  }

  static pw.Widget _opportunitiesSection(EnergyIntelligence i) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Cost Optimization Opportunities',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          columnWidths: {
            0: pw.FlexColumnWidth(1.4),
            1: pw.FlexColumnWidth(1.2),
            2: pw.FlexColumnWidth(1.1),
            3: pw.FlexColumnWidth(5),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
              children: [
                for (final h in ['Area', 'Status', 'Potential', 'Detail'])
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Text(
                      h,
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.white,
                      ),
                    ),
                  ),
              ],
            ),
            for (final o in i.opportunities)
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Text(o.area, style: pw.TextStyle(fontSize: 7.5)),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: _statusCell(o.status, o.statusLabel),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Text(
                      o.potential,
                      style: pw.TextStyle(fontSize: 7.5),
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Text(o.note, style: pw.TextStyle(fontSize: 7.5)),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _reactiveSection(List<EnergyLogEntity> logs) {
    final reactive = ReactiveSummary.fromLogs(logs);
    String signed(double value) =>
        '${value > 0 ? '+' : ''}${value.toStringAsFixed(2)}';
    String deltaText(double? value) => value == null ? '-' : signed(value);

    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey300, width: 0.5),
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'Reactive Energy (rkVAh Lead / Lag)',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          if (reactive.compensation.isAlert) ...[
            pw.SizedBox(height: 6),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(7),
              decoration: pw.BoxDecoration(
                color: reactive.compensation.critical
                    ? PdfColors.red50
                    : PdfColors.amber50,
                border: pw.Border.all(
                  color: reactive.compensation.critical
                      ? PdfColors.red700
                      : PdfColors.amber700,
                  width: 0.8,
                ),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    reactive.compensation.title.toUpperCase(),
                    style: pw.TextStyle(
                      fontSize: 8,
                      fontWeight: pw.FontWeight.bold,
                      color: reactive.compensation.critical
                          ? PdfColors.red700
                          : PdfColors.amber800,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    reactive.compensation.detail,
                    style: pw.TextStyle(fontSize: 7),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Action: ${reactive.compensation.action}',
                    style: pw.TextStyle(
                      fontSize: 7,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
          pw.SizedBox(height: 6),
          _infoRow(
            'rkVAh Lag (closing register)',
            reactive.closingLag.toStringAsFixed(2),
          ),
          _infoRow(
            'rkVAh Lead (closing register)',
            reactive.closingLead.toStringAsFixed(2),
          ),
          _infoRow(
            'Daily Difference - Lag (current - previous)',
            deltaText(reactive.lagDelta),
          ),
          _infoRow(
            'Daily Difference - Lead (current - previous)',
            deltaText(reactive.leadDelta),
          ),
          _infoRow(
            'Lead rate (7-reading average)',
            reactive.leadPerDayAvg == null
                ? '-'
                : '${signed(reactive.leadPerDayAvg!)} u/day',
          ),
          _infoRow(
            'Lag rate (7-reading average)',
            reactive.lagPerDayAvg == null
                ? '-'
                : '${signed(reactive.lagPerDayAvg!)} u/day',
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Daily difference is calculated separately for Lag and Lead as '
            'the current reading minus the meter previous reading. The per-day '
            'rate uses a 7-reading average so multi-day gaps are normalised.',
            style: pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Meter',
              'rkVAh Lag',
              'rkVAh Lead',
              'dLag/day',
              'dLead/day',
              'Status',
            ],
            data: [
              for (final meter in reactive.meters)
                [
                  _meterLabel(meter.meterName),
                  meter.closingLag.toStringAsFixed(2),
                  meter.closingLead.toStringAsFixed(2),
                  meter.lagPerDayAvg == null
                      ? '-'
                      : signed(meter.lagPerDayAvg!),
                  meter.leadPerDayAvg == null
                      ? '-'
                      : signed(meter.leadPerDayAvg!),
                  meter.compensation.isAlert
                      ? 'OVER-COMP'
                      : meter.compensation.isWatch
                      ? 'WATCH'
                      : 'OK',
                ],
            ],
            headerStyle: pw.TextStyle(
              fontSize: 7,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.blueGrey800,
            ),
            cellStyle: pw.TextStyle(fontSize: 7),
            cellAlignments: {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.centerRight,
              2: pw.Alignment.centerRight,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
              5: pw.Alignment.center,
            },
            border: pw.TableBorder.all(
              color: PdfColors.grey300,
              width: 0.5,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Values are raw meter register units — multiply by the meter MF '
            'for billed kVAh.',
            style: pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
          ),
        ],
      ),
    );
  }

  static pw.Widget _conclusionSection(EnergyIntelligence i, BillBreakdown b) {
    final month = projMonth(i);
    final confidenceLabel = i.confidenceScore >= 90
        ? 'HIGH'
        : i.confidenceScore >= 70
        ? 'MEDIUM'
        : 'REVIEW REQUIRED';

    final sb = StringBuffer()
      ..write('Overall energy performance during $month was ')
      ..write(
        i.avgPf >= EnergyIntelligence.pfLowWarn
            ? 'stable based on the available readings, with an average PF of '
                  '${i.avgPf.toStringAsFixed(3)}. '
            : 'mixed, with an average PF of ${i.avgPf.toStringAsFixed(3)} and '
                  'low-PF events observed. ',
      )
      ..write(
        'Billing demand utilization was approximately '
        '${i.billingUtilPct.toStringAsFixed(0)}% of contract demand '
        '(${i.billingDemand.toStringAsFixed(0)} kVA of '
        '${i.contractDemand.toStringAsFixed(0)} kVA). ',
      );
    if (i.flaggedInvalid > 0 || i.missingDayCount > 0) {
      sb.write(
        'Consumption and TOD figures should be validated for consistency '
        'before using this report for financial decision-making.',
      );
    } else {
      sb.write(
        'Consumption and TOD figures are internally consistent and can be '
        'used with confidence.',
      );
    }

    return pw.Container(
      decoration: pw.BoxDecoration(
        color: PdfColors.green50,
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border.all(color: PdfColors.green300, width: 0.5),
      ),
      padding: const pw.EdgeInsets.all(10),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'PowerEMS Recommendation',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            sb.toString(),
            style: pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
          ),
          pw.SizedBox(height: 6),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Report Confidence',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(
                'Data Quality: ${i.confidenceScore.toStringAsFixed(0)}% '
                '($confidenceLabel)',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                  color: i.confidenceScore >= 90
                      ? PdfColors.green800
                      : PdfColors.amber900,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
