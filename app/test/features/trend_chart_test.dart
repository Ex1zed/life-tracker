import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/features/dashboard/dashboard_stats.dart';
import 'package:life_tracker/features/dashboard/trend_chart.dart';

void main() {
  final created = DateTime(2026, 11, 30);

  DailyCheckin checkin(String date, int mood) => DailyCheckin(
        id: date,
        date: date,
        mood: mood,
        energy: 5,
        productivity: 5,
        note: null,
        createdAt: created,
        updatedAt: created,
        deletedAt: null,
        needsSync: false,
      );

  test('days become x positions counted from the period start', () {
    final spots = spotsFor(
      [checkin('2026-11-24', 5), checkin('2026-11-30', 8)],
      DateTime(2026, 11, 24),
      (c) => c.mood,
    );

    expect(spots, const [FlSpot(0, 5), FlSpot(6, 8)]);
  });

  test('day numbers continue across a month boundary', () {
    final spots = spotsFor(
      [checkin('2026-12-01', 7)],
      DateTime(2026, 11, 29),
      (c) => c.mood,
    );

    expect(spots, const [FlSpot(2, 7)]);
  });

  test('week labels are weekdays', () {
    final monday = DateTime(2026, 11, 24);
    expect(bottomLabel(0, monday, DashboardPeriod.week), 'Вт');
    expect(bottomLabel(6, monday, DashboardPeriod.week), 'Пн');
  });

  test('longer periods are labeled with day.month', () {
    final start = DateTime(2026, 11, 1);
    expect(bottomLabel(0, start, DashboardPeriod.month), '1.11');
    expect(bottomLabel(30, start, DashboardPeriod.month), '1.12');
  });
}