import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/sleep_goal.dart';
import '../../core/theme.dart';
import '../checkin/checkin_screen.dart';
import '../checkin/score_row.dart';
import '../dashboard/dashboard_providers.dart';
import '../settings/settings_providers.dart';
import '../sleep/sleep_quality_editor.dart';
import 'insight_week.dart';
import 'saved_reports_screen.dart';
import 'weekly_analysis_card.dart';

class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key, this.today});

  final DateTime? today;

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

enum _Period {
  day('Выбрать день', 1),
  week('Последние 7 дней', 7),
  month('Последние 30 дней', 30),
  previousWeek('Предыдущие 7 дней', 7);

  const _Period(this.label, this.length);
  final String label;
  final int length;
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  late DateTime _today;
  Timer? _midnight;
  _Period _period = _Period.week;
  DateTime? _selectedDay;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _today = widget.today ?? DateTime.now();
    _lifecycle = AppLifecycleListener(onResume: _checkDay);
    _scheduleMidnight();
  }

  @override
  void didUpdateWidget(covariant InsightsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.today != oldWidget.today) _checkDay();
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    if (widget.today != null) return;
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(next.difference(now), _checkDay);
  }

  void _checkDay() {
    if (!mounted) return;
    final now = widget.today ?? DateTime.now();
    if (toDateKey(now) != toDateKey(_today)) {
      setState(() => _today = now);
    }
    _scheduleMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _selectDay() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _selectedDay ?? _today,
      firstDate: DateTime(2000),
      lastDate: _today,
      helpText: 'Выберите день',
      cancelText: 'Отмена',
      confirmText: 'Выбрать',
    );
    if (!mounted || date == null) return;
    setState(() {
      _selectedDay = date;
      _period = _Period.day;
    });
  }

  @override
  Widget build(BuildContext context) {
    final end = switch (_period) {
      _Period.day => _selectedDay ?? _today,
      _Period.previousWeek => DateTime(
        _today.year,
        _today.month,
        _today.day - 7,
      ),
      _ => _today,
    };
    final start = toDateKey(insightStart(end, _period.length));
    final sleepProvider = insightsSleepProvider(start);
    final checkinsProvider = _period == _Period.day
        ? insightsDayCheckinProvider(start)
        : dashboardCheckinsProvider;
    final checkins = ref.watch(checkinsProvider);
    final sleep = ref.watch(sleepProvider);
    final scores = checkins.value;
    final nights = sleep.value;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Text(
              'Инсайты',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final period in _Period.values)
                  ChoiceChip(
                    label: Text(period.label),
                    selected: _period == period,
                    onSelected: (_) {
                      if (period == _Period.day) {
                        unawaited(_selectDay());
                      } else {
                        setState(() => _period = period);
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              formatDateRange(start, toDateKey(end)),
              style: theme.textTheme.bodyMedium,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SavedReportsScreen(),
                  ),
                ),
                child: const Text('Сохранённые отчёты'),
              ),
            ),
            const SizedBox(height: 16),
            if (checkins.hasError || sleep.hasError)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Не удалось загрузить записи.'),
                  TextButton(
                    onPressed: () {
                      ref.invalidate(checkinsProvider);
                      ref.invalidate(sleepProvider);
                    },
                    child: const Text('Повторить'),
                  ),
                ],
              )
            else if (scores == null || nights == null)
              const Center(child: CircularProgressIndicator())
            else
              _PeriodReport(
                days: buildInsightPeriod(end, _period.length, scores, nights),
              ),
          ],
        ),
      ),
    );
  }
}

