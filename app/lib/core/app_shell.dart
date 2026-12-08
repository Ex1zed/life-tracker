import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/local/app_database.dart';
import '../data/providers.dart';
import '../data/notifications/reminder_scheduler.dart';
import '../features/checkin/checkin_providers.dart';
import '../features/checkin/checkin_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/insights/insights_screen.dart';
import '../features/settings/settings_providers.dart';
import '../features/sleep/sleep_screen.dart';
import 'dates.dart';

/// Root screen with bottom navigation between the four main tabs.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int _selectedIndex = 0;
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<ReminderDestination> _notificationTaps;

  // Order must match the destinations below.
  static const _screens = <Widget>[
    CheckinScreen(),
    SleepScreen(),
    DashboardScreen(),
    InsightsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _sync(); // right after sign-in or app start
    // The app came back from the background: catch up with the server.
    _lifecycle = AppLifecycleListener(onResume: _sync);
    _keepRemindersScheduled();
    _watchLauncherStatus();
    _notificationTaps = ref
        .read(reminderSchedulerProvider)
        .taps
        .listen(_openReminderDestination);
  }

  /// Fire and forget: the UI never waits for sync.
  void _sync() => unawaited(ref.read(syncServiceProvider).syncNow());

  /// Plans the evening reminder now and again whenever its time changes.
  /// select(): the listener runs only when eveningReminder itself changes,
  /// not on every settings update (e.g. a new bedtime).
  void _keepRemindersScheduled() {
    final scheduler = ref.read(reminderSchedulerProvider);
    ref.listenManual<int?>(
      settingsProvider.select((s) => s.value?.eveningReminder),
      (_, minutes) => unawaited(scheduler.scheduleEveningCheckin(minutes)),
      fireImmediately: true,
    );
    ref.listenManual<int?>(
      settingsProvider.select((s) => s.value?.morningReminder),
      (_, minutes) => unawaited(scheduler.scheduleMorningSleepRating(minutes)),
      fireImmediately: true,
    );
    ref.listenManual<(int, int)?>(
      settingsProvider.select((s) {
        final value = s.value;
        return value == null ? null : (value.bedtime, value.windDownMinutes);
      }),
      (_, times) => unawaited(scheduler.scheduleWindDown(times?.$1, times?.$2)),
      fireImmediately: true,
    );
  }

  void _watchLauncherStatus() {
    final launcher = ref.read(checkinLauncherProvider);
    if (!launcher.supported) return;
    ref.listenManual<AsyncValue<List<DailyCheckin>>>(
      recentCheckinsProvider,
      (_, state) {
        final data = state.asData;
        if (data == null) return;
        final today = toDateKey(ref.read(checkinRepositoryProvider).currentTime);
        final completed = data.value.any((entry) => entry.date == today);
        unawaited(launcher.update(completed ? today : null));
      },
      fireImmediately: true,
    );
  }

  /// A reminder was tapped: close pushed screens and open its tab.
  void _openReminderDestination(ReminderDestination destination) {
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(
      () => _selectedIndex = destination == ReminderDestination.sleep ? 1 : 0,
    );
  }

  @override
  void dispose() {
    _notificationTaps.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack keeps all tabs alive, so switching tabs doesn't reset them.
      body: IndexedStack(index: _selectedIndex, children: _screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) =>
            setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.today_outlined),
            selectedIcon: Icon(Icons.today),
            label: 'Сегодня',
          ),
          NavigationDestination(
            icon: Icon(Icons.bedtime_outlined),
            selectedIcon: Icon(Icons.bedtime),
            label: 'Сон',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'Дашборд',
          ),
          NavigationDestination(
            icon: Icon(Icons.lightbulb_outline),
            selectedIcon: Icon(Icons.lightbulb),
            label: 'Инсайты',
          ),
        ],
      ),
    );
  }
}
