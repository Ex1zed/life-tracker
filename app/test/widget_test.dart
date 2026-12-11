import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show Scrollable, SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/local/app_preferences.dart';
import 'package:life_tracker/data/local/tables.dart';
import 'package:life_tracker/data/repositories/settings_repository.dart';
import 'package:life_tracker/data/repositories/checkin_repository.dart';
import 'package:life_tracker/data/repositories/sleep_repository.dart';
import 'package:life_tracker/data/notifications/reminder_scheduler.dart';
import 'package:life_tracker/data/providers.dart';
import 'package:life_tracker/data/remote/token_storage.dart';
import 'package:life_tracker/data/sync/sync_service.dart';
import 'package:life_tracker/features/checkin/checkin_providers.dart';
import 'package:life_tracker/features/dashboard/dashboard_providers.dart';
import 'package:life_tracker/features/insights/insight_week.dart';
import 'package:life_tracker/features/settings/settings_providers.dart';
import 'package:life_tracker/features/sleep/sleep_providers.dart';
import 'package:life_tracker/main.dart';

class _NoCheckinStream extends CheckinRepository {
  _NoCheckinStream(super.db);

  @override
  Stream<DailyCheckin?> watchForDate(String date) => Stream.value(null);
}

/// Sync that does nothing: widget tests have no server.
class _NoSync implements SyncService {
  @override
  Future<bool> syncNow() async => true;
}

/// Reminders that do nothing: widget tests have no notification system.
class _NoReminders implements ReminderScheduler {
  @override
  Stream<ReminderDestination> get taps => const Stream.empty();

  @override
  Future<void> scheduleEveningCheckin(int? minutes) async {}

  @override
  Future<void> scheduleMorningSleepRating(int? minutes) async {}

  @override
  Future<void> scheduleWindDown(
    int? bedtimeMinutes,
    int? windDownMinutes,
  ) async {}

  @override
  Future<void> cancelAll() async {}
}

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  /// The real app with a memory DB, a memory token store and no network.
  ProviderScope app({
    String? token,
    UserSettings? settings,
    bool liveSettings = false,
  }) => ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      checkinRepositoryProvider.overrideWithValue(_NoCheckinStream(db)),
      appPreferencesProvider.overrideWithValue(InMemoryAppPreferences()),
      tokenStorageProvider.overrideWithValue(
        InMemoryTokenStorage()..token = token,
      ),
      syncServiceProvider.overrideWithValue(_NoSync()),
      reminderSchedulerProvider.overrideWithValue(_NoReminders()),
      // Drift watch() streams leave timers behind in widget tests,
      // so streams are replaced with simple ones.
      recentCheckinsProvider.overrideWith(
        (ref) => Stream.value(const <DailyCheckin>[]),
      ),
      dashboardCheckinsProvider.overrideWith(
        (ref) => Stream.value(const <DailyCheckin>[]),
      ),
      insightsSleepProvider.overrideWith(
        (ref, _) => Stream.value(const <SleepEntry>[]),
      ),
      sleepEntriesProvider.overrideWith(
        (ref) => Stream.value(const <SleepEntry>[]),
      ),
      if (!liveSettings)
        settingsProvider.overrideWith(
          (ref) =>
              settings == null ? const Stream.empty() : Stream.value(settings),
        ),
      myEmailProvider.overrideWith((ref) async => 'test@example.com'),
    ],
    child: const LifeTrackerApp(),
  );

  testWidgets('registration and password sign-in expose different fields', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Создать аккаунт'));
    await tester.pumpAndSettle();
    expect(find.text('Ник'), findsOneWidget);
    expect(find.text('Почта'), findsOneWidget);
    expect(find.text('Пароль'), findsOneWidget);
    await tester.tap(find.text('Уже есть аккаунт'));
    await tester.pumpAndSettle();
    expect(find.text('Вход по нику'), findsOneWidget);
    expect(find.text('Почта'), findsNothing);
    expect(find.text('Пароль'), findsOneWidget);
  });

  testWidgets('signed-in user sees the four tabs', (tester) async {
    await tester.pumpWidget(app(token: 'test-token'));
    await tester.pump(); // let the gate read the token

    expect(find.text('Сегодня'), findsWidgets);
    expect(find.text('Сон'), findsOneWidget);
    expect(find.text('Дашборд'), findsWidgets); // tab label + screen title
    expect(find.text('Инсайты'), findsOneWidget);
  });

  testWidgets('canceling sign-out keeps the only unsent sleep entry', (
    tester,
  ) async {
    final settings = await tester.runAsync(() async {
      await SleepRepository(db).saveEntry(
        sleepStart: DateTime.utc(2026, 12, 3, 22),
        sleepEnd: DateTime.utc(2026, 12, 4, 6),
        source: SleepSource.manual,
      );
      return SettingsRepository(db).get();
    });
    await tester.pumpWidget(app(token: 'test-token', settings: settings));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    final signOut = find.text('Выйти из аккаунта');
    await tester.scrollUntilVisible(
      signOut,
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(signOut);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выйти'));
    await tester.pumpAndSettle();
    expect(find.textContaining('записи (1)'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(find.text('Настройки'), findsOneWidget);
    expect(await db.pendingEntryCount(), 1);
  });

  testWidgets('sets the sleep goal in Settings and opens Insights', (
    tester,
  ) async {
    await tester.runAsync(() => SettingsRepository(db).get());
    await tester.pumpWidget(app(token: 'test-token', liveSettings: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    final tile = find.text('Цель сна');
    await tester.ensureVisible(tile);
    expect(find.text('8 ч'), findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final choice = find.text('7 ч 30 мин');
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(find.text('7 ч 30 мин'), findsOneWidget);
    expect((await SettingsRepository(db).get()).sleepGoalMinutes, 450);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Инсайты').last);
    await tester.pumpAndSettle();
    expect(find.text('Итоги недели'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('signed-out user sees the login screen', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();

    expect(find.text('Вход по почте'), findsOneWidget);
    expect(find.text('Получить код'), findsOneWidget);
    expect(find.text('Сон'), findsNothing);
  });

  testWidgets('login asks for an email before calling the server', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.pump();

    await tester.tap(find.text('Получить код'));
    await tester.pump();

    expect(find.textContaining('Введи почту'), findsOneWidget);
    expect(find.text('Введи код'), findsNothing); // still on the first step
  });
}
