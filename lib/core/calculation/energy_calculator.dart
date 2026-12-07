import 'dart:math';
import '../../domain/entities/energy_log_entity.dart';
import '../config/app_config.dart';
import '../config/tariff_presets.dart';
import '../constants/app_constants.dart';
import 'tod_calculator.dart';

class EnergyCalculator {
  EnergyCalculator._();

  static double calculatePowerFactor(double kwh, double kvah) {
    if (kvah <= 0 || kwh <= 0) return 0.000;
    return (kwh / kvah).clamp(0.000, 1.000);
  }

  /// Billing demand = max(recorded MD × MF, 0.75 × contract demand,
  /// 0.75 × highest billed demand of the preceding 11 months) — MSEDCL
  /// HT rule. The recorded demand is the only component taken at full
  /// value; the ratchet contributes at the 75% floor (using the full
  /// ratchet peak over-bills, e.g. 198 kVA instead of 151 kVA).
  static double calculateBillingDemand(
    double mdRecorded,
    double contractDemand, {
    double ratchetPeak = 0,
    double floorPercentOfContract =
        AppConstants.billingDemandFloorPercent,
    double floorPercentOfRatchet =
        AppConstants.billingDemandFloorPercentOfRatchet,
  }) {
    final floor = max(contractDemand * floorPercentOfContract,
        ratchetPeak * floorPercentOfRatchet);
    return max(mdRecorded, floor).ceilToDouble();
  }

  /// Energy charges with slab-wise official rates. [slabs] is a list of
  /// (upTo, rate) cumulative limits; when empty a flat rate applies.
  static double calculateSlabEnergy(
    double totalUnits,
    List<EnergySlab> slabs,
  ) {
    if (slabs.isEmpty) return 0;
    double remaining = totalUnits;
    double prevLimit = 0;
    double total = 0;
    for (final slab in slabs) {
      if (remaining <= 0) break;
      final width = slab.upTo - prevLimit;
      final take = min(remaining, width);
      total += take * slab.rate;
      remaining -= take;
      prevLimit = slab.upTo;
    }
    return total;
  }

  static double calculateEnergyCharges(double totalUnits, double rate) {
    return totalUnits * rate;
  }

  static double calculateDemandCharges(
    double billingDemand,
    double ratePerKva,
  ) {
    return billingDemand * ratePerKva;
  }

  static double calculateFac(double totalUnits, double ratePerUnit) {
    return totalUnits * ratePerUnit;
  }

  static double calculateWheelingCharges(
    double totalUnits,
    double ratePerUnit,
  ) {
    return totalUnits * ratePerUnit;
  }

  /// Electricity duty = flat per-unit charge × total units (NOT percentage).
  static double calculateElectricityDuty(double totalUnits, double perUnit) {
    return totalUnits * perUnit;
  }

  /// Tax = flat per-unit charge × total units (NOT percentage).
  static double calculateTaxes(double totalUnits, double perUnit) {
    return totalUnits * perUnit;
  }

  /// TOD charges: energy charges × (weighted average multiplier − 1).
  /// When all multipliers are 1.0, TOD charges = 0.
  static double calculateTodCharges(
    double energyCharges,
    List<double> multipliers,
  ) {
    if (multipliers.length != 4) return 0;
    final avg = multipliers.reduce((a, b) => a + b) / 4.0;
    if ((avg - 1.0).abs() < 0.0001) return 0;
    return energyCharges * (avg - 1.0);
  }

  static double calculatePfRebate(
    double energyCharges,
    double demandCharges,
    double powerFactor,
  ) {
    if (powerFactor >= AppConstants.pfRebateThreshold) {
      return (energyCharges + demandCharges) *
          AppConstants.pfRebatePercent /
          100;
    }
    return 0;
  }

  static double calculatePfSurcharge(
    double energyCharges,
    double demandCharges,
    double powerFactor,
  ) {
    if (powerFactor < AppConstants.pfSurchargeThreshold) {
      return (energyCharges + demandCharges) *
          AppConstants.pfSurchargePercent /
          100;
    }
    return 0;
  }

  static double calculateLoadFactor(double avgDemand, double peakDemand) {
    if (peakDemand <= 0) return 0;
    return (avgDemand / peakDemand).clamp(0.0, 1.0);
  }

