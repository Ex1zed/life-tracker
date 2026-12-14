import 'dart:convert' show jsonEncode;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/providers.dart';
import 'package:life_tracker/data/notifications/reminder_scheduler.dart';
import 'package:life_tracker/data/remote/token_storage.dart';
import 'package:life_tracker/data/repositories/auth_repository.dart';
import 'package:life_tracker/data/repositories/checkin_repository.dart';
import 'package:life_tracker/features/auth/auth_controller.dart';

import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:life_tracker/features/insights/weekly_report_cache.dart';

import '../helpers/fake_http.dart';

class _NoReminders extends Fake implements ReminderScheduler {
  @override
  Future<void> cancelAll() async {}
}

void main() {
  late AppDatabase db;
  late InMemoryTokenStorage tokens;
  late ProviderContainer container;

  // What the fake server answers; tests change these.
  var userId = 'user-a';
  var meStatus = 200;

  setUp(() {
    userId = 'user-a';
    meStatus = 200;
    db = AppDatabase(NativeDatabase.memory());
    tokens = InMemoryTokenStorage();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        tokenStorageProvider.overrideWithValue(tokens),
        reminderSchedulerProvider.overrideWithValue(_NoReminders()),
      ],
    );
    container.read(dioProvider).httpClientAdapter = FakeAdapter(
      (options) => switch (options.path) {
        '/auth/email/verify' => json({
          'access_token': 'token-$userId',
          'token_type': 'bearer',
        }, 200),
        '/me' => json({
          'id': userId,
          'email': 'egor@gmail.com',
          'created_at': '2026-11-23T00:00:00Z',
        }, meStatus),
        _ => json({'detail': 'Not found'}, 404),
      },
    );
    // Keep the controller alive between reads, like the auth gate does.
    container.listen(authControllerProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  bool? signedIn() => container.read(authControllerProvider).value;

  Future<void> signIn() async {
    await container.read(authControllerProvider.future);
    await container
        .read(authControllerProvider.notifier)
        .verifyCode('egor@gmail.com', '123456');
  }

  /// Lets stream listeners and the async work they start finish.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// The 30-day token ran out: the next authorized request gets 401.
  Future<void> expireSession() async {
    meStatus = 401;
    await expectLater(
      container.read(authRepositoryProvider).fetchMe(),
      throwsA(isA<AuthException>()),
    );
    await settle();
    meStatus = 200;
  }

  Future<void> addCheckin() =>
      CheckinRepository(db)
          .saveForDate(date: '2026-11-23', mood: 7, energy: 6, productivity: 8);

  Future<int> checkinCount() async =>
      (await db.select(db.dailyCheckins).get()).length;

  Future<void> addArchivedReports() async {
    const report = WeeklyReport(
      headline: 'Synthetic archived report',
      recommendations: ['Synthetic recommendation'],
      modelUsed: false,
    );
    final cache = LocalWeeklyReportCache(db);
    const saved = SavedWeeklyReport(
      start: '2026-11-17',
      end: '2026-11-23',
      fingerprint: 'new',
      report: report,
    );
    const legacy = SavedWeeklyReport(
      start: '2026-11-10',
      end: '2026-11-16',
      fingerprint: 'old',
      report: report,
    );
    await db.writeSyncValue(
      'insights_weekly_report_v1',
      jsonEncode(legacy.toJson()),
    );
    await db.writeSyncValue(
      AppDatabase.reportArchiveKey,
      jsonEncode([saved.toJson()]),
    );
    expect(await cache.watchArchive().first, hasLength(2));
  }

  test('sign-in remembers which account owns the local data', () async {
    await signIn();

    expect(signedIn(), isTrue);
    expect(await db.readSyncValue(AuthController.ownerKey), 'user-a');
  });

  test('expired session shows login but keeps local data', () async {
    await signIn();
    await addCheckin();

    await expireSession();

    expect(signedIn(), isFalse);
    expect(tokens.token, isNull);
    expect(await checkinCount(), 1);
  });

  test('the same account signing in again keeps unsent data', () async {
    await signIn();
    await addCheckin();
    await expireSession();

    await signIn();

    expect(signedIn(), isTrue);
    expect(await checkinCount(), 1);
  });

  test('another account signing in starts with a clean database', () async {
    await signIn();
    await addCheckin();
    await addArchivedReports();
    await expireSession();

    userId = 'user-b';
    await signIn();

    expect(await checkinCount(), 0);
    expect(await db.readSyncValue(AuthController.ownerKey), 'user-b');
    expect(await LocalWeeklyReportCache(db).watchArchive().first, isEmpty);
  });

  test(
    'sign-out migrates the old archive and restores it only for its owner',
    () async {
      await signIn();
      await addArchivedReports();

      await container.read(authControllerProvider.notifier).signOut();

      expect(await db.readSyncValue('insights_weekly_report_v1'), isNull);
      expect(await db.readSyncValue('insights_weekly_reports_v2'), isNull);
      final cache = LocalWeeklyReportCache(db);
      expect(await cache.watchArchive().first, isEmpty);

      userId = 'user-b';
      await signIn();
      expect(await cache.watchArchive().first, isEmpty);
      await container.read(authControllerProvider.notifier).signOut();

      userId = 'user-a';
      await signIn();
      expect(
        (await cache.watchArchive().first).map((report) => report.fingerprint),
        ['new', 'old'],
      );
    },
  );

  test('an unowned old archive is never assigned to a new login', () async {
    await db.writeSyncValue(AppDatabase.reportArchiveKey, '[]');
    await signIn();
    expect(await db.readSyncValue(AppDatabase.reportArchiveKey), isNull);
    expect(
      await db.readSyncValue('${AppDatabase.reportsPrefix}user-a'),
      isNull,
    );
  });

  test('if /me fails right after the code, no token is kept', () async {
    meStatus = 500;
    await container.read(authControllerProvider.future);

    await expectLater(
      container
          .read(authControllerProvider.notifier)
          .verifyCode('egor@gmail.com', '123456'),
      throwsA(isA<AuthException>()),
    );
    expect(tokens.token, isNull);
    expect(signedIn(), isFalse);
  });
}
