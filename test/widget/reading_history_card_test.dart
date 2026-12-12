import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ems/core/calculation/reactive_summary.dart';
import 'package:ems/domain/entities/energy_log_entity.dart';
import 'package:ems/presentation/widgets/reading_history_card.dart';

EnergyLogEntity _log({
  String meterName = 'MainFeeder-01 (Factory Block A)',
  DateTime? at,
  double? currentKwh = 12345.6,
  double? currentKvah = 13000.4,
  double mf = 5,
}) {
  return EnergyLogEntity(
    id: 'log-1',
    meterName: meterName,
    kwh: 195.9,
    kvah: 210.0,
    rkvarhLag: 4910.0,
    rkvarhLead: 7602.9,
    powerFactor: 0.973,
    mdRecorded: 150.0,
    contractDemand: 400,
    estimatedBill: 123456.78,
    loggedAt: at ?? DateTime(2026, 12, 10, 6, 0),
    multiplyingFactor: mf,
    currentKwh: currentKwh,
    currentKvah: currentKvah,
  );
}

Widget _host(Widget child, {required double width, double textScale = 1.0}) {
  return MediaQuery(
    data: MediaQueryData(
      size: Size(width, 900),
      textScaler: TextScaler.linear(textScale),
    ),
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  );
}

void main() {
  group('ReadingHistoryCard (mobile)', () {
    testWidgets('shows every field with its label at 320px', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _host(
          ReadingHistoryCard(
            log: _log(),
            delta: const ReactiveDailyDelta(
              lag: 20.8,
              lead: 9.4,
              spanDays: 2,
              leadPerDayAvg: 10.3,
              lagPerDayAvg: 8.45,
            ),
          ),
          width: 320,
        ),
      );

      expect(tester.takeException(), isNull);

      for (final label in const [
        'kWh',
        'kVAh',
        'rkVAh Lag',
        'rkVAh Lead',
        'Δ rkVAh Lag',
        'Δ rkVAh Lead',
        'PF',
        'MD',
        'Cur kWh',
        'Cur kVAh',
        'MF',
        'Bill (Rs)',
      ]) {
        expect(find.text(label), findsOneWidget, reason: 'missing $label');
      }

      // Values are fully rendered, not truncated placeholders.
      expect(find.text('10-12-2026 · 06:00'), findsOneWidget);
      expect(find.text('MainFeeder-01 (Factory Block A)'), findsOneWidget);
      expect(find.text('979.50'), findsOneWidget); // 195.9 × MF 5
      expect(find.text('123456.78'), findsOneWidget);
      expect(find.text('5x'), findsOneWidget);
    });

    testWidgets('no overflow with large text scale (accessibility)',
        (tester) async {
      tester.view.physicalSize = const Size(320, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _host(
          ReadingHistoryCard(
            log: _log(
              meterName: 'MainFeeder-01 (Factory Block A) — North Substation',
            ),
            delta: const ReactiveDailyDelta(
              lag: 0,
              lead: -12.5,
              spanDays: 3,
            ),
          ),
          width: 320,
          textScale: 1.5,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('rkVAh Lead'), findsOneWidget);
      expect(find.text('-12.50'), findsOneWidget);
    });

    testWidgets('legacy reading without stored registers shows dashes',
        (tester) async {
      await tester.pumpWidget(
        _host(
          ReadingHistoryCard(
            log: _log(currentKwh: null, currentKvah: null),
          ),
          width: 380,
        ),
      );

      expect(tester.takeException(), isNull);
      // Two dashed register fields.
      expect(find.text('-'), findsNWidgets(2));
    });

    testWidgets('over-compensation is written as text, not a tooltip',
        (tester) async {
      await tester.pumpWidget(
        _host(
          ReadingHistoryCard(
            log: _log(),
            delta: const ReactiveDailyDelta(
              lag: 20.8,
              lead: 9.4,
              spanDays: 2,
              leadPerDayAvg: 10.3,
              lagPerDayAvg: 8.45,
            ),
          ),
          width: 360,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Over-compensation — Lead rising 10.3 u/day'),
        findsOneWidget,
      );
    });
  });
}
