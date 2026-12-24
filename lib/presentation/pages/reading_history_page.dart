import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../core/calculation/reactive_summary.dart';
import '../../core/config/app_config.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/export_service.dart';
import '../../core/utils/pdf_report_service.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/reactive_alert_banner.dart';
import '../../data/models/energy_log_model.dart';
import '../../data/repositories/energy_repository.dart';
import '../../domain/entities/energy_log_entity.dart';
import '../bloc/energy_bloc.dart';
import '../bloc/energy_event.dart';
import '../widgets/reading_history_card.dart';

class ReadingHistoryPage extends StatefulWidget {
  const ReadingHistoryPage({super.key});

  @override
  State<ReadingHistoryPage> createState() => _ReadingHistoryPageState();
}

class _ReadingHistoryPageState extends State<ReadingHistoryPage> {
  List<EnergyLogEntity> _allLogs = [];
  String? _selectedMeter;
  int? _selectedYear;
  int? _selectedMonth;
  int? _selectedDay;
  int _visibleCount = 20;
  static const _pageSize = 20;

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  String? _loadError;

  Future<void> _loadLogs() async {
    try {
      final logs = await context.read<EnergyRepository>().getAllLogs();
      if (mounted) {
        final sorted = List<EnergyLogEntity>.from(logs)
          ..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));
        setState(() {
          _allLogs = sorted;
          _loadError = null;
          final now = DateTime.now();
          _selectedYear ??= now.year;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  List<int> get _availableYears {
    final years = <int>{DateTime.now().year};
    for (final l in _filteredByMeter) {
      years.add(l.loggedAt.year);
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  List<EnergyLogEntity> get _filteredByMeter {
    if (_selectedMeter == null) return _allLogs;
    return _allLogs.where((l) => l.meterName == _selectedMeter).toList();
  }

  List<String> get _availableMeters {
    final meters = <String>{};
    for (final l in _allLogs) {
      meters.add(l.meterName);
    }
    return meters.toList()..sort();
  }

  List<EnergyLogEntity> get _filteredByYear {
    if (_selectedYear == null) return _filteredByMeter;
    return _filteredByMeter.where((l) => l.loggedAt.year == _selectedYear).toList();
  }

  List<int> get _availableMonths {
    final months = <int>{};
    for (final l in _filteredByYear) {
      months.add(l.loggedAt.month);
    }
    return months.toList()..sort((a, b) => b.compareTo(a));
  }

  List<EnergyLogEntity> get _filteredByMonth {
    var logs = _filteredByYear;
    if (_selectedMonth != null) {
      logs = logs.where((l) => l.loggedAt.month == _selectedMonth).toList();
    }
    return logs;
  }

  List<int> get _availableDays {
    final days = <int>{};
    for (final l in _filteredByMonth) {
      days.add(l.loggedAt.day);
    }
    return days.toList()..sort((a, b) => b.compareTo(a));
  }

  List<EnergyLogEntity> get _filtered {
    var logs = _filteredByMonth;
    if (_selectedDay != null) {
      logs = logs.where((l) => l.loggedAt.day == _selectedDay).toList();
    }
    return logs;
  }

  String _fmtDate(DateTime dt) => DateFormat('dd MMM yyyy, HH:mm').format(dt);

  String _signedReactive(double value) =>
      '${value > 0 ? '+' : ''}${value.toStringAsFixed(2)}';

  String _fmtReactiveDelta(double? value) =>
      value == null ? '—' : _signedReactive(value);

  String? _rateHint(double? perDay) =>
      perDay == null ? null : 'avg ${perDay.toStringAsFixed(1)}/day';

  Color _deltaColor(double? value, Color positiveColor) {
    if (value == null) return AppColors.textSecondary;
    return value < -0.005 ? AppColors.danger : positiveColor;
  }

  Widget _reactiveSummaryBar(ReactiveSummary reactive, Color dim) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final compensation = reactive.compensation;

    Widget metric(String label, String value, Color color, {String? hint}) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label ',
                  style: TextStyle(fontSize: 11.5, color: dim),
                ),
                TextSpan(
                  text: value,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (hint != null)
            Text(
              hint,
              style: TextStyle(fontSize: 9, color: dim),
            ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surface2Dark : AppColors.surface2Light,
        border: Border.all(
          color: isDark ? AppColors.borderDark : AppColors.borderLight,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: 18,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'rkVAh difference (current − previous)',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: dim,
            ),
          ),
          metric(
            'Lag',
            reactive.closingLag.toStringAsFixed(2),
            AppColors.warning,
          ),
          metric(
            'Lead',
            reactive.closingLead.toStringAsFixed(2),
            AppColors.kpiPower,
          ),
          metric(
            'Δ Lag',
            _fmtReactiveDelta(reactive.lagDelta),
            _deltaColor(reactive.lagDelta, AppColors.warning),
            hint: _rateHint(reactive.lagPerDayAvg),
          ),
          metric(
            'Δ Lead',
            _fmtReactiveDelta(reactive.leadDelta),
            compensation.isAlert
                ? AppColors.danger
                : _deltaColor(reactive.leadDelta, AppColors.kpiPower),
            hint: _rateHint(reactive.leadPerDayAvg),
          ),
        ],
      ),
    );
  }

  Future<void> _exportPdf() async {
    final logs = _filtered;
    if (logs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No readings to export')),
      );
      return;
    }
    try {
      await PdfReportService.exportPdf(
        logs: logs,
        title: 'Reading History Report',
        subtitle:
            '${logs.length} reading(s)${_selectedMeter != null ? ' — $_selectedMeter' : ''}',
        ratchetLogs: _allLogs,
        facRate: logs.isNotEmpty
            ? AppConfig.facRateForMonth(
                DateFormat('yyyy-MM').format(logs.first.loggedAt),
              )
            : null,
      );
    } catch (e) {
      AppLogger.e('PDF export failed', e);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Could not generate the PDF report. Please try again.',
          ),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Future<void> _exportCsv() async {
    final logs = _filtered;
    if (logs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No readings to export')),
      );
      return;
    }
    try {
      await ExportService().exportCsv(
        logs,
        deltas: ReactiveSummary.dailyDeltasByLogId(_filteredByMeter),
      );
    } catch (e) {
      AppLogger.e('CSV export failed', e);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('CSV export failed. Please try again.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Future<void> _exportExcel() async {
    final logs = _filtered;
    if (logs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No readings to export')),
      );
      return;
    }
    try {
      await ExportService().exportXlsx(
        logs,
        deltas: ReactiveSummary.dailyDeltasByLogId(_filteredByMeter),
      );
    } catch (e) {
      AppLogger.e('Excel export failed', e);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Excel export failed. Please try again.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    final visible = filtered.take(_visibleCount).toList();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dim = isDark ? AppColors.textDarkSecondary : AppColors.textSecondary;
    // Use the full meter history for previous-reading deltas so a day filter
    // still shows that day's difference against the previous reading.
    final visibleMeters = filtered.map((e) => e.meterName).toSet();
    final cutoff = filtered.isEmpty
        ? null
        : filtered
              .map((e) => e.loggedAt)
              .reduce((a, b) => a.isAfter(b) ? a : b);
    final reactive = ReactiveSummary.fromLogs(
      _filteredByMeter.where(
        (e) =>
            visibleMeters.contains(e.meterName) &&
            (cutoff == null || !e.loggedAt.isAfter(cutoff)),
      ),
    );
    final reactiveDeltas = ReactiveSummary.dailyDeltasByLogId(_filteredByMeter);
    final hasRenewable = visible.any(_hasRenewable);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reading History'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            tooltip: 'Export PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: _exportPdf,
          ),
          IconButton(
            tooltip: 'Export Excel (.xlsx)',
            icon: const Icon(Icons.grid_on_rounded),
            onPressed: _exportExcel,
          ),
          IconButton(
            tooltip: 'Export CSV',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: _exportCsv,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.page),
        children: [
          _buildFilterRow(),
          const SizedBox(height: 16),
          if (_loadError != null)
            AppCard(
              child: SizedBox(
                height: 120,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline, size: 32, color: Colors.red.shade400),
                      const SizedBox(height: 8),
                      Text('Failed to load readings', style: TextStyle(fontSize: 13, color: Colors.red.shade400)),
                      const SizedBox(height: 4),
                      TextButton(onPressed: _loadLogs, child: const Text('Retry')),
                    ],
                  ),
                ),
              ),
            )
          else if (_allLogs.isEmpty)
            AppCard(
              child: SizedBox(
                height: 120,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history, size: 32, color: dim),
                      const SizedBox(height: 8),
                      Text('No readings found', style: TextStyle(fontSize: 13, color: dim)),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            Text(
              '${filtered.length} reading(s) — tap to edit',
              style: TextStyle(fontSize: 12, color: dim),
            ),
            if (reactive.hasData) ...[
              const SizedBox(height: 8),
              if (reactive.compensation.isAlert) ...[
                ReactiveAlertBanner(assessment: reactive.compensation),
                const SizedBox(height: 8),
              ],
              _reactiveSummaryBar(reactive, dim),
            ],
            const SizedBox(height: 8),
            if (MediaQuery.of(context).size.width < 600)
              // Narrow screens: cards, because a 15-column table clips text.
              Column(
                children: [
                  for (final log in visible)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: ReadingHistoryCard(
                        log: log,
                        delta: reactiveDeltas[log.id],
                        onTap: () => _showEditDialog(log),
                        onDelete: () => _confirmDelete(log),
                      ),
                    ),
                ],
              )
            else
              AppCard(
                padding: EdgeInsets.zero,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    showCheckboxColumn: false,
                    headingRowHeight: 40,
                    dataRowMinHeight: 40,
                    dataRowMaxHeight: 44,
                    columnSpacing: 18,
                    horizontalMargin: 12,
                    columns: [
                      const DataColumn(
                        label: Text('Date & Time'),
                        tooltip: 'Reading date and time — several readings per '
                            'day are allowed (ToD slots)',
                      ),
                      const DataColumn(label: Text('Meter')),
                      const DataColumn(label: Text('Type')),
                      if (hasRenewable)
                        const DataColumn(label: Text('Solar / Turbine')),
                      const DataColumn(label: Text('kWh'), numeric: true),
                      const DataColumn(label: Text('kVAh'), numeric: true),
                      const DataColumn(label: Text('rkVAh Lag'), numeric: true),
                      const DataColumn(label: Text('rkVAh Lead'), numeric: true),
                      const DataColumn(
                        label: Text('Δ rkVAh Lag'),
                        numeric: true,
                        tooltip: 'Current rkVAh Lag − previous reading',
                      ),
                      const DataColumn(
                        label: Text('Δ rkVAh Lead'),
                        numeric: true,
                        tooltip: 'Current rkVAh Lead − previous reading',
                      ),
                      const DataColumn(label: Text('PF'), numeric: true),
                      const DataColumn(label: Text('MD'), numeric: true),
                      const DataColumn(label: Text('Cur kWh'), numeric: true),
                      const DataColumn(label: Text('Cur kVAh'), numeric: true),
                      const DataColumn(label: Text('MF'), numeric: true),
                      const DataColumn(label: Text('Bill (Rs)'), numeric: true),
                      const DataColumn(label: Text('')),
                    ],
                    rows: [
                      for (final log in visible)
                        _readingRow(log, reactiveDeltas, hasRenewable),
                    ],
                  ),
                ),
              ),
            if (_visibleCount < filtered.length)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Center(
                  child: TextButton.icon(
                    onPressed: () => setState(() => _visibleCount += _pageSize),
                    icon: const Icon(Icons.expand_more_rounded),
                    label: const Text('Load More'),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  bool _hasRenewable(EnergyLogEntity log) =>
      log.exportKwh != null ||
      log.generationKwh != null ||
      log.turbineKwh != null ||
      log.turbineExportKwh != null;

  String _meterType(EnergyLogEntity log) {
    final isSolar = log.generationKwh != null || log.exportKwh != null;
    final isTurbine = log.turbineKwh != null || log.turbineExportKwh != null;
    if (isSolar && isTurbine) return 'Solar + Turbine';
    if (isSolar) return 'Solar';
    if (isTurbine) return 'Turbine';
    return 'Grid';
  }

  String _renewableSummary(EnergyLogEntity log) {
    String fmt(double? v) => v?.toStringAsFixed(1) ?? '-';
    final parts = <String>[];
    if (log.generationKwh != null || log.exportKwh != null) {
      parts.add(
        'Solar gen ${fmt(log.generationKwh)} · exp ${fmt(log.exportKwh)}',
      );
    }
    if (log.turbineKwh != null || log.turbineExportKwh != null) {
      parts.add(
        'Turbine gen ${fmt(log.turbineKwh)} · '
        'exp ${fmt(log.turbineExportKwh)}',
      );
    }
    return parts.join('\n');
  }

  DataRow _readingRow(
    EnergyLogEntity log,
    Map<String, ReactiveDailyDelta> deltas,
    bool hasRenewable,
  ) {
    final delta = deltas[log.id];
    final issue = delta?.isDataIssue ?? false;
    final alert = delta?.isOverCompensating ?? false;
    final tint = issue
        ? AppColors.danger
        : alert
            ? AppColors.warning
            : null;

    return DataRow(
      onSelectChanged: (_) => _showEditDialog(log),
      color: tint == null
          ? null
          : WidgetStatePropertyAll<Color>(tint.withValues(alpha: 0.08)),
      cells: [
        DataCell(
          Text(
            DateFormat('dd-MM-yyyy · HH:mm').format(log.loggedAt),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        DataCell(Text(log.meterName)),
        DataCell(Text(_meterType(log))),
        if (hasRenewable) DataCell(Text(_renewableSummary(log))),
        DataCell(Text((log.kwh * log.multiplyingFactor).toStringAsFixed(2))),
        DataCell(Text((log.kvah * log.multiplyingFactor).toStringAsFixed(2))),
        DataCell(Text(log.rkvarhLag.toStringAsFixed(2))),
        DataCell(Text(log.rkvarhLead.toStringAsFixed(2))),
        _reactiveDeltaCell(delta, isLead: false),
        _reactiveDeltaCell(delta, isLead: true),
        DataCell(Text((log.powerFactor > 0 ? log.powerFactor : (log.kvah > 0 ? (log.kwh / log.kvah).clamp(0.0, 1.0) : 0.0)).toStringAsFixed(3))),
        DataCell(Text((log.mdRecorded * log.multiplyingFactor).toStringAsFixed(2))),
        DataCell(Text(log.currentKwh?.toStringAsFixed(1) ?? '-')),
        DataCell(Text(log.currentKvah?.toStringAsFixed(1) ?? '-')),
        DataCell(Text('${log.multiplyingFactor}x')),
        DataCell(Text(log.estimatedBill.toStringAsFixed(2))),
        DataCell(
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
            tooltip: 'Delete',
            onPressed: () => _confirmDelete(log),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ),
      ],
    );
  }

  DataCell _reactiveDeltaCell(ReactiveDailyDelta? delta, {required bool isLead}) {
    final value = isLead ? delta?.lead : delta?.lag;
    final issue = delta?.isDataIssue ?? false;
    final alert = delta?.isOverCompensating ?? false;
    final perDay = isLead ? delta?.leadPerDayAvg : delta?.lagPerDayAvg;
    final color = issue
        ? AppColors.danger
        : alert
            ? AppColors.danger
            : _deltaColor(
                value,
                isLead ? AppColors.kpiPower : AppColors.warning,
              );
    final icon = issue
        ? Icons.error_outline
        : alert
            ? Icons.warning_amber_rounded
            : null;
    final message = issue
        ? 'Register went backwards or jumped abnormally — check this reading'
        : alert
            ? 'Over-compensation: Lead rising '
                '${(perDay ?? 0).toStringAsFixed(1)} u/day (7-reading avg)'
            : 'Current register − previous reading';

    return DataCell(
      Tooltip(
        message: message,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 3),
            ],
            Text(
              _fmtReactiveDelta(value),
              style: TextStyle(fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterRow() {
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        _dropdown<String>(
          label: 'Meter',
          value: _selectedMeter,
          items: _availableMeters,
          labelBuilder: (v) => v,
          onChanged: (v) => setState(() {
            _selectedMeter = v;
            _selectedYear = null;
            _selectedMonth = null;
            _selectedDay = null;
            _visibleCount = _pageSize;
          }),
        ),
        _dropdown<int>(
          label: 'Year',
          value: _selectedYear,
          items: _availableYears,
          labelBuilder: (v) => '$v',
          onChanged: (v) => setState(() {
            _selectedYear = v;
            _selectedMonth = null;
            _selectedDay = null;
            _visibleCount = _pageSize;
          }),
        ),
        _dropdown<int>(
          label: 'Month',
          value: _selectedMonth,
          items: _availableMonths,
          labelBuilder: (v) => DateFormat('MMMM').format(DateTime(2024, v)),
          onChanged: (v) => setState(() {
            _selectedMonth = v;
            _selectedDay = null;
            _visibleCount = _pageSize;
          }),
        ),
        _dropdown<int>(
          label: 'Day',
          value: _selectedDay,
          items: _availableDays,
          labelBuilder: (v) => '$v',
          onChanged: (v) => setState(() {
            _selectedDay = v;
            _visibleCount = _pageSize;
          }),
        ),
      ],
    );
  }

  Widget _dropdown<T>({
    required String label,
    required T? value,
    required List<T> items,
    required String Function(T) labelBuilder,
    required ValueChanged<T?> onChanged,
  }) {
    return SizedBox(
      width: 150,
      child: DropdownButtonFormField<T>(
        initialValue: value,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
        items: [
          DropdownMenuItem<T>(
            value: null,
            child: Text('All', style: TextStyle(fontSize: 13)),
          ),
          for (final item in items)
            DropdownMenuItem<T>(
              value: item,
              child: Text(labelBuilder(item), style: TextStyle(fontSize: 13)),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }

  void _confirmDelete(EnergyLogEntity log) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Reading'),
        content: Text(
          'Delete ${log.meterName} reading from ${_fmtDate(log.loggedAt)}?\n\n'
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await context.read<EnergyRepository>().deleteReading(log.id);
                if (mounted) {
                  context.read<EnergyBloc>().add(
                    const LoadInitialDashboardData(),
                  );
                  _loadLogs();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Reading deleted'),
                      backgroundColor: Colors.green,
                    ),
                  );
                }
              } catch (e) {
                AppLogger.e('Delete failed', e);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Delete failed: $e'),
                      backgroundColor: Colors.red.shade700,
                    ),
                  );
                }
              }
            },
            child: const Text(
              'Delete',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
  }

  Widget _readonlyField(String label, String value) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(
        value,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
  }

  Future<void> _showEditDialog(EnergyLogEntity log) async {
    final kwhCtrl = TextEditingController(text: log.kwh.toStringAsFixed(2));
    final kvahCtrl = TextEditingController(text: log.kvah.toStringAsFixed(2));
    final rkvarhLagCtrl = TextEditingController(
      text: log.rkvarhLag.toStringAsFixed(2),
    );
    final rkvarhLeadCtrl = TextEditingController(
      text: log.rkvarhLead.toStringAsFixed(2),
    );
    final mdCtrl = TextEditingController(
      text: log.mdRecorded.toStringAsFixed(2),
    );
    final mdT1Ctrl = TextEditingController(
      text: log.mdValues != null && log.mdValues!.length >= 4
          ? log.mdValues![0].toStringAsFixed(2)
          : '',
    );
    final mdT2Ctrl = TextEditingController(
      text: log.mdValues != null && log.mdValues!.length >= 4
          ? log.mdValues![1].toStringAsFixed(2)
          : '',
    );
    final mdT3Ctrl = TextEditingController(
      text: log.mdValues != null && log.mdValues!.length >= 4
          ? log.mdValues![2].toStringAsFixed(2)
          : '',
    );
    final mdT4Ctrl = TextEditingController(
      text: log.mdValues != null && log.mdValues!.length >= 4
          ? log.mdValues![3].toStringAsFixed(2)
          : '',
    );
    final formKey = GlobalKey<FormState>();
    final exportKwhCtrl = TextEditingController(
      text: log.exportKwh == null ? '' : log.exportKwh!.toStringAsFixed(2),
    );
    final exportKvahCtrl = TextEditingController(
      text: log.exportKvah == null ? '' : log.exportKvah!.toStringAsFixed(2),
    );
    final generationKwhCtrl = TextEditingController(
      text: log.generationKwh == null
          ? ''
          : log.generationKwh!.toStringAsFixed(2),
    );
    final turbineKwhCtrl = TextEditingController(
      text: log.turbineKwh == null ? '' : log.turbineKwh!.toStringAsFixed(2),
    );
    final turbineExportKwhCtrl = TextEditingController(
      text: log.turbineExportKwh == null
          ? ''
          : log.turbineExportKwh!.toStringAsFixed(2),
    );
    final showSolarEdit =
        AppConfig.hasSolar &&
        (log.meterName.trim().toLowerCase().contains('solar') ||
            log.exportKwh != null ||
            log.generationKwh != null);
    final showTurbineEdit =
        AppConfig.hasTurbine &&
        (log.meterName.trim().toLowerCase().contains('turbine') ||
            log.meterName.trim().toLowerCase().contains('wind') ||
            log.turbineKwh != null ||
            log.turbineExportKwh != null);

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          var date = log.loggedAt;
          return AlertDialog(
            title: const Text('Edit Reading'),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: kwhCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Consumed kWh',
                        prefixIcon: Icon(Icons.bolt_outlined),
                      ),
                      keyboardType: TextInputType.number,
                      validator: (v) {
                        final val = double.tryParse(v ?? '');
                        if (val == null || val <= 0) {
                          return 'Enter a positive value';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: kvahCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Consumed kVAh',
                        prefixIcon: Icon(Icons.speed_outlined),
                      ),
                      keyboardType: TextInputType.number,
                      validator: (v) {
                        final val = double.tryParse(v ?? '');
                        if (val == null || val <= 0) {
                          return 'Enter a positive value';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    if (AppConfig.useMultiMd && log.mdValues != null) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: mdT1Ctrl,
                              decoration: const InputDecoration(
                                labelText: 'MD T1 (kVA)',
                                prefixIcon: Icon(Icons.trending_up),
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return null;
                                return double.tryParse(v.trim()) == null
                                    ? 'Enter a valid number'
                                    : null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: mdT2Ctrl,
                              decoration: const InputDecoration(
                                labelText: 'MD T2 (kVA)',
                                prefixIcon: Icon(Icons.trending_up),
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return null;
                                return double.tryParse(v.trim()) == null
                                    ? 'Enter a valid number'
                                    : null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: mdT3Ctrl,
                              decoration: const InputDecoration(
                                labelText: 'MD T3 (kVA)',
                                prefixIcon: Icon(Icons.trending_up),
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return null;
                                return double.tryParse(v.trim()) == null
                                    ? 'Enter a valid number'
                                    : null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: mdT4Ctrl,
                              decoration: const InputDecoration(
                                labelText: 'MD T4 (kVA)',
                                prefixIcon: Icon(Icons.trending_up),
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return null;
                                return double.tryParse(v.trim()) == null
                                    ? 'Enter a valid number'
                                    : null;
                              },
                            ),
                          ),
                        ],
                      ),
                    ] else
                      TextFormField(
                        controller: mdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'MD Recorded (kVA)',
                          prefixIcon: Icon(Icons.trending_up),
                        ),
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          final val = double.tryParse(v ?? '');
                          if (val == null || val <= 0) {
                            return 'Enter a positive value';
                          }
                          return null;
                        },
                      ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: rkvarhLagCtrl,
                            decoration: const InputDecoration(
                              labelText: 'rkVARh (Lag)',
                              prefixIcon: Icon(Icons.warning_outlined),
                            ),
                            keyboardType: TextInputType.number,
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) return null;
                              return double.tryParse(v.trim()) == null
                                  ? 'Enter a valid number'
                                  : null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: rkvarhLeadCtrl,
                            decoration: const InputDecoration(
                              labelText: 'rkVARh (Lead)',
                              prefixIcon: Icon(Icons.check_circle_outline),
                            ),
                            keyboardType: TextInputType.number,
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) return null;
                              return double.tryParse(v.trim()) == null
                                  ? 'Enter a valid number'
                                  : null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (showSolarEdit) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: exportKwhCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Export kWh',
                                prefixIcon: Icon(Icons.solar_power_outlined),
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return null;
                                return double.tryParse(v.trim()) == null
                                    ? 'Enter a valid number'
                                    : null;
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextFormField(
                              controller: exportKvahCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Export kVAh',
                                prefixIcon: Icon(Icons.solar_power_outlined),
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return null;
                                return double.tryParse(v.trim()) == null
                                    ? 'Enter a valid number'
                                    : null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: generationKwhCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Solar Generation kWh',
                          prefixIcon: Icon(Icons.bolt_outlined),
                        ),
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          return double.tryParse(v.trim()) == null
                              ? 'Enter a valid number'
                              : null;
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (showTurbineEdit) ...[
                      TextFormField(
                        controller: turbineKwhCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Turbine Generation kWh',
                          prefixIcon: Icon(Icons.air),
                        ),
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          return double.tryParse(v.trim()) == null
                              ? 'Enter a valid number'
                              : null;
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: turbineExportKwhCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Turbine Export kWh',
                          prefixIcon: Icon(Icons.sync),
                        ),
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          return double.tryParse(v.trim()) == null
                              ? 'Enter a valid number'
                              : null;
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (log.currentKwh != null || log.currentKvah != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: _readonlyField(
                                'Cur kWh (meter)',
                                log.currentKwh?.toStringAsFixed(2) ?? '-',
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _readonlyField(
                                'Cur kVAh (meter)',
                                log.currentKvah?.toStringAsFixed(2) ?? '-',
                              ),
                            ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: _readonlyField(
                              'Est. Bill',
                              '₹${log.estimatedBill.toStringAsFixed(2)}',
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _readonlyField(
                              'MF / CD',
                              '${log.multiplyingFactor}x / ${log.contractDemand.toStringAsFixed(0)} kVA',
                            ),
                          ),
                        ],
                      ),
                    ),
                    if ((!showSolarEdit &&
                            ((log.exportKwh ?? 0) > 0 ||
                                (log.generationKwh ?? 0) > 0)) ||
                        (!showTurbineEdit &&
                            ((log.turbineKwh ?? 0) > 0 ||
                                (log.turbineExportKwh ?? 0) > 0)))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: _readonlyField(
                                'Export / Gen kWh',
                                '${(log.exportKwh ?? 0).toStringAsFixed(2)} / '
                                '${(log.generationKwh ?? 0).toStringAsFixed(2)}',
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _readonlyField(
                                'Turbine Gen / Exp',
                                '${log.turbineKwh?.toStringAsFixed(2) ?? '-'} / '
                                '${log.turbineExportKwh?.toStringAsFixed(2) ?? '-'}',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.event_outlined, size: 20),
                      title: Text(
                        DateFormat('dd MMM yyyy, HH:mm').format(date),
                        style: const TextStyle(fontSize: 13),
                      ),
                      trailing: const Icon(
                        Icons.edit_calendar_outlined,
                        size: 18,
                      ),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: dialogCtx,
                          initialDate: date,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now(),
                        );
                        if (picked == null) return;
                        if (!dialogCtx.mounted) return;
                        final time = await showTimePicker(
                          context: dialogCtx,
                          initialTime: TimeOfDay.fromDateTime(date),
                        );
                        if (time == null || !dialogCtx.mounted) return;
                        setDialogState(() {
                          date = DateTime(
                            picked.year,
                            picked.month,
                            picked.day,
                            time.hour,
                            time.minute,
                          );
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () async {
                  if (!formKey.currentState!.validate()) return;
                  final isMultiMd =
                      AppConfig.useMultiMd && log.mdValues != null;
                  List<double>? mdValues;
                  double mdRecorded;
                  if (isMultiMd) {
                    mdValues = [
                      double.tryParse(mdT1Ctrl.text.trim()) ?? 0,
                      double.tryParse(mdT2Ctrl.text.trim()) ?? 0,
                      double.tryParse(mdT3Ctrl.text.trim()) ?? 0,
                      double.tryParse(mdT4Ctrl.text.trim()) ?? 0,
                    ];
                    mdRecorded = mdValues.reduce((a, b) => a > b ? a : b);
                  } else {
                    mdRecorded = double.parse(mdCtrl.text.trim());
                  }
                  final updatedModel = EnergyLogModel.create(
                    id: log.id,
                    meterName: log.meterName,
                    kwh: double.parse(kwhCtrl.text.trim()),
                    kvah: double.parse(kvahCtrl.text.trim()),
                    currentKwh: log.currentKwh,
                    currentKvah: log.currentKvah,
                    rkvarhLag: double.tryParse(rkvarhLagCtrl.text.trim()) ?? 0,
                    rkvarhLead: double.tryParse(rkvarhLeadCtrl.text.trim()) ?? 0,
                    mdRecorded: mdRecorded,
                    loggedAt: date,
                    contractDemand: log.contractDemand,
                    userId: log.userId,
                    isSynced: log.isSynced,
                    multiplyingFactor: log.multiplyingFactor,
                    mdValues: mdValues ?? log.mdValues,
                    exportKwh: showSolarEdit
                        ? double.tryParse(exportKwhCtrl.text.trim())
                        : log.exportKwh,
                    exportKvah: showSolarEdit
                        ? double.tryParse(exportKvahCtrl.text.trim())
                        : log.exportKvah,
                    generationKwh: showSolarEdit
                        ? double.tryParse(generationKwhCtrl.text.trim())
                        : log.generationKwh,
                    turbineKwh: showTurbineEdit
                        ? double.tryParse(turbineKwhCtrl.text.trim())
                        : log.turbineKwh,
                    turbineExportKwh: showTurbineEdit
                        ? double.tryParse(turbineExportKwhCtrl.text.trim())
                        : log.turbineExportKwh,
                  );
                  Navigator.pop(dialogCtx);
                  try {
                    await context.read<EnergyRepository>().updateReading(
                      updatedModel,
                    );
                    if (mounted) {
                      context.read<EnergyBloc>().add(
                        const LoadInitialDashboardData(),
                      );
                      _loadLogs();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Reading updated'),
                          backgroundColor: Colors.green,
                        ),
                      );
                    }
                  } catch (e) {
                    AppLogger.e('Update failed', e);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Update failed: $e'),
                          backgroundColor: Colors.red.shade700,
                        ),
                      );
                    }
                  }
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }
}