  static double calculateAverageUnitCost(double netBill, double totalUnits) {
    if (totalUnits <= 0) return 0;
    return netBill / totalUnits;
  }

  /// Engine-consistent per-reading estimated bill: the reading's billing
  /// units split across ToD zones (slot engine) at the effective energy
  /// rate, plus the flat per-unit duty and tax. Demand/FAC etc. are monthly
  /// lines and are deliberately omitted for a single-reading estimate.
  static double calculatePerReadingBill(
    EnergyLogEntity log, {
    double? energyRate,
    double? dutyPerUnit,
    double? taxPerUnit,
    bool onKvah = AppConstants.billOnKvah,
  }) {
    final rate = energyRate ?? AppConfig.tariffPerUnit;
    final duty = dutyPerUnit ?? AppConfig.electricityDutyPerUnit;
    final tax = taxPerUnit ?? AppConfig.taxPerUnit;
    final units = (onKvah ? log.kvah : log.kwh) * log.multiplyingFactor;
    final zoneResult = TodCalculator.calculate(
      logs: [log],
      zoneShares: AppConfig.todZoneShares,
      winterZoneShares: AppConfig.todZoneSharesWinter,
      useWinter: AppConfig.useWinterTod,
      energyRatePerUnit: rate,
      onKvah: onKvah,
      flatRates: AppConfig.todFlatRates,
      useFlatRates: AppConfig.useFlatTodRates,
    );
    return units * (rate + duty + tax) + zoneResult.netCharges;
  }

  static double calculateTotalBill({
    required double energyCharges,
    required double demandCharges,
    required double facCharges,
    required double wheelingCharges,
    required double electricityDuty,
    required double taxes,
    double pfRebate = 0,
    double pfSurcharge = 0,
    double subsidy = 0,
    double todCharges = 0,
    double regionSubsidy = 0,
    double rebateSection106 = 0,
    double fixedCharge = 0,
    double icrRebate = 0,
    double lfIncentive = 0,
    double ppdRebate = 0,
    double bulkRebate = 0,
    double arrearsDpc = 0,
    double taxCollectionAtSource = 0,
    double goMSubsidyFixed = 0,
    double goMSubsidyTod = 0,
  }) {
    final subtotal = energyCharges +
        demandCharges +
        facCharges +
        wheelingCharges +
        todCharges +
        fixedCharge +
        arrearsDpc;
    final bill =
        subtotal + electricityDuty + taxes + pfSurcharge;
    return bill -
        pfRebate -
        subsidy -
        regionSubsidy -
        rebateSection106 -
        taxCollectionAtSource -
        goMSubsidyFixed -
        goMSubsidyTod -
        icrRebate -
        lfIncentive -
        ppdRebate -
        bulkRebate;
  }

  static double calculateBillHealthScore({
    required double powerFactor,
    required double loadFactor,
    required double billingDemand,
    required double contractDemand,
    required double pfSurcharge,
  }) {
    double score = 100;
    if (powerFactor < AppConstants.pfRebateThreshold) {
      score -= (AppConstants.pfRebateThreshold - powerFactor) * 100;
    }
    if (loadFactor < AppConstants.loadFactorThresholdGood) {
      score -= (AppConstants.loadFactorThresholdGood - loadFactor) * 50;
    }
    if (billingDemand > contractDemand) {
      score -= ((billingDemand - contractDemand) / contractDemand) * 30;
    }
    if (pfSurcharge > 0) score -= 15;
    return score.clamp(0, 100);
  }

  static double calculateEnergyScore({
    required double powerFactor,
    required double loadFactor,
    required double averageUnitCost,
  }) {
    double score = 100;
    if (powerFactor < AppConstants.pfRebateThreshold) score -= 20;
    if (loadFactor < AppConstants.loadFactorThresholdGood) score -= 15;
    score *= (1.0 / (1 + averageUnitCost * 0.001));
    return score.clamp(0, 100);
  }

  static double calculateDifference(double current, double previous) {
    return current - previous;
  }

  static double calculatePercentChange(double current, double previous) {
    if (previous == 0) return current > 0 ? 100 : 0;
    return ((current - previous) / previous.abs()) * 100;
  }
}
