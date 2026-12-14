import '../auth/account_mail_screen.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/sleep_goal.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import '../auth/auth_controller.dart';
import 'settings_providers.dart';
import 'theme_controller.dart';

/// "21:00" for 1260 minutes since midnight.
String formatMinutes(int minutes) {
  final h = (minutes ~/ 60).toString().padLeft(2, '0');
  final m = (minutes % 60).toString().padLeft(2, '0');
  return '$h:$m';
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  static const _defaultEveningReminder = 21 * 60;
  static const _defaultMorningReminder = 9 * 60;

  /// Shows a 24-hour time picker; returns minutes since midnight or null.
  Future<int?> _pickTime(int minutes) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    return picked == null ? null : picked.hour * 60 + picked.minute;
  }

  Future<void> _changeBedtime(UserSettings s) async {
    final minutes = await _pickTime(s.bedtime);
    if (minutes == null || !mounted) return;
    await ref.read(settingsRepositoryProvider).setBedtime(minutes);
  }

  Future<void> _changeSleepGoal(UserSettings settings) async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Цель сна'),
        children: [
          RadioGroup<int>(
            groupValue: settings.sleepGoalMinutes,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              children: [
                for (final minutes in sleepGoalOptions)
                  RadioListTile<int>(
                    value: minutes,
                    title: Text(formatSleepGoal(minutes)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (minutes == null || !mounted) return;
    await ref.read(settingsRepositoryProvider).setSleepGoalMinutes(minutes);
  }

  Future<void> _changeWindDown(UserSettings s) async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Подготовка ко сну'),
        children: [
          RadioGroup<int>(
            groupValue: s.windDownMinutes,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in [30, 60, 90, 120, 180])
                  RadioListTile<int>(
                    value: option,
                    title: Text(_formatDuration(option)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (minutes == null || !mounted) return;
    await ref.read(settingsRepositoryProvider).setWindDownMinutes(minutes);
  }

  static String _formatDuration(int minutes) =>
      minutes % 60 == 0 ? '${minutes ~/ 60} ч' : '$minutes мин';

  Future<void> _changeEveningTime(UserSettings s) async {
    final minutes = await _pickTime(
      s.eveningReminder ?? _defaultEveningReminder,
    );
    if (minutes == null || !mounted) return;
    await ref.read(settingsRepositoryProvider).setEveningReminder(minutes);
  }

  Future<void> _toggleEvening(bool on) => ref
      .read(settingsRepositoryProvider)
      .setEveningReminder(on ? _defaultEveningReminder : null);

  Future<void> _changeMorningTime(UserSettings s) async {
    final minutes = await _pickTime(
      s.morningReminder ?? _defaultMorningReminder,
    );
    if (minutes == null || !mounted) return;
    await ref.read(settingsRepositoryProvider).setMorningReminder(minutes);
  }

  Future<void> _toggleMorning(bool on) => ref
      .read(settingsRepositoryProvider)
      .setMorningReminder(on ? _defaultMorningReminder : null);

  Future<void> _confirmSignOut() async {
    final confirmed = await _ask(
      title: 'Выйти из аккаунта?',
      text:
          'Приложение попробует отправить записи на сервер. '
          'Записи на устройстве будут очищены. '
          'Сохранённые отчёты останутся доступны этому аккаунту.',
    );
    if (confirmed != true || !mounted) return;

    // Upload everything first: sign-out wipes the local database.
    await ref.read(syncServiceProvider).syncNow();
    if (!mounted) return;
    final unsent = await ref.read(appDatabaseProvider).pendingEntryCount();
    if (!mounted) return;

    if (unsent > 0) {
      final force = await _ask(
        title: 'Не всё отправлено',
        text:
            'Неотправленные записи ($unsent) будут потеряны. Выйти всё равно?',
      );
      if (force != true || !mounted) return;
    }

    // Take the notifier before leaving: after popUntil this screen is gone
    // and its ref can't be used anymore.
    final auth = ref.read(authControllerProvider.notifier);
    // Close Settings, otherwise it would stay on top of the login screen.
    Navigator.of(context).popUntil((route) => route.isFirst);
    await auth.signOut();
  }

  Future<bool?> _ask({required String title, required String text}) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final email = ref.watch(myEmailProvider);
    final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: settings.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Ошибка: $e')),
        data: (s) {
          // Wind-down starts this many minutes before bedtime (wraps midnight).
          final windDownStart = (s.bedtime - s.windDownMinutes) % (24 * 60);
          final evening = s.eveningReminder;
          final morning = s.morningReminder;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              const _SectionHeader('Аккаунт'),
              if (email.hasValue && email.value == null)
                ListTile(
                  leading: const Icon(Icons.mark_email_unread_outlined),
                  title: const Text('Подтвердить почту'),
                  subtitle: const Text(
                    'Для восстановления пароля и отправки сводок',
                  ),
                  onTap: () async {
                    final confirmed = await Navigator.of(context).push<bool>(
                      MaterialPageRoute<bool>(
                        builder: (_) => const AccountMailScreen(),
                      ),
                    );
                    if (mounted && confirmed == true) {
                      ref.invalidate(myEmailProvider);
                    }
                  },
                ),

              Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(
                    email.when(
                      data: (value) => value ?? 'Почта не подтверждена',
                      error: (_, _) => 'Нет связи с сервером',
                      loading: () => 'Загрузка…',
                    ),
                  ),
                ),
              ),
              const _SectionHeader('Оформление'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SegmentedButton<ThemeMode>(
                    expandedInsets: EdgeInsets.zero, // stretch to card width
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        icon: Icon(Icons.brightness_auto_outlined),
                        label: Text('Система'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        icon: Icon(Icons.light_mode_outlined),
                        label: Text('Светлая'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        icon: Icon(Icons.dark_mode_outlined),
                        label: Text('Тёмная'),
                      ),
                    ],
                    selected: {themeMode},
                    onSelectionChanged: (selection) => ref
                        .read(themeModeProvider.notifier)
                        .setMode(selection.first),
                  ),
                ),
              ),
              const _SectionHeader('Сон'),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.flag_outlined),
                      title: const Text('Цель сна'),
                      trailing: Text(
                        formatSleepGoal(s.sleepGoalMinutes),
                        style: theme.textTheme.titleMedium,
                      ),
                      onTap: () => _changeSleepGoal(s),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      leading: const Icon(Icons.bedtime_outlined),
                      title: const Text('Время отбоя'),
                      subtitle: Text(
                        'Подготовка ко сну — с ${formatMinutes(windDownStart)}',
                      ),
                      trailing: Text(
                        formatMinutes(s.bedtime),
                        style: theme.textTheme.titleMedium,
                      ),
                      onTap: () => _changeBedtime(s),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      leading: const SizedBox(width: 24),
                      title: const Text('Длительность подготовки'),
                      trailing: Text(
                        _formatDuration(s.windDownMinutes),
                        style: theme.textTheme.titleMedium,
                      ),
                      onTap: () => _changeWindDown(s),
                    ),
                  ],
                ),
              ),
              const _SectionHeader('Напоминания'),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.wb_sunny_outlined),
                      title: const Text('Оценка сна утром'),
                      subtitle: Text(
                        morning == null
                            ? 'Выключено'
                            : 'Каждый день в ${formatMinutes(morning)}',
                      ),
                      value: morning != null,
                      onChanged: _toggleMorning,
                    ),
                    if (morning != null) ...[
                      const Divider(indent: 16, endIndent: 16),
                      ListTile(
                        leading: const SizedBox(width: 24),
                        title: const Text('Время оценки сна'),
                        trailing: Text(
                          formatMinutes(morning),
                          style: theme.textTheme.titleMedium,
                        ),
                        onTap: () => _changeMorningTime(s),
                      ),
                    ],
                    const Divider(indent: 16, endIndent: 16),
                    SwitchListTile(
                      secondary: const Icon(Icons.notifications_outlined),
                      title: const Text('Вечерний чек-ин'),
                      subtitle: Text(
                        evening == null
                            ? 'Выключено'
                            : 'Каждый день в ${formatMinutes(evening)}',
                      ),
                      value: evening != null,
                      onChanged: _toggleEvening,
                    ),
                    if (evening != null) ...[
                      const Divider(indent: 16, endIndent: 16),
                      ListTile(
                        leading: const SizedBox(width: 24), // align with icons
                        title: const Text('Время напоминания'),
                        trailing: Text(
                          formatMinutes(evening),
                          style: theme.textTheme.titleMedium,
                        ),
                        onTap: () => _changeEveningTime(s),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: Icon(Icons.logout, color: theme.colorScheme.error),
                  title: Text(
                    'Выйти из аккаунта',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  onTap: _confirmSignOut,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Small colored title above a group of settings.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}
