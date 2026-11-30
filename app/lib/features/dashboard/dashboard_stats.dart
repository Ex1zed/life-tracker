import '../../core/dates.dart';
import '../../data/local/app_database.dart';

/// Periods the dashboard can show; [days] includes today.
enum DashboardPeriod {
  week(7, 'Неделя'),
  month(30, 'Месяц'),
  quarter(90, '3 месяца');

  const DashboardPeriod(this.days, this.label);

  final int days;
  final String label;
}

/// History the dashboard loads: the longest period plus the same span
/// before it, for the "vs previous period" change.
const dashboardHistoryDays = 180;

/// Average of one score over a period and its change vs the previous one.
class ScoreSummary {
  const ScoreSummary({this.average, this.change});

  /// Null when the period has no check-ins.
  final double? average;

  /// Null when either period has no check-ins.
  final double? change;
}

class DashboardStats {
  const DashboardStats({
    required this.mood,
    required this.energy,
    required this.productivity,
    required this.checkinCount,
    required this.streak,
    required this.checkins,
  });

  final ScoreSummary mood;
  final ScoreSummary energy;
  final ScoreSummary productivity;

  /// Days of the period with a check-in (one check-in per day at most).
  final int checkinCount;

  /// Days in a row with a check-in, ending today — or yesterday,
  /// so the streak isn't "broken" in the morning before today's check-in.
  final int streak;

  /// Check-ins of the period, oldest first (for the chart).
  final List<DailyCheckin> checkins;
}

/// Pure function: same input, same output. Easy to test, no database needed.
DashboardStats computeStats(
  List<DailyCheckin> all,
  DashboardPeriod period,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  String daysAgo(int n) =>
      toDateKey(DateTime(today.year, today.month, today.day - n));

  final start = daysAgo(period.days - 1);
  final end = daysAgo(0);
  final previousStart = daysAgo(2 * period.days - 1);
  final previousEnd = daysAgo(period.days);

  // "YYYY-MM-DD" strings compare like dates.
  bool between(DailyCheckin c, String from, String to) =>
      c.date.compareTo(from) >= 0 && c.date.compareTo(to) <= 0;

  final current = all.where((c) => between(c, start, end)).toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  final previous =
      all.where((c) => between(c, previousStart, previousEnd)).toList();

  ScoreSummary summary(int Function(DailyCheckin) score) {
    final average = _average(current, score);
    final previousAverage = _average(previous, score);
    return ScoreSummary(
      average: average,
      change: average != null && previousAverage != null
          ? average - previousAverage
          : null,
    );
  }

  return DashboardStats(
    mood: summary((c) => c.mood),
    energy: summary((c) => c.energy),
    productivity: summary((c) => c.productivity),
    checkinCount: current.length,
    streak: _streak(all, today),
    checkins: current,
  );
}

double? _average(List<DailyCheckin> items, int Function(DailyCheckin) score) {
  if (items.isEmpty) return null;
  return items.map(score).reduce((a, b) => a + b) / items.length;
}

int _streak(List<DailyCheckin> all, DateTime today) {
  final dates = {for (final c in all) c.date};
  var day = dates.contains(toDateKey(today))
      ? today
      : DateTime(today.year, today.month, today.day - 1);
  var count = 0;
  while (dates.contains(toDateKey(day))) {
    count++;
    day = DateTime(day.year, day.month, day.day - 1);
  }
  return count;
}

/// Russian plural: "1 день", "3 дня", "5 дней", "11 дней", "21 день".
String daysWord(int n) {
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 == 1 && mod100 != 11) return 'день';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return 'дня';
  return 'дней';
}

/// 6.84 → "6,8": one decimal, Russian decimal comma.
String formatScore(double value) =>
    value.toStringAsFixed(1).replaceAll('.', ',');

/// 0.64 → "+0,6", −1.24 → "−1,2", 0.04 → "0,0".
String formatChange(double value) {
  final rounded = (value * 10).round() / 10;
  final text = rounded.abs().toStringAsFixed(1).replaceAll('.', ',');
  if (rounded > 0) return '+$text';
  if (rounded < 0) return '−$text';
  return text;
}