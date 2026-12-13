import 'package:material_ui/material_ui.dart';

import '../../core/sleep_goal.dart';
import '../../core/theme.dart';
import 'weekly_email_button.dart';

class WeeklyReport {
  const WeeklyReport({
    required this.headline,
    required this.recommendations,
    required this.modelUsed,
    this.sleepGoalMinutes = legacySleepGoalMinutes,
    this.comparison,
    this.dayExample,
    this.noteContext,
    this.emailSignature,
    this.periodDays = 7,
  });

  factory WeeklyReport.fromJson(Map<String, dynamic> json) {
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    final headline = text(json['headline']) ?? text(json['summary']);
    final recommendations = switch (json['recommendations']) {
      final List values => values.map(text).nonNulls.toList(),
      _ => [?text(json['next_step'])],
    };
    if (headline == null || recommendations.isEmpty) {
      throw const FormatException('Invalid weekly analysis');
    }
    final goal = json['sleep_goal_minutes'] ?? legacySleepGoalMinutes;
    if (goal is! int || !sleepGoalOptions.contains(goal)) {
      throw const FormatException('Invalid sleep goal');
    }
    final periodDays = json['period_days'] ?? 7;
    if (periodDays is! int || !const [1, 7, 30].contains(periodDays)) {
      throw const FormatException('Invalid report period');
    }
    final comparison = json['comparison'];
    return WeeklyReport(
      sleepGoalMinutes: goal,
      periodDays: periodDays,
      headline: headline,
      recommendations: recommendations,
      modelUsed: json['model_used'] != false,
      comparison: comparison is Map<String, dynamic>
          ? WeekComparison.fromJson(comparison, periodDays: periodDays)
          : null,
      dayExample: text(json['day_example']),
      noteContext: text(json['note_context']),
      emailSignature: text(json['email_signature']),
    );
  }

  Map<String, Object?> toJson() => {
    'sleep_goal_minutes': sleepGoalMinutes,
    'headline': headline,
    if (periodDays != 7) 'period_days': periodDays,
    'recommendations': recommendations,
    'model_used': modelUsed,
    if (comparison case final value?) 'comparison': value.toJson(),
    'day_example': dayExample,
    'note_context': noteContext,
    if (emailSignature != null) 'email_signature': emailSignature,
  };

  final int sleepGoalMinutes;
  final String headline;
  final List<String> recommendations;
  final bool modelUsed;
  final WeekComparison? comparison;
  final String? dayExample;
  final String? noteContext;
  final String? emailSignature;
  final int periodDays;
}

class WeekComparison {
  const WeekComparison(this.shortDays, this.longDays, this.rows);

  static WeekComparison? fromJson(
    Map<String, dynamic> json, {
    int periodDays = 7,
  }) {
    final short = json['short_days'];
    final long = json['long_days'];
    final metrics = json['metrics'];
    if (short is! int ||
        long is! int ||
        short < 2 ||
        long < 2 ||
        short + long > periodDays ||
        metrics is! List) {
      return null;
    }
    final rows = <String, (num, num)>{};
    for (final row in metrics) {
      if (row is! Map) return null;
      final key = row['metric'];
      final a = row['short_average'];
      final b = row['long_average'];
      if (key is! String ||
          a is! num ||
          b is! num ||
          !a.isFinite ||
          !b.isFinite ||
          a < 1 ||
          a > 10 ||
          b < 1 ||
          b > 10) {
        return null;
      }
      rows[key] = (a, b);
    }
    if (!const ['mood', 'energy', 'productivity'].every(rows.containsKey)) {
      return null;
    }
    return WeekComparison(short, long, rows);
  }

  Map<String, Object?> toJson() => {
    'short_days': shortDays,
    'long_days': longDays,
    'metrics': [
      for (final entry in rows.entries)
        {
          'metric': entry.key,
          'short_average': entry.value.$1,
          'long_average': entry.value.$2,
        },
    ],
  };

