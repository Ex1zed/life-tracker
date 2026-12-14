import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show Scrollable, Size, SizedBox;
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
import 'package:material_ui/material_ui.dart' show TextField;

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
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('Создать аккаунт'), findsOneWidget);
    expect(find.text('Логин'), findsOneWidget);
    expect(find.text('Почта'), findsOneWidget);
    expect(find.text('Пароль'), findsOneWidget);
    expect(find.text('Повторите пароль'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'test@example.org');
    await tester.enterText(find.byType(TextField).at(1), 'test_user');
    await tester.enterText(find.byType(TextField).at(2), 'long-test-password');
    await tester.enterText(find.byType(TextField).at(3), 'different-password');
    final register = find.text('Зарегистрироваться');
    await tester.ensureVisible(register);
    await tester.tap(register);
    await tester.pumpAndSettle();
    expect(find.text('Пароли не совпадают.'), findsOneWidget);
    final login = find.text('Уже есть аккаунт? Войти');
    await tester.ensureVisible(login);
    await tester.tap(login);
    await tester.pumpAndSettle();
    expect(find.text('Вход'), findsOneWidget);
    expect(find.text('Забыли пароль?'), findsOneWidget);
    expect(find.text('Почта'), findsNothing);
    expect(find.text('Пароль'), findsOneWidget);
  });

  testWidgets('password help, email sign-in and registration are ordered', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final loginLink = find.text('Уже есть аккаунт? Войти');
    await tester.ensureVisible(loginLink);
    await tester.tap(loginLink);
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(320, 700));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await tester.pumpAndSettle();

    final recovery = find.text('Забыли пароль?');
    final password = find.text('Пароль');
    final login = find.text('Войти');
    final emailLogin = find.text('Войти по коду из письма');
    final register = find.text('Создать аккаунт');
    expect(
      tester.getTopLeft(password).dy,
      lessThan(tester.getTopLeft(recovery).dy),
    );
    expect(
      tester.getTopLeft(recovery).dy,
      lessThan(tester.getTopLeft(login).dy),
    );
    expect(
      tester.getTopLeft(login).dy,
      lessThan(tester.getTopLeft(emailLogin).dy),
    );
    expect(
      tester.getTopLeft(emailLogin).dy,
      lessThan(tester.getTopLeft(register).dy),
    );
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(recovery);
    await tester.tap(recovery);
    await tester.pumpAndSettle();
    expect(find.text('Восстановление пароля'), findsOneWidget);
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
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Инсайты').last);
    await tester.pumpAndSettle();
    expect(find.text('Итоги недели'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('signed-out user sees registration first', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();

    expect(find.text('Создать аккаунт'), findsOneWidget);
    expect(find.text('Получить код'), findsNothing);
    expect(find.text('Сон'), findsNothing);
  });

  testWidgets('login asks for an email before calling the server', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app());
    await tester.pump();

    final login = find.text('Уже есть аккаунт? Войти');
    await tester.ensureVisible(login);
    await tester.tap(login);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Войти по коду из письма'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Получить код'));
    await tester.pump();

    expect(find.textContaining('Введите адрес почты'), findsOneWidget);
    expect(find.text('Введите код'), findsNothing); // still on the first step
  });
}
