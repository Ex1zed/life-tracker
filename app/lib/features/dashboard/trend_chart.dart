import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/theme.dart';
import '../../data/local/app_database.dart';
import 'dashboard_stats.dart';

/// Whole days from [from] to [to]. Counted on UTC dates, so a
/// daylight-saving shift (23- or 25-hour day) can't make it off by one.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
      to.year,
      to.month,
      to.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// One point per check-in: x = day number from [start], y = the score.
/// Days without a check-in have no point; the line connects across them.
List<FlSpot> spotsFor(
  List<DailyCheckin> checkins,
  DateTime start,
  int Function(DailyCheckin) score,
) =>
    [
      for (final c in checkins)
        FlSpot(
          daysBetween(start, DateTime.parse(c.date)).toDouble(),
          score(c).toDouble(),
        ),
    ];

/// Label under the x axis: weekday for a week, "24.11" for longer periods.
String bottomLabel(int dayIndex, DateTime start, DashboardPeriod period) {
  final day = DateTime(start.year, start.month, start.day + dayIndex);
  if (period == DashboardPeriod.week) return shortWeekday(day);
  return '${day.day}.${day.month.toString().padLeft(2, '0')}';
}

/// "Динамика": the three scores day by day over the period.
class TrendChart extends StatelessWidget {
  const TrendChart({
    super.key,
    required this.checkins,
    required this.period,
    required this.today,
  });

  /// Check-ins of the period, oldest first.
  final List<DailyCheckin> checkins;
  final DashboardPeriod period;
  final DateTime today;

  /// Same order as the lines below; the tooltip uses barIndex to pick a name.
  static const _names = ['Настроение', 'Энергия', 'Продуктивность'];

  /// Days between x-axis labels, so they never overlap.
  double get _labelInterval => switch (period) {
        DashboardPeriod.week => 1,
        DashboardPeriod.month => 7,
        DashboardPeriod.quarter => 15,
      };

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = TextStyle(fontSize: 11, color: colors.muted);
    final start = DateTime(today.year, today.month, today.day - (period.days - 1));

    // A record per line: its color and which score it shows.
    final series = <(Color, int Function(DailyCheckin))>[
      (colors.mood, (DailyCheckin c) => c.mood),
      (colors.energy, (DailyCheckin c) => c.energy),
      (colors.productivity, (DailyCheckin c) => c.productivity),
    ];
    // Dots help on a short week; on 30–90 days they would just be noise.
    final showDots = period == DashboardPeriod.week || checkins.length < 3;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Text(
                  'Динамика',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                _Legend(color: colors.mood, label: 'Настр.'),
                const SizedBox(width: 10),
                _Legend(color: colors.energy, label: 'Энерг.'),
                const SizedBox(width: 10),
                _Legend(color: colors.productivity, label: 'Прод.'),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 180,
              child: checkins.isEmpty
                  ? Center(
                      child: Text(
                        'Нет чек-инов за этот период',
                        style: TextStyle(color: colors.muted),
                      ),
                    )
                  : LineChart(
                      LineChartData(
                        minX: 0,
                        maxX: (period.days - 1).toDouble(),
                        minY: 0,
                        maxY: 10,
                        borderData: FlBorderData(show: false),
                        gridData: FlGridData(
                          drawVerticalLine: false,
                          horizontalInterval: 5,
                          getDrawingHorizontalLine: (_) =>
                              FlLine(color: colors.divider, strokeWidth: 1),
                        ),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(), // hidden
                          rightTitles: const AxisTitles(), // hidden
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 28,
                              interval: 5,
                              getTitlesWidget: (value, meta) => SideTitleWidget(
                                meta: meta,
                                child: Text('${value.toInt()}', style: labelStyle),
                              ),
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 26,
                              interval: _labelInterval,
                              // On a month the last day would sit right next
                              // to a label 1 day earlier, so it's left out.
                              maxIncluded: period == DashboardPeriod.week,
                              getTitlesWidget: (value, meta) => SideTitleWidget(
                                meta: meta,
                                child: Text(
                                  bottomLabel(value.round(), start, period),
                                  style: labelStyle,
                                ),
                              ),
                            ),
                          ),
                        ),
                        lineBarsData: [
                          for (final (color, score) in series)
                            LineChartBarData(
                              spots: spotsFor(checkins, start, score),
                              isCurved: true,
                              preventCurveOverShooting: true, // stays in 1..10
                              color: color,
                              barWidth: 3,
                              isStrokeCapRound: true,
                              dotData: FlDotData(
                                show: showDots,
                                getDotPainter: (spot, percent, bar, index) =>
                                    FlDotCirclePainter(
                                  radius: 3.5,
                                  color: color,
                                  strokeWidth: 0,
                                ),
                              ),
                            ),
                        ],
                        lineTouchData: LineTouchData(
                          touchTooltipData: LineTouchTooltipData(
                            getTooltipColor: (_) => scheme.inverseSurface,
                            getTooltipItems: (touched) => [
                              for (final spot in touched)
                                LineTooltipItem(
                                  '${_names[spot.barIndex]}: ${spot.y.toInt()}',
                                  TextStyle(
                                    color: scheme.onInverseSurface,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(fontSize: 12, color: AppColors.of(context).muted),
        ),
      ],
    );
  }
}