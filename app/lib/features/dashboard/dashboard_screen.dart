import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/local/app_database.dart';
import 'dashboard_providers.dart';
import 'dashboard_stats.dart';
import 'trend_chart.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  DashboardPeriod _period = DashboardPeriod.week;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final now = DateTime.now();
    final checkins =
        ref.watch(dashboardCheckinsProvider).value ?? const <DailyCheckin>[];
    final stats = computeStats(checkins, _period, now);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            const Text(
              'Дашборд',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Последние ${_period.days} ${daysWord(_period.days)}',
              style: TextStyle(fontSize: 14, color: colors.muted),
            ),
            const SizedBox(height: 16),
            SegmentedButton<DashboardPeriod>(
              expandedInsets: EdgeInsets.zero,
              showSelectedIcon: false,
              segments: [
                for (final period in DashboardPeriod.values)
                  ButtonSegment(value: period, label: Text(period.label)),
              ],
              selected: {_period},
              onSelectionChanged: (selection) =>
                  setState(() => _period = selection.first),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(
                  children: [
                    _AverageRow(
                      label: 'Настроение',
                      color: colors.mood,
                      summary: stats.mood,
                    ),
                    const Divider(),
                    _AverageRow(
                      label: 'Энергия',
                      color: colors.energy,
                      summary: stats.energy,
                    ),
                    const Divider(),
                    _AverageRow(
                      label: 'Продуктивность',
                      color: colors.productivity,
                      summary: stats.productivity,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Средняя оценка за период. Стрелка — изменение '
                'к предыдущему периоду той же длины.',
                style: TextStyle(fontSize: 12, color: colors.muted),
              ),
            ),
            const SizedBox(height: 14),
            TrendChart(checkins: stats.checkins, period: _period, today: now),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    icon: Icons.local_fire_department_outlined,
                    value: '${stats.streak}',
                    label: '${daysWord(stats.streak)} подряд',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _StatTile(
                    icon: Icons.event_available_outlined,
                    value: '${stats.checkinCount} из ${_period.days}',
                    label: 'дней с чек-ином',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Colored dot, score name, change vs previous period, big average.
class _AverageRow extends StatelessWidget {
  const _AverageRow({
    required this.label,
    required this.color,
    required this.summary,
  });

  final String label;
  final Color color;
  final ScoreSummary summary;

  @override
  Widget build(BuildContext context) {
    final average = summary.average;
    final change = summary.change;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          if (change != null) _ChangeBadge(change),
          const SizedBox(width: 12),
          SizedBox(
            width: 52,
            child: Text(
              average == null ? '—' : formatScore(average),
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// Arrow and "+0,6": how the average moved vs the previous period.
class _ChangeBadge extends StatelessWidget {
  const _ChangeBadge(this.change);

  final double change;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.of(context).muted;
    final text = formatChange(change);
    final icon = text.startsWith('+')
        ? Icons.trending_up
        : text.startsWith('−')
            ? Icons.trending_down
            : Icons.trending_flat;

    return Semantics(
      label: 'К прошлому периоду: $text',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: muted),
          const SizedBox(width: 2),
          Text(text, style: TextStyle(fontSize: 13, color: muted)),
        ],
      ),
    );
  }
}

/// Small card: icon, big value, caption.
class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: theme.colorScheme.primary),
            const SizedBox(height: 10),
            Text(
              value,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            Text(
              label,
              style: TextStyle(fontSize: 13, color: AppColors.of(context).muted),
            ),
          ],
        ),
      ),
    );
  }
}