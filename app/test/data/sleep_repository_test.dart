import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/local/tables.dart';
import 'package:life_tracker/data/remote/sleep_entry_dto.dart';
import 'package:life_tracker/data/repositories/sleep_repository.dart';

void main() {
  late AppDatabase db;
  late SleepRepository repo;
  var clock = DateTime.utc(2026, 12, 4, 9);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = SleepRepository(db, now: () => clock);
  });
  tearDown(() => db.close());

  final start = DateTime.utc(2026, 12, 3, 22);
  final end = DateTime.utc(2026, 12, 4, 6);

  test('saves a manual sleep entry as pending sync', () async {
    await repo.saveEntry(
      sleepStart: start,
      sleepEnd: end,
      source: SleepSource.manual,
      quality: 8,
      note: '  rested  ',
    );

    final row = (await db.select(db.sleepEntries).get()).single;
    expect(row.source, SleepSource.manual);
    expect(row.sleepStart, start);
    expect(row.sleepEnd, end);
    expect(row.quality, 8);
    expect(row.note, 'rested');
    expect(row.needsSync, isTrue);
  });

  test('Health import skips the same interval on a second import', () async {
    expect(
      await repo.importHealthEntry(sleepStart: start, sleepEnd: end),
      isTrue,
    );
    expect(
      await repo.importHealthEntry(sleepStart: start, sleepEnd: end),
      isFalse,
    );
    expect(await db.select(db.sleepEntries).get(), hasLength(1));
  });

  test('morning rating updates the row and marks it for sync', () async {
    await repo.saveEntry(
      sleepStart: start,
      sleepEnd: end,
      source: SleepSource.manual,
    );
    final row = (await db.select(db.sleepEntries).get()).single;
    await repo.markSynced([row]);

    clock = clock.add(const Duration(minutes: 1));
    await repo.saveQuality(id: row.id, quality: 9);

    final rated = (await db.select(db.sleepEntries).get()).single;
    expect(rated.quality, 9);
    expect(rated.updatedAt, clock);
    expect(rated.needsSync, isTrue);
  });

  test('rejects invalid intervals and ratings', () async {
    await expectLater(
      repo.saveEntry(
        sleepStart: end,
        sleepEnd: start,
        source: SleepSource.manual,
      ),
      throwsArgumentError,
    );
    await expectLater(
      repo.saveEntry(
        sleepStart: start,
        sleepEnd: end,
        source: SleepSource.manual,
        quality: 0,
      ),
      throwsArgumentError,
    );
  });

  test('applies a remote row as already synced', () async {
    final dto = SleepEntryDto(
      id: 'server-row',
      sleepStart: start,
      sleepEnd: end,
      source: SleepSource.health,
      quality: null,
      note: null,
      createdAt: start,
      updatedAt: end,
      deletedAt: null,
    );

    await repo.applyRemote([dto]);

    final row = (await db.select(db.sleepEntries).get()).single;
    expect(row.id, 'server-row');
    expect(row.source, SleepSource.health);
    expect(row.needsSync, isFalse);
  });
}
