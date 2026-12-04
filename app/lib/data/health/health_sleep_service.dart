import 'dart:io';

import 'package:health/health.dart';

import '../repositories/sleep_repository.dart';

enum HealthSleepImportResult { imported, alreadyImported, noData }

/// Reads time-in-bed intervals from Apple Health and stores the newest one.
class HealthSleepService {
  HealthSleepService(this._sleepRepository, {Health? health})
    : _health = health ?? Health();

  final SleepRepository _sleepRepository;
  final Health _health;
  Future<void>? _configuration;

  Future<HealthSleepImportResult> importLatestSleep() async {
    if (!Platform.isIOS) {
      throw UnsupportedError(
        'Apple Health import is available on iPhone only.',
      );
    }

    final configure = _configuration ??= _health.configure();
    await configure;

    const type = HealthDataType.SLEEP_IN_BED;
    final authorized = await _health.requestAuthorization(
      [type],
      permissions: const [HealthDataAccess.READ],
    );
    if (!authorized) {
      throw StateError('Не удалось запросить доступ к Apple Health.');
    }

    final now = DateTime.now();
    final points = await _health.getHealthDataFromTypes(
      types: const [type],
      startTime: now.subtract(const Duration(days: 30)),
      endTime: now,
      limit: 30,
    );
    final candidates =
        points
            .where(
              (point) =>
                  point.dateTo.isAfter(point.dateFrom) &&
                  !point.dateTo.isAfter(now),
            )
            .toList()
          ..sort((a, b) => b.dateTo.compareTo(a.dateTo));

    if (candidates.isEmpty) return HealthSleepImportResult.noData;

    final latest = candidates.first;
    final inserted = await _sleepRepository.importHealthEntry(
      sleepStart: latest.dateFrom,
      sleepEnd: latest.dateTo,
    );
    return inserted
        ? HealthSleepImportResult.imported
        : HealthSleepImportResult.alreadyImported;
  }
}
