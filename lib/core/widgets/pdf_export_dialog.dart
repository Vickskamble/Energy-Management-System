import 'package:flutter/material.dart';
import '../theme/app_spacing.dart';

bool _pdfExportInProgress = false;

/// True while a PDF export is running (prevents duplicate exports).
bool get isPdfExportInProgress => _pdfExportInProgress;

/// Runs [task] behind a non-dismissible "Generating PDF..." dialog so the
/// user gets immediate feedback and cannot start a second export.
///
/// Returns `false` without running [task] if another export is already in
/// progress. Errors from [task] are rethrown after the dialog closes.
Future<bool> runWithPdfProgress(
  BuildContext context,
  Future<void> Function() task,
) async {
  if (_pdfExportInProgress) return false;
  _pdfExportInProgress = true;

  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black54,
    builder: (_) => const _PdfProgressDialog(),
  );
  navigator.push(route);

  try {
    // Give the dialog a frame to paint before the heavy work starts.
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await task();
    return true;
  } finally {
    if (navigator.mounted && route.isActive) navigator.removeRoute(route);
    _pdfExportInProgress = false;
  }
}

class _PdfProgressDialog extends StatelessWidget {
  const _PdfProgressDialog();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusXl),
        ),
        content: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(width: AppSpacing.md),
            Text(
              'Generating PDF…',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}
