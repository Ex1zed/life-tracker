import 'package:life_tracker/features/settings/settings_providers.dart';

import '../helpers/test_settings.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/dates.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/local/tables.dart';
import 'package:life_tracker/features/dashboard/dashboard_providers.dart';
import 'package:life_tracker/features/insights/insight_week.dart';
import 'package:life_tracker/features/insights/insights_screen.dart';
import 'package:life_tracker/features/insights/weekly_analysis_card.dart';
import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:material_ui/material_ui.dart';

import 'package:life_tracker/features/insights/weekly_report_cache.dart';

import '../helpers/memory_weekly_report_cache.dart';

void main() {
  final today = DateTime(2026, 12, 7);
  final wake = DateTime(2026, 12, 7, 7);
  DailyCheckin checkin(DateTime date) => DailyCheckin(
    id: 'hidden-id',
    date: toDateKey(date),
    mood: 8,
    energy: 5,
    productivity: 6,
    note: 'hidden check-in note',
    createdAt: date,
    updatedAt: date,
    needsSync: false,
  );
  SleepEntry night(DateTime end, int length, {int? quality}) => SleepEntry(
    id: 'hidden sleep id',
    createdAt: end,
    updatedAt: end,
    needsSync: false,
    sleepStart: end.subtract(Duration(minutes: length)).toUtc(),
    sleepEnd: end.toUtc(),
    source: SleepSource.manual,
    quality: quality,
    note: 'hidden sleep note',
  );

  test(
    'uses the longest sleep on the local waking day, without adding naps',
    () {
      final days = buildInsightWeek(
        today,
        [checkin(today)],
        [
          night(wake, 410),
          night(wake, 410, quality: 4),
          night(wake.add(const Duration(hours: 8)), 45),
          night(DateTime(2026, 11, 30, 7), 480),
          night(DateTime(2026, 12, 8, 7), 480),
        ],
      );
      expect(days, hasLength(7));
      expect(days.first.date, DateTime(2026, 12, 1));
      expect(days.where((d) => d.sleep != null), hasLength(1));
      expect(days.last.toModelData(7), {
        'day': 7,
        'mood': 8,
        'energy': 5,
        'productivity': 6,
        'note': 'hidden check-in note',
        'sleep_minutes': 410,
        'sleep_quality': 4,
      });
    },
  );

  testWidgets(
    'shows sleep and ratings in one report and analyzes only on tap',
    (tester) async {
      Map<String, Object?>? sent;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(
              (ref) => Stream.value(testSettings(today, goal: 450)),
            ),
            weeklyReportCacheProvider.overrideWithValue(
              MemoryWeeklyReportCache(),
            ),
            dashboardCheckinsProvider.overrideWith(
              (ref) => Stream.value([checkin(today)]),
            ),
            insightsSleepProvider.overrideWith(
              (ref, _) => Stream.value([
                night(wake, 390, quality: 4),
                night(DateTime(2026, 12, 6, 8), 480),
              ]),
            ),
            weeklyAnalyzerProvider.overrideWithValue((payload) async {
              sent = payload;
              return const WeeklyReport(
                headline: 'В день короткого сна энергия была ниже.',
                recommendations: ['Ведите дневник.'],
                noteContext: 'Контрольный фрагмент заметки',
                modelUsed: true,
              );
            }),
          ],
          child: MaterialApp(
            theme: lightTheme,
            home: InsightsScreen(today: today),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Дней со сном и чек-ином: 1 из 7.'), findsOneWidget);
      expect(find.textContaining('Сон: 6 ч 30 мин'), findsOneWidget);
      expect(find.textContaining('локального ИИ'), findsNothing);
      expect(sent, isNull);
      expect(find.text('Дней без записей: 5.'), findsOneWidget);
      final monday = find.ancestor(
        of: find.text(formatLongDate(today)),
        matching: find.byType(Card),
      );
      final sunday = find.ancestor(
        of: find.text(formatLongDate(DateTime(2026, 12, 6))),
        matching: find.byType(Card),
      );
      expect(
        tester.getTopLeft(sunday).dy - tester.getBottomLeft(monday).dy,
        greaterThanOrEqualTo(12),
      );
      await tester.tap(find.text('Проанализировать'));
      await tester.pumpAndSettle();
      expect(sent!['sleep_goal_minutes'], 450);
      expect(sent!['first_weekday'], DateTime.tuesday);
      final rows = sent!['days'] as List;
      expect(rows, hasLength(7));
      expect(rows.last, {
        'day': 7,
        'mood': 8,
        'energy': 5,
        'productivity': 6,
        'note': 'hidden check-in note',
        'sleep_minutes': 390,
        'sleep_quality': 4,
      });
      expect(
        find.text('В день короткого сна энергия была ниже.'),
        findsOneWidget,
      );
      expect(find.text('Контрольный фрагмент заметки'), findsNothing);
      await tester.scrollUntilVisible(
        find.text(formatLongDate(today)),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(formatLongDate(today)));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Качество сна: больше'), findsOneWidget);
      expect(find.text('hidden check-in note'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byTooltip('Качество сна: больше'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Качество сна: больше'));
      await tester.pumpAndSettle();
      expect(find.text('Сохранить оценку'), findsOneWidget);
      expect(find.text('Как ты спал?'), findsNothing);
    },
  );
}