class _PeriodReport extends ConsumerWidget {
  const _PeriodReport({required this.days});
  final List<InsightDay> days;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final checkins = days.where((day) => day.checkin != null).length;
    final nights = days.where((day) => day.sleep != null).length;
    final paired = days.where((day) => day.matched).toList();
    final periodLength = days.length;
    final recorded = days.reversed
        .where((day) => day.sleep != null || day.checkin != null)
        .toList();
    final empty = days.length - recorded.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(switch (periodLength) {
          1 => 'Итоги дня',
          30 => 'Итоги за 30 дней',
          _ => 'Итоги недели',
        }, style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        if (periodLength == 30)
          Text(
            'Дней с записями — ${recorded.length} из 30. '
            'Сон и оценки — в ${paired.length} из 30 дней.',
            style: TextStyle(color: colors.muted),
          ),
        Text(
          'Чек-ины — $checkins из $periodLength · Ночи — $nights из $periodLength · '
          'Сон и чек-ин в один день — ${paired.length} из $periodLength',
          style: TextStyle(color: colors.muted),
        ),
        const SizedBox(height: 12),
        ref
            .watch(settingsProvider)
            .when(
              data: (settings) {
                final goal = settings.sleepGoalMinutes;
                final below = paired
                    .where((day) => day.sleepMinutes! < goal)
                    .length;
                final met = paired.length - below;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (periodLength > 1 && (below < 2 || met < 2)) ...[
                      Text(
                        'Пары при цели ${formatSleepGoal(goal)} — $below в группе «меньше цели» '
                        'и $met в группе «цель достигнута». Для сравнения нужно хотя бы по две пары в каждой группе.',
                        style: TextStyle(color: colors.muted),
                      ),
                      const SizedBox(height: 8),
                    ],
                    WeeklyAnalysisCard(days: days, sleepGoalMinutes: goal),
                  ],
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => TextButton(
                onPressed: () => ref.invalidate(settingsProvider),
                child: const Text('Не удалось загрузить цель сна. Повторить'),
              ),
            ),
        const SizedBox(height: 20),
        Text(
          periodLength == 1 ? 'Записи' : 'День за днём',
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text(
          'Сон показан в день пробуждения. Нажмите на день, чтобы открыть детали.',
          style: TextStyle(color: colors.muted),
        ),
        const SizedBox(height: 14),
        for (final day in recorded) ...[
          _DayTile(day: day),
          const SizedBox(height: 12),
        ],
        if (empty > 0)
          Text(
            recorded.isEmpty
                ? 'За этот период ещё нет записей.'
                : 'Дней без записей: $empty.',
            style: TextStyle(color: colors.muted),
          ),
      ],
    );
  }
}

class _DayTile extends StatelessWidget {
  const _DayTile({required this.day});
  final InsightDay day;

  @override
  Widget build(BuildContext context) {
    final sleep = day.sleep;
    final checkin = day.checkin;
    final minutes = day.sleepMinutes;
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final duration = minutes == null
        ? 'Нет записи о сне'
        : 'Сон: ${minutes ~/ 60} ч ${minutes % 60} мин';
    final note = checkin?.note?.trim();
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey(toDateKey(day.date)),
        maintainState: true,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        title: Text(
          formatLongDate(day.date),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                duration,
                style: TextStyle(
                  color: minutes == null ? colors.muted : colors.sleep,
                ),
              ),
              const SizedBox(height: 8),
              if (checkin == null)
                Text('Нет чек-ина', style: TextStyle(color: colors.muted))
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Настр. ${checkin.mood}',
                      semanticsLabel: 'Настроение: ${checkin.mood} из 10',
                      style: TextStyle(color: colors.mood),
                    ),
                    Text(
                      'Энергия ${checkin.energy}',
                      style: TextStyle(color: colors.energy),
                    ),
                    Text(
                      'Продукт. ${checkin.productivity}',
                      semanticsLabel:
                          'Продуктивность: ${checkin.productivity} из 10',
                      style: TextStyle(color: colors.productivity),
                    ),
                  ],
                ),
            ],
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (checkin != null) ...[
            const Divider(),
            _Metric('Настроение', checkin.mood, colors.mood),
            _Metric('Энергия', checkin.energy, colors.energy),
            _Metric(
              'Продуктивность',
              checkin.productivity,
              colors.productivity,
            ),
            if (note != null && note.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Заметка', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(note),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CheckinScreen(date: day.date),
                  ),
                ),
                child: const Text('Открыть чек-ин'),
              ),
            ),
          ],
          if (sleep != null) ...[
            const Divider(),
            SleepQualityEditor(key: ValueKey(sleep.id), entry: sleep),
          ],
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, this.color);
  final String label;
  final int value;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('$label: $value из 10'),
      ScoreBar(label: label, value: value, color: color),
    ],
  );
}