  final int shortDays;
  final int longDays;
  final Map<String, (num, num)> rows;
}

class WeeklyReportSections extends StatelessWidget {
  const WeeklyReportSections({super.key, required this.report});

  final WeeklyReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = AppColors.of(context).muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ReportSection(
          title: switch (report.periodDays) {
            1 => 'Главное за день',
            30 => 'Главное за 30 дней',
            _ => 'Главное за неделю',
          },
          children: [
            Text(report.headline, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              report.comparison == null
                  ? 'Цель сна в отчёте — ${formatSleepGoal(report.sleepGoalMinutes)}'
                  : 'Совпадение не доказывает причину.',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            if (!report.modelUsed) ...[
              const SizedBox(height: 8),
              Text(
                'Сводка построена по записям без ответа модели.',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
          ],
        ),
        if (report.comparison case final comparison?) ...[
          const SizedBox(height: 12),
          _ReportSection(
            title: 'На чём основан вывод',
            children: [
              Text('Средние оценки из 10', style: TextStyle(color: muted)),
              const SizedBox(height: 12),
              _ComparisonTable(
                comparison: comparison,
                goal: formatSleepGoal(report.sleepGoalMinutes),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        _ReportSection(
          title: report.periodDays == 7
              ? 'Что попробовать на следующей неделе'
              : 'Что попробовать дальше',
          children: [
            for (var i = 0; i < report.recommendations.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 26,
                    child: Text(
                      '${i + 1}.',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Expanded(child: Text(report.recommendations[i])),
                ],
              ),
            ],
          ],
        ),
        if (report.emailSignature case final signature?)
          WeeklyEmailButton(
            key: ValueKey(signature),
            signature: signature,
            headline: report.headline,
            recommendations: report.recommendations,
          ),
        if (report.dayExample != null || report.noteContext != null) ...[
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ExpansionTile(
              key: const PageStorageKey('insights-week-detail'),
              title: const Text('Почему такой вывод?'),
              subtitle: Text(
                report.periodDays == 7
                    ? 'Пример дня и контекст'
                    : 'Данные за выбранный период',
              ),
              shape: const Border(),
              collapsedShape: const Border(),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (report.dayExample case final text?) Text(text),
                if (report.noteContext case final note?) ...[
                  if (report.dayExample != null) const SizedBox(height: 10),
                  Text('Из заметки', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(note),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ReportSection extends StatelessWidget {
  const _ReportSection({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );
}

class _ComparisonTable extends StatelessWidget {
  const _ComparisonTable({required this.comparison, required this.goal});
  final String goal;
  final WeekComparison comparison;

  String _score(num n) => n.toStringAsFixed(1).replaceFirst('.', ',');

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    Widget columnHeader(String range, int days) => Column(
      children: [
        Text(
          range,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelMedium,
        ),
        Text(
          '$days дн.',
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
    Widget line(Widget label, Widget short, Widget long) => Row(
      children: [
        Expanded(flex: 4, child: label),
        Expanded(flex: 3, child: short),
        Expanded(flex: 3, child: long),
      ],
    );
    Widget scores(String metric, String label, Color accent) {
      final (short, long) = comparison.rows[metric]!;
      Widget number(num value) => Text(
        _score(value),
        textAlign: TextAlign.center,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      );
      return line(
        Text(label, style: TextStyle(color: accent)),
        number(short),
        number(long),
      );
    }

    return Column(
      children: [
        line(
          const SizedBox.shrink(),
          columnHeader('Меньше $goal', comparison.shortDays),
          columnHeader('$goal и больше', comparison.longDays),
        ),
        const Divider(),
        scores('mood', 'Настроение', colors.mood),
        const Divider(),
        scores('energy', 'Энергия', colors.energy),
        const Divider(),
        scores('productivity', 'Продуктивность', colors.productivity),
      ],
    );
  }
}
