import 'package:flutter_test/flutter_test.dart';
import 'package:ems/core/calculation/bill_breakdown.dart';
import 'package:ems/core/calculation/bill_calculator.dart';
import 'package:ems/core/config/app_config.dart';
import 'package:ems/domain/entities/energy_log_entity.dart';

/// Replicates the real G K Healthcare · Nov-2026 MSEDCL HT-I bill through the
/// engine.
///
/// Key regression this fixture locks down: the preceding-11-month peak
/// (Sep-2026, 197.4 kVA) must enter the billing demand at the 75% ratchet
/// floor, NOT at full value. The old formula billed 198 kVA; the correct
/// MSEDCL figure is 151 kVA (the 75%-of-contract floor).
void main() {
  group('MSEDCL November-2026 bill fixture', () {
    EnergyLogEntity novLog() => EnergyLogEntity(
          id: 'nov',
          meterName: 'Main',
          // Monthly totals (raw meter units; ×MF 5 → 12,997 kWh / 13,986.5 kVAh).
          kwh: 2599.40,
          kvah: 2797.30,
          rkvarhLag: 0,
          rkvarhLead: 0,
          powerFactor: 2599.40 / 2797.30, // 0.929
          mdRecorded: 17.11, // 17.11 × 5 = 85.55 kVA peak
          contractDemand: 201,
          estimatedBill: 0,
          loggedAt: DateTime(2026, 11, 30),
          multiplyingFactor: 5,
        );

    BillBreakdown calculateNov() => BillCalculator.calculate(
          logs: [novLog()],
          contractDemand: 201,
          energyRate: 8.44,
          demandRate: 650,
          facRate: 0.45,
          wheelingRate: 0.81,
          taxPerUnit: 0.279,
          icrRate: 0,
          ppdPercent: 1.0,
          roundToTen: true,
          billOnKvah: true,
          goMSubsidyFixed: 6454.30, // GoM Vidarbha subsidy credit on the bill
          // Sep-2026 peak 197.4 kVA — enters at 75%: max(150.75, 148.05)=150.75
          manualRatchetDemandKva: [197.4],
        );

    setUp(AppConfig.reset);

    test('billing demand is 151 kVA — not the un-ratcheted 198', () {
      final b = calculateNov();
      // Recorded peak 85.55 vs floor max(0.75×201, 0.75×197.4)=150.75 → 151.
      expect(b.billingDemand, 151);
      // The old (buggy) path took the ratchet peak at full value → 198.
      expect(b.billingDemand, isNot(198));
      expect(b.billingDemand, lessThan(197.4));
    });

    test('reproduces the Nov-2026 line structure', () {
      final b = calculateNov();

      expect(b.totalUnits, closeTo(13986.5, 0.01)); // 2,797.30 × 5
      expect(b.powerFactor, closeTo(0.929, 0.001)); // 0.90 ≤ PF < 0.95

      // Energy 118,046.06, demand 98,150, FAC 6,293.93, wheeling 11,329.07.
      expect(b.energyCharges, closeTo(118046.06, 0.01));
      expect(b.demandCharges, closeTo(98150, 0.01));
      expect(b.facCharges, closeTo(6293.93, 0.01));
      expect(b.wheelingCharges, closeTo(11329.07, 0.01));

      // Tax on active energy (kWh): 2,599.40 × 5 × 0.279 = 3,626.16.
      expect(b.taxes, closeTo(3626.16, 0.01));
      expect(b.electricityDuty, 0); // HT exempt

      // Flat ₹/unit ToD: C −2.11 / D +2.11 → net rebate ≈ −15,986.
      expect(b.todCharges, closeTo(-15986.39, 0.5));

      // PF 0.929 sits inside the no-charge window (0.90 ≤ PF < 0.95).
      expect(b.pfRebate, 0);
      expect(b.pfSurcharge, 0);

      // GoM Vidarbha subsidy credit and the 1% PPD.
      expect(b.goMSubsidyFixed, closeTo(6454.30, 0.01));
      expect(b.ppdRebate, closeTo(2150.05, 0.5));
      expect(b.netBill, closeTo(215004.53, 0.5));

      // Payable columns floor to ₹10.
      expect(b.payableEarly, 212850);
      expect(b.payableAfterDpc, 215000);
      expect(b.payableAfterDpc % 10, 0);
      expect(b.payableEarly % 10, 0);
    });

    test('without a ratchet the 75%-of-contract floor still gives 151', () {
      final b = BillCalculator.calculate(
        logs: [novLog()],
        contractDemand: 201,
        energyRate: 8.44,
        demandRate: 650,
        facRate: 0.45,
        wheelingRate: 0.81,
        manualRatchetDemandKva: const [],
      );
      // max(85.55, 0.75×201 = 150.75) → 151
      expect(b.billingDemand, 151);
    });
  });
}
