import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/theme.dart';
import '../../data/local/app_database.dart';
import '../../data/local/tables.dart';
import '../../data/providers.dart';
import '../../data/health/health_sleep_service.dart';
import '../checkin/score_row.dart';
import 'sleep_providers.dart';

class SleepScreen extends ConsumerWidget {
  const SleepScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(sleepEntriesProvider);
    final colors = AppColors.of(context);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            const Text(
              'Сон',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Время сна и оценка качества',
              style: TextStyle(fontSize: 14, color: colors.muted),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _addSleepEntry(context, ref),
              icon: const Icon(Icons.add),
              label: const Text('Добавить сон вручную'),
            ),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) ...[
              const SizedBox(height: 8),
              const _AppleHealthImportButton(),
            ],
            const SizedBox(height: 16),
            entries.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, _) => Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Не удалось загрузить записи: $error'),
                ),
              ),
              data: (items) => items.isEmpty
                  ? const _EmptySleepState()
                  : Column(
                      children: [
                        for (final entry in items) ...[
                          _SleepEntryCard(
                            entry: entry,
                            onRate: () => _rateEntry(context, ref, entry),
                          ),
                          const SizedBox(height: 12),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addSleepEntry(BuildContext context, WidgetRef ref) async {
    final now = DateTime.now();
    final period = await showDialog<_SleepPeriod>(
      context: context,
      builder: (context) => _AddSleepDialog(
        initialStart: now.subtract(const Duration(hours: 8)),
        initialEnd: now,
      ),
    );
    if (period == null || !context.mounted) return;

    try {
      await ref
          .read(sleepRepositoryProvider)
          .saveEntry(
            sleepStart: period.start,
            sleepEnd: period.end,
            source: SleepSource.manual,
          );
      unawaited(ref.read(syncServiceProvider).syncNow());
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Запись сна сохранена')));
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Не удалось сохранить: $error')));
    }
  }

  Future<void> _rateEntry(
    BuildContext context,
    WidgetRef ref,
    SleepEntry entry,
  ) async {
    final quality = await showDialog<int>(
      context: context,
      builder: (context) =>
          _SleepRatingDialog(initialValue: entry.quality ?? 5),
    );
    if (quality == null || !context.mounted) return;

    try {
      await ref
          .read(sleepRepositoryProvider)
          .saveQuality(id: entry.id, quality: quality);
      unawaited(ref.read(syncServiceProvider).syncNow());
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Оценка сна сохранена')));
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось сохранить оценку: $error')),
      );
    }
  }
}

class _AppleHealthImportButton extends ConsumerStatefulWidget {
  const _AppleHealthImportButton();

  @override
  ConsumerState<_AppleHealthImportButton> createState() =>
      _AppleHealthImportButtonState();
}

class _AppleHealthImportButtonState
    extends ConsumerState<_AppleHealthImportButton> {
  bool _importing = false;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: _importing ? null : _import,
    icon: const Icon(Icons.favorite_outline),
    label: Text(_importing ? 'Импортируем…' : 'Импортировать из Apple Health'),
  );

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final result = await ref
          .read(healthSleepServiceProvider)
          .importLatestSleep();
      if (!mounted) return;
      if (result == HealthSleepImportResult.imported) {
        unawaited(ref.read(syncServiceProvider).syncNow());
      }
      final message = switch (result) {
        HealthSleepImportResult.imported => 'Последняя ночь импортирована',
        HealthSleepImportResult.alreadyImported =>
          'Последняя ночь уже есть в дневнике',
        HealthSleepImportResult.noData =>
          'Не нашёл записей за последние 30 дней. Проверь доступ к данным сна.',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось импортировать сон: $error')),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }
}

class _SleepEntryCard extends StatelessWidget {
  const _SleepEntryCard({required this.entry, required this.onRate});

  final SleepEntry entry;
  final VoidCallback onRate;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final start = entry.sleepStart.toLocal();
    final end = entry.sleepEnd.toLocal();
    final duration = entry.sleepEnd.difference(entry.sleepStart);
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              formatLongDate(end),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '${_formatTime(start)} — ${_formatTime(end)}  ·  '
              '$hours ч $minutes мин',
              style: TextStyle(fontSize: 14, color: colors.muted),
            ),
            const SizedBox(height: 4),
            Text(
              entry.source == SleepSource.health
                  ? 'Источник: Apple Health'
                  : 'Источник: добавлено вручную',
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    entry.quality == null
                        ? 'Качество сна не оценено'
                        : 'Качество сна: ${entry.quality} из 10',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
                TextButton.icon(
                  onPressed: onRate,
                  icon: const Icon(Icons.star_outline),
                  label: Text(entry.quality == null ? 'Оценить' : 'Изменить'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptySleepState extends StatelessWidget {
  const _EmptySleepState();

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(Icons.bedtime_outlined, size: 36, color: colors.muted),
            const SizedBox(height: 10),
            const Text(
              'Записей сна пока нет',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              'Добавь первую запись, чтобы оценить качество сна.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddSleepDialog extends StatefulWidget {
  const _AddSleepDialog({required this.initialStart, required this.initialEnd});

  final DateTime initialStart;
  final DateTime initialEnd;

  @override
  State<_AddSleepDialog> createState() => _AddSleepDialogState();
}

class _AddSleepDialogState extends State<_AddSleepDialog> {
  late DateTime _start;
  late DateTime _end;

  @override
  void initState() {
    super.initState();
    _start = widget.initialStart;
    _end = widget.initialEnd;
  }

  Future<DateTime?> _pickDateTime(DateTime initial) async {
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 365 * 5)),
      lastDate: DateTime.now(),
    );
    if (date == null || !mounted) return null;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _changeStart() async {
    final value = await _pickDateTime(_start);
    if (value != null && mounted) setState(() => _start = value);
  }

  Future<void> _changeEnd() async {
    final value = await _pickDateTime(_end);
    if (value != null && mounted) setState(() => _end = value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Добавить сон'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bedtime_outlined),
          title: const Text('Лёг спать'),
          subtitle: Text('${formatLongDate(_start)} · ${_formatTime(_start)}'),
          onTap: _changeStart,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.wb_sunny_outlined),
          title: const Text('Проснулся'),
          subtitle: Text('${formatLongDate(_end)} · ${_formatTime(_end)}'),
          onTap: _changeEnd,
        ),
        if (!_end.isAfter(_start))
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Время пробуждения должно быть позже времени сна.',
              style: TextStyle(color: Colors.red),
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: _end.isAfter(_start)
            ? () => Navigator.pop(context, _SleepPeriod(_start, _end))
            : null,
        child: const Text('Сохранить'),
      ),
    ],
  );
}

class _SleepRatingDialog extends StatefulWidget {
  const _SleepRatingDialog({required this.initialValue});

  final int initialValue;

  @override
  State<_SleepRatingDialog> createState() => _SleepRatingDialogState();
}

class _SleepRatingDialogState extends State<_SleepRatingDialog> {
  late int _quality;

  @override
  void initState() {
    super.initState();
    _quality = widget.initialValue;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Как ты спал?'),
    content: ScoreRow(
      label: 'Качество сна',
      value: _quality,
      color: AppColors.of(context).energy,
      onChanged: (value) => setState(() => _quality = value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _quality),
        child: const Text('Сохранить'),
      ),
    ],
  );
}

class _SleepPeriod {
  const _SleepPeriod(this.start, this.end);

  final DateTime start;
  final DateTime end;
}

String _formatTime(DateTime dateTime) =>
    '${dateTime.hour.toString().padLeft(2, '0')}:'
    '${dateTime.minute.toString().padLeft(2, '0')}';
