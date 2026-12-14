import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [SleepEntries, DailyCheckins, Settings, SyncState])
class AppDatabase extends _$AppDatabase {
  /// Pass an executor in tests (in-memory DB); the app uses a file on disk.
  AppDatabase([QueryExecutor? executor])
      : super(executor ?? driftDatabase(name: 'life_tracker'));

  /// Bump on every schema change and add a step to [migration].
  /// v1: initial tables. v2: needsSync flag + sync_state table.
  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        // Fresh install: create everything at the latest version.
        onCreate: (m) => m.createAll(),
        // Existing install: bring the old database up step by step.
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(sleepEntries, sleepEntries.needsSync);
            await m.addColumn(dailyCheckins, dailyCheckins.needsSync);
            await m.addColumn(settings, settings.needsSync);
            await m.createTable(syncState);
          }
        },
      );

  /// Reads a sync bookkeeping value, e.g. the pull cursor.
  Future<String?> readSyncValue(String name) async {
    final row = await (select(syncState)..where((t) => t.name.equals(name)))
        .getSingleOrNull();
    return row?.value;
  }

  /// Saves a sync bookkeeping value, replacing the old one.
  Future<void> writeSyncValue(String name, String value) =>
      into(syncState).insertOnConflictUpdate(
        SyncStateCompanion.insert(name: name, value: value),
      );

  /// Changes that would be lost if the user signed out now.
  Future<int> pendingEntryCount() => transaction(() async {
        final checkins = await dailyCheckins
            .count(where: (row) => row.needsSync)
            .getSingle();
        final sleep = await sleepEntries
            .count(where: (row) => row.needsSync)
            .getSingle();
        return checkins + sleep;
      });

  static const ownerKey = 'owner_user_id';
  static const reportArchiveKey = 'insights_weekly_reports_v2';
  static const legacyReportKey = 'insights_weekly_report_v1';
  static const reportArchivePrefix = 'insights.archive.';
  static const reportsPrefix = '${reportArchivePrefix}v2.';
  static const legacyReportPrefix = '${reportArchivePrefix}v1.';

  /// Adopt old cache rows only for the owner recorded alongside them.
  Future<void> scopeReportArchive() => transaction(() async {
    final owner = await readSyncValue(ownerKey);
    for (final (oldKey, prefix) in [
      (reportArchiveKey, reportsPrefix),
      (legacyReportKey, legacyReportPrefix),
    ]) {
      final value = await readSyncValue(oldKey);
      if (value == null) continue;
      if (owner != null && await readSyncValue('$prefix$owner') == null) {
        await writeSyncValue('$prefix$owner', value);
      }
      await (delete(syncState)..where((row) => row.name.equals(oldKey))).go();
    }
  });

  /// End the active account's session while retaining its private report cache.
  Future<void> clearActiveAccountData() => transaction(() async {
    await scopeReportArchive();
    await delete(dailyCheckins).go();
    await delete(sleepEntries).go();
    await delete(settings).go();
    await (delete(
      syncState,
    )..where((row) => row.name.like('$reportArchivePrefix%').not())).go();
  });

  /// Deletes all local data, including every account’s report archive.
  Future<void> clearAllData() => transaction(() async {
    for (final table in allTables) {
      await delete(table).go();
    }
  });
}
