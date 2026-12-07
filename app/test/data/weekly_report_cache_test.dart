import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/features/auth/auth_controller.dart';
import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:life_tracker/features/insights/weekly_report_cache.dart';

void main() {
  test('legacy and separate reports survive reopening SQLite and are wiped at logout', () async {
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
        sleepGoalMinutes: 450,
        comparison: WeekComparison(3, 4, {
          'mood': (5, 6),
          'energy': (4, 7),
          'productivity': (4.5, 8),
        }),
        dayExample: 'A day',
        noteContext: 'Relevant excerpt',
      ),
    );
    final recent = SavedWeeklyReport(
      start: '2026-12-08',
      end: '2026-12-14',
      fingerprint: 'recent',
      report: saved.report,
    );
    final first = AppDatabase(NativeDatabase(file));
    try {
      final cache = LocalWeeklyReportCache(first);
      expect(await cache.save(saved, owner: null), isFalse);
      await first.writeSyncValue(AuthController.ownerKey, 'owner-a');
      await first.writeSyncValue(
        'insights_weekly_report_v1',
        jsonEncode(saved.toJson()),
      );
      expect(await cache.save(recent, owner: await cache.readOwner()), isTrue);
    } finally {
      await first.close();
    }

    final second = AppDatabase(NativeDatabase(file));
    try {
      final reopened = LocalWeeklyReportCache(second);
      Future<SavedWeeklyReport?> read(SavedWeeklyReport period) =>
          reopened.read(start: period.start, end: period.end);
      expect((await read(saved))?.toJson(), saved.toJson());
      expect((await read(recent))?.toJson(), recent.toJson());
      expect(
        (await reopened.watchArchive().first).map(
          (report) => report.fingerprint,
        ),
        ['recent', 'test'],
      );
      expect(await reopened.read(start: saved.start, end: recent.end), isNull);

      final replacement = SavedWeeklyReport(
        start: saved.start,
        end: saved.end,
        fingerprint: 'updated',
        report: saved.report,
      );
      expect(await reopened.save(replacement, owner: 'owner-a'), isTrue);
      expect((await read(saved))?.fingerprint, 'updated');
      expect((await read(recent))?.fingerprint, 'recent');
      expect(
        (await reopened.watchArchive().first).map(
          (report) => report.fingerprint,
        ),
        ['recent', 'updated'],
      );

      for (var i = 0; i < 14; i++) {
        final report = SavedWeeklyReport(
          start: '2026-11-${(i + 1).toString().padLeft(2, '0')}',
          end: '2026-11-${(i + 7).toString().padLeft(2, '0')}',
          fingerprint: 'new',
          report: saved.report,
        );
        expect(await reopened.save(report, owner: 'owner-a'), isTrue);
      }
      expect(await read(recent), isNull);
      expect((await read(saved))?.fingerprint, 'test'); // Legacy fallback.
      expect(await reopened.watchArchive().first, hasLength(15));
      await second.clearAllData();
      expect(await read(saved), isNull);
      await second.writeSyncValue(AuthController.ownerKey, 'owner-b');
      expect(await reopened.watchArchive().first, isEmpty);
      expect(await reopened.save(saved, owner: 'owner-a'), isFalse);
      expect(await read(saved), isNull);
    } finally {
      await second.close();
    }
  });
}
