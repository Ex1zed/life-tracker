import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/features/auth/auth_controller.dart';
import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:life_tracker/features/insights/weekly_report_cache.dart';

void main() {
  test('archive keeps one report per date range and clears at exit', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.writeSyncValue(AuthController.ownerKey, 'me');
    final cache = LocalWeeklyReportCache(db);
    SavedWeeklyReport entry(String start, String end, String label) =>
        SavedWeeklyReport(
          start: start,
          end: end,
          fingerprint: label,
          report: WeeklyReport(
            headline: label,
            recommendations: const ['Next'],
            modelUsed: false,
          ),
        );
    final recent = entry('2026-12-01', '2026-12-07', 'original');
    final older = entry('2026-11-24', '2026-11-30', 'older');
    expect(await cache.save(recent, owner: 'me'), isTrue);
    expect(await cache.save(older, owner: 'me'), isTrue);
    final replacement = entry(recent.start, recent.end, 'replacement');
    expect(await cache.save(replacement, owner: 'me'), isTrue);
    expect((await cache.watchArchive().first).map((r) => r.fingerprint), [
      'replacement',
      'older',
    ]);
    expect(
      (await cache.read(start: older.start, end: older.end))?.fingerprint,
      'older',
    );
    await db.clearAllData();
    expect(await cache.watchArchive().first, isEmpty);
  });

  test(
    'latest weekly report survives reopening SQLite and is wiped at logout',
    () async {
      final dir = await Directory.systemTemp.createTemp('life_tracker_report_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/tracker.sqlite');
      const saved = SavedWeeklyReport(
        start: '2026-12-01',
        end: '2026-12-07',
        fingerprint: 'test',
        report: WeeklyReport(
          headline: 'A report',
          recommendations: ['One', 'Two'],
          modelUsed: false,
          comparison: WeekComparison(3, 4, {
            'mood': (5, 6),
            'energy': (4, 7),
            'productivity': (4.5, 8),
          }),
          dayExample: 'A day',
          noteContext: 'Relevant excerpt',
        ),
      );
      final first = AppDatabase(NativeDatabase(file));
      try {
        final cache = LocalWeeklyReportCache(first);
        expect(await cache.save(saved, owner: null), isFalse);
        await first.writeSyncValue(AuthController.ownerKey, 'owner-a');
        expect(await cache.save(saved, owner: await cache.readOwner()), isTrue);
      } finally {
        await first.close();
      }

      final second = AppDatabase(NativeDatabase(file));
      try {
        final reopened = LocalWeeklyReportCache(second);
        expect((await reopened.read())?.toJson(), saved.toJson());
        await second.clearAllData();
        expect(await reopened.read(), isNull);
        await second.writeSyncValue(AuthController.ownerKey, 'owner-b');
        expect(await reopened.save(saved, owner: 'owner-a'), isFalse);
        expect(await reopened.read(), isNull);
      } finally {
        await second.close();
      }
    },
  );
}
