import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../local/app_database.dart';
import '../local/tables.dart';
import '../remote/sleep_entry_dto.dart';

/// All reads and writes of sleep entries go through here, never from the UI.
class SleepRepository {
  SleepRepository(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _now;

  static const _uuid = Uuid();

  /// Recent sleep entries, newest first. The stream emits again on each change.
  Stream<List<SleepEntry>> watchRecent({int limit = 7}) {
    final query = _db.select(_db.sleepEntries)
      ..where((entry) => entry.deletedAt.isNull())
      ..orderBy([(entry) => OrderingTerm.desc(entry.sleepEnd)])
      ..limit(limit);
    return query.watch();
  }

  /// All sleep intervals ending in the week, including when a day has naps.
  Stream<List<SleepEntry>> watchSince(DateTime localStart) {
    final query = _db.select(_db.sleepEntries)
      ..where(
        (entry) =>
            entry.deletedAt.isNull() &
            entry.sleepEnd.isBiggerOrEqualValue(localStart.toUtc()),
      )
      ..orderBy([(entry) => OrderingTerm.desc(entry.sleepEnd)]);
    return query.watch();
  }

  /// Creates a local entry. Times are stored in UTC; a morning rating is
  /// optional because Health data can arrive before the user rates the night.
  Future<void> saveEntry({
    required DateTime sleepStart,
    required DateTime sleepEnd,
    required SleepSource source,
    int? quality,
    String? note,
  }) async {
    if (!sleepEnd.isAfter(sleepStart)) {
      throw ArgumentError.value(
        sleepEnd,
        'sleepEnd',
        'Sleep end must be later than sleep start.',
      );
    }
    if (quality != null && (quality < 1 || quality > 10)) {
      throw ArgumentError.value(quality, 'quality', 'Must be from 1 to 10.');
    }

    final now = _now().toUtc();
    final trimmedNote = note?.trim();
    final cleanNote = (trimmedNote == null || trimmedNote.isEmpty)
        ? null
        : trimmedNote;

    await _db
        .into(_db.sleepEntries)
        .insert(
          SleepEntriesCompanion.insert(
            id: _uuid.v4(),
            createdAt: now,
            updatedAt: now,
            sleepStart: sleepStart.toUtc(),
            sleepEnd: sleepEnd.toUtc(),
            source: source,
            quality: Value(quality),
            note: Value(cleanNote),
            needsSync: const Value(true),
          ),
        );
  }

  /// Stores a HealthKit interval once, even if the user imports it again.
  Future<bool> importHealthEntry({
    required DateTime sleepStart,
    required DateTime sleepEnd,
  }) async {
    if (!sleepEnd.isAfter(sleepStart)) {
      throw ArgumentError.value(
        sleepEnd,
        'sleepEnd',
        'Sleep end must be later than sleep start.',
      );
    }
    final startUtc = sleepStart.toUtc();
    final endUtc = sleepEnd.toUtc();
    return _db.transaction(() async {
      final existing =
          await (_db.select(_db.sleepEntries)..where(
                (entry) =>
                    entry.source.equalsValue(SleepSource.health) &
                    entry.sleepStart.equals(startUtc) &
                    entry.sleepEnd.equals(endUtc) &
                    entry.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (existing != null) return false;

      final now = _now().toUtc();
      await _db
          .into(_db.sleepEntries)
          .insert(
            SleepEntriesCompanion.insert(
              id: _uuid.v4(),
              createdAt: now,
              updatedAt: now,
              sleepStart: startUtc,
              sleepEnd: endUtc,
              source: SleepSource.health,
              needsSync: const Value(true),
            ),
          );
      return true;
    });
  }

  /// Sleep rows with local changes the server has not accepted yet.
  Future<List<SleepEntry>> pendingSync() =>
      (_db.select(_db.sleepEntries)..where((entry) => entry.needsSync)).get();

  /// Clears the sync flag only if the row was not edited during the push.
  Future<void> markSynced(List<SleepEntry> pushed) => _db.transaction(() async {
    for (final row in pushed) {
      await (_db.update(_db.sleepEntries)..where(
            (entry) =>
                entry.id.equals(row.id) & entry.updatedAt.equals(row.updatedAt),
          ))
          .write(const SleepEntriesCompanion(needsSync: Value(false)));
    }
  });

  /// Applies server rows by id, preserving a newer unsent local change.
  Future<void> applyRemote(List<SleepEntryDto> items) =>
      _db.transaction(() async {
        for (final remote in items) {
          final local = await (_db.select(
            _db.sleepEntries,
          )..where((entry) => entry.id.equals(remote.id))).getSingleOrNull();
          if (local != null &&
              local.needsSync &&
              local.updatedAt.isAfter(remote.updatedAt)) {
            continue;
          }

          final row = SleepEntriesCompanion(
            id: Value(remote.id),
            sleepStart: Value(remote.sleepStart),
            sleepEnd: Value(remote.sleepEnd),
            source: Value(remote.source),
            quality: Value(remote.quality),
            note: Value(remote.note),
            createdAt: Value(remote.createdAt),
            updatedAt: Value(remote.updatedAt),
            deletedAt: Value(remote.deletedAt),
            needsSync: const Value(false),
          );

          if (local == null) {
            await _db.into(_db.sleepEntries).insert(row);
          } else {
            await (_db.update(
              _db.sleepEntries,
            )..where((entry) => entry.id.equals(remote.id))).write(row);
          }
        }
      });

  /// Adds or changes the morning rating and marks the row for later sync.
  Future<void> saveQuality({required String id, required int quality}) async {
    if (quality < 1 || quality > 10) {
      throw ArgumentError.value(quality, 'quality', 'Must be from 1 to 10.');
    }

    final updated =
        await (_db.update(
              _db.sleepEntries,
            )..where((entry) => entry.id.equals(id) & entry.deletedAt.isNull()))
            .write(
              SleepEntriesCompanion(
                quality: Value(quality),
                updatedAt: Value(_now().toUtc()),
                needsSync: const Value(true),
              ),
            );

    if (updated == 0) {
      throw StateError('Sleep entry not found.');
    }
  }
}
