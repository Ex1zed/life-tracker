import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config.dart';
import 'health/health_sleep_service.dart';
import 'home_widget/checkin_launcher.dart';
import 'local/app_database.dart';
import 'local/app_preferences.dart';
import 'notifications/reminder_scheduler.dart';
import 'remote/session_events.dart';
import 'remote/sync_api.dart';
import 'remote/token_storage.dart';
import 'repositories/auth_repository.dart';
import 'repositories/checkin_repository.dart';
import 'repositories/settings_repository.dart';
import 'repositories/sleep_repository.dart';
import 'sync/sync_service.dart';

/// One database instance for the whole app, closed when the app shuts down.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

/// Device-only settings (theme); replaced by the in-memory version in tests.
final appPreferencesProvider = Provider<AppPreferences>(
  (ref) => SharedAppPreferences(),
);

final checkinRepositoryProvider = Provider<CheckinRepository>(
  (ref) => CheckinRepository(ref.watch(appDatabaseProvider)),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(appDatabaseProvider)),
);

final sleepRepositoryProvider = Provider<SleepRepository>(
  (ref) => SleepRepository(ref.watch(appDatabaseProvider)),
);

final healthSleepServiceProvider = Provider<HealthSleepService>(
  (ref) => HealthSleepService(ref.watch(sleepRepositoryProvider)),
);

/// Local notifications; replaced by a fake in widget tests.
final reminderSchedulerProvider = Provider<ReminderScheduler>(
  (ref) => LocalReminderScheduler(),
);

final checkinLauncherProvider = Provider<CheckinLauncher>(
  (ref) => const CheckinLauncher(),
);

final tokenStorageProvider = Provider<TokenStorage>(
  (ref) => SecureTokenStorage(),
);

/// Fires when the server rejects our token; AuthController listens.
final sessionEventsProvider = Provider<SessionEvents>((ref) {
  final events = SessionEvents();
  ref.onDispose(events.close);
  return events;
});

/// HTTP client for our API. Adds the access token to every request
/// and reports a rejected token.
final dioProvider = Provider<Dio>((ref) {
  final tokens = ref.watch(tokenStorageProvider);
  final events = ref.watch(sessionEventsProvider);
  final dio = Dio(
    BaseOptions(
      baseUrl: apiBaseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ),
  );
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        final token = await tokens.read();
        if (token != null) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        handler.next(options);
      },
      onError: (error, handler) {
        // 401 on a request that carried a token: the token expired
        // (30 days) or its user no longer exists. Login requests carry
        // no token, so a wrong code there never counts as expiry.
        final sentToken = error.requestOptions.headers.containsKey(
          'Authorization',
        );
        if (error.response?.statusCode == 401 && sentToken) {
          events.reportExpired();
        }
        handler.next(error); // the caller still gets its error as before
      },
    ),
  );
  return dio;
});

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) =>
      AuthRepository(ref.watch(dioProvider), ref.watch(tokenStorageProvider)),
);

final syncApiProvider = Provider<SyncApi>(
  (ref) => SyncApi(ref.watch(dioProvider)),
);

/// A single SyncService for the app, so "one sync at a time" works.
final syncServiceProvider = Provider<SyncService>(
  (ref) => SyncService(
    api: ref.watch(syncApiProvider),
    checkins: ref.watch(checkinRepositoryProvider),
    sleepEntries: ref.watch(sleepRepositoryProvider),
    db: ref.watch(appDatabaseProvider),
  ),
);
