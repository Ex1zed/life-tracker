import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/features/dashboard/dashboard_stats.dart';

void main() {
  final now = DateTime(2026, 11, 30, 15);

  /// A check-in with the same value for all three scores.
  DailyCheckin checkin(String date, int score) => DailyCheckin(
        id: date,
        date: date,
        mood: score,
        energy: score,
        productivity: score,
        note: null,
        createdAt: now,
        updatedAt: now,
        deletedAt: null,
        needsSync: false,
      );

  test('averages only the selected period', () {
    final stats = computeStats(
      [checkin('2026-11-30', 8), checkin('2026-11-29', 6), checkin('2026-11-20', 2)],
      DashboardPeriod.week,
      now,
    );

    expect(stats.mood.average, 7.0);
    expect(stats.checkinCount, 2);
    expect(stats.checkins.map((c) => c.date), ['2026-11-29', '2026-11-30']);
  });

  test('change compares with the previous period of the same length', () {
    final stats = computeStats(
      [checkin('2026-11-30', 8), checkin('2026-11-29', 6), checkin('2026-11-20', 4)],
      DashboardPeriod.week,
      now,
    );

    expect(stats.energy.change, 3.0); // 7 this week vs 4 the week before
  });

  test('no check-ins means no average and no change', () {
    final stats = computeStats(const [], DashboardPeriod.month, now);

    expect(stats.mood.average, isNull);
    expect(stats.mood.change, isNull);
    expect(stats.checkinCount, 0);
  });

  test('streak counts back from today', () {
    final stats = computeStats(
      [
        checkin('2026-11-30', 5),
        checkin('2026-11-29', 5),
        checkin('2026-11-28', 5),
        checkin('2026-11-26', 5), // gap on the 27th
      ],
      DashboardPeriod.week,
      now,
    );

    expect(stats.streak, 3);
  });

  test('streak survives until today\'s check-in is done', () {
    final stats = computeStats(
      [checkin('2026-11-29', 5), checkin('2026-11-28', 5)],
      DashboardPeriod.week,
      now,
    );

    expect(stats.streak, 2);
  });

  test('streak is zero after a missed day', () {
    final stats =
        computeStats([checkin('2026-11-27', 5)], DashboardPeriod.week, now);

    expect(stats.streak, 0);
  });

  test('daysWord picks the right Russian form', () {
    expect(daysWord(1), 'день');
    expect(daysWord(3), 'дня');
    expect(daysWord(5), 'дней');
    expect(daysWord(11), 'дней');
    expect(daysWord(21), 'день');
    expect(daysWord(22), 'дня');
    expect(daysWord(112), 'дней');
  });

  test('formatChange adds a sign and a decimal comma', () {
    expect(formatChange(0.64), '+0,6');
    expect(formatChange(-1.24), '−1,2');
    expect(formatChange(0.04), '0,0');
  });
}