import 'dart:async';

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

  testWidgets('selects a calendar day and analyzes 30 local days separately', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime(2027, 1, 2);
    final selected = DateTime(2027, 1, 1);
    final calls = <Map<String, Object?>>[];
    final cache = MemoryWeeklyReportCache();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            (ref) => Stream.value(testSettings(now)),
          ),
          weeklyReportCacheProvider.overrideWithValue(cache),
          dashboardCheckinsProvider.overrideWith(
            (ref) => Stream.value([
              checkin(DateTime(2026, 12, 3)),
              checkin(DateTime(2026, 12, 4)),
              checkin(DateTime(2026, 12, 12)),
              checkin(now),
              checkin(DateTime(2027, 1, 3)),
            ]),
          ),
          insightsDayCheckinProvider.overrideWith(
            (ref, day) => Stream.value(
              day == toDateKey(selected) ? [checkin(selected)] : [],
            ),
          ),
          insightsSleepProvider.overrideWith(
            (ref, _) => Stream.value([night(DateTime(2027, 1, 2, 8), 480)]),
          ),
          periodAnalyzerProvider.overrideWith(
            (ref, length) => (data) async {
              calls.add(data);
              return WeeklyReport(
                headline: length == 1
                    ? 'Отчёт выбранного дня'
                    : 'Отчёт за месяц',
                recommendations: const ['Отмечайте сон.'],
                modelUsed: true,
                periodDays: length,
              );
            },
          ),
        ],
        child: MaterialApp(
          theme: lightTheme,
          locale: const Locale('ru'),
          supportedLocales: const [Locale('ru')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: InsightsScreen(today: now),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('27.12.2026 – 02.01.2027'), findsOneWidget);
    await tester.tap(find.text('Последние 30 дней'));
    await tester.pumpAndSettle();
    expect(find.text('04.12.2026 – 02.01.2027'), findsOneWidget);
    expect(find.textContaining('Дней с записями — 3 из 30'), findsOneWidget);
    expect(find.textContaining('Сон и оценки — в 1 из 30 дней'), findsOneWidget);
    expect(find.textContaining('Чек-ины — 3 из 30'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.scrollUntilVisible(
      find.text('Проанализировать').hitTestable(),
      100,
    );
    await tester.tap(find.text('Проанализировать'));
    await tester.pumpAndSettle();
    final month = calls.single['days'] as List;
    expect(month, hasLength(30));
    expect(month[0], containsPair('energy', 5));
    expect(month[1], {'day': 2});
    expect(month.last, containsPair('energy', 5));
    expect(
      month.where((row) => (row as Map).containsKey('note')),
      hasLength(3),
    );
    expect(find.text('Отчёт за месяц'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Выбрать день').hitTestable(),
      -100,
    );
    await tester.tap(find.text('Выбрать день'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1').first);
    await tester.tap(find.text('Выбрать'));
    await tester.pumpAndSettle();
    expect(find.text('01.01.2027'), findsOneWidget);
    expect(find.text('Итоги дня'), findsOneWidget);
    expect(find.text('Отчёт за месяц'), findsNothing);
    expect(calls, hasLength(1));
    expect(find.textContaining('Для сравнения нужно'), findsNothing);
    await tester.tap(find.text('Проанализировать'));
    await tester.pumpAndSettle();
    final day = calls.last['days'] as List;
    expect(day, hasLength(1));
    expect(day.single, containsPair('note', 'hidden check-in note'));
    expect(find.text('Отчёт выбранного дня'), findsOneWidget);
    await tester.tap(find.text('Сохранённые отчёты'));
    await tester.pumpAndSettle();
    expect(find.text('01.01.2027'), findsOneWidget);
    expect(find.text('04.12.2026 – 02.01.2027'), findsWidgets);
    expect(calls, hasLength(2));
    expect(tester.takeException(), isNull);
  });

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
      expect(
        find.text(
          'Чек-ины — 1 из 7 · Ночи — 2 из 7 · Сон и чек-ин в один день — 1 из 7',
        ),
        findsOneWidget,
      );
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

  testWidgets(
    'switches exact periods, restores both reports and refreshes only the selected one',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 750));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final priorEnd = DateTime(2026, 11, 30, 7);
      final cache = MemoryWeeklyReportCache();
      final requests = <List<Map<String, Object>>>[];
      Widget app(DateTime end) => ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            (ref) => Stream.value(testSettings(today)),
          ),
          weeklyReportCacheProvider.overrideWithValue(cache),
          dashboardCheckinsProvider.overrideWith(
            (ref) => Stream.value([checkin(today), checkin(priorEnd)]),
          ),
          insightsSleepProvider.overrideWith(
            (ref, _) => Stream.value([night(wake, 390), night(priorEnd, 480)]),
          ),
          weeklyAnalyzerProvider.overrideWithValue((payload) async {
            final days = (payload['days'] as List).cast<Map<String, Object>>();
            requests.add(days);
            return WeeklyReport(
              headline: 'Синтетический отчёт №${requests.length}',
              recommendations: const ['Тестовый совет.'],
              modelUsed: false,
              sleepGoalMinutes: 480,
            );
          }),
        ],
        child: MaterialApp(
          theme: lightTheme,
          home: InsightsScreen(today: end),
        ),
      );
      Future<void> tap(String label) async {
        final target = find.text(label);
        if (target.evaluate().isEmpty) {
          await tester.scrollUntilVisible(target, -280);
        }
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      void checkRequest(int index, int sleepMinutes) {
        final days = requests[index];
        expect(days.take(6), [
          for (var day = 1; day <= 6; day++) {'day': day},
        ]);
        expect(days.last['day'], 7);
        expect(days.last['sleep_minutes'], sleepMinutes);
        expect(days.last['note'], 'hidden check-in note');
      }

      await tester.pumpWidget(app(today));
      await tester.pumpAndSettle();
      expect(find.text('01.12.2026 – 07.12.2026'), findsOneWidget);
      expect(find.text(formatLongDate(today)), findsOneWidget);
      expect(find.text(formatLongDate(priorEnd)), findsNothing);
      expect(requests, isEmpty);
      await tap('Проанализировать');
      checkRequest(0, 390);

      await tap('Предыдущие 7 дней');
      expect(find.text('24.11.2026 – 30.11.2026'), findsOneWidget);
      expect(find.text(formatLongDate(today)), findsNothing);
      expect(find.text(formatLongDate(priorEnd)), findsOneWidget);
      expect(find.text('Синтетический отчёт №1'), findsNothing);
      expect(requests, hasLength(1));
      await tap('Проанализировать');
      checkRequest(1, 480);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app(today));
      await tester.pumpAndSettle();
      expect(find.text('Синтетический отчёт №1'), findsOneWidget);
      await tap('Предыдущие 7 дней');
      expect(find.text('Синтетический отчёт №2'), findsOneWidget);
      expect(requests, hasLength(2));
      await tap('Обновить отчёт');
      checkRequest(2, 480);
      expect(find.text('Синтетический отчёт №3'), findsOneWidget);
      await tap('Последние 7 дней');
      expect(find.text('Синтетический отчёт №1'), findsOneWidget);
      expect(find.text('Синтетический отчёт №3'), findsNothing);

      await tester.pumpWidget(app(DateTime(2026, 12, 21)));
      await tester.pumpAndSettle();
      await tap('Предыдущие 7 дней');
      expect(find.text('08.12.2026 – 14.12.2026'), findsOneWidget);
      expect(find.text('За этот период ещё нет записей.'), findsOneWidget);
      expect(
        find.text(
          'Чек-ины — 0 из 7 · Ночи — 0 из 7 · Сон и чек-ин в один день — 0 из 7',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          '0 в группе «меньше цели» и 0 в группе «цель достигнута»',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Синтетический отчёт'), findsNothing);
      expect(find.text('Обновить отчёт'), findsNothing);
      expect(find.text('Проанализировать'), findsNothing);
      expect(requests, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explains sleep comparison coverage before analysis and updates it with the period and goal',
    (tester) async {
      var settings = testSettings(today, goal: 450);
      final goals = StreamController<UserSettings>.broadcast();
      addTearDown(goals.close);
      final nights = [
        night(DateTime(2026, 12, 4, 7), 420),
        night(DateTime(2026, 12, 5, 7), 449),
        night(DateTime(2026, 12, 6, 7), 450),
        night(wake, 480),
        night(wake.add(const Duration(hours: 8)), 30),
        night(DateTime(2026, 11, 30, 7), 480),
      ];
      var calls = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith((ref) async* {
              yield settings;
              yield* goals.stream;
            }),
            weeklyReportCacheProvider.overrideWithValue(
              MemoryWeeklyReportCache(),
            ),
            dashboardCheckinsProvider.overrideWith(
              (ref) => Stream.value([
                for (final entry in nights) checkin(entry.sleepEnd.toLocal()),
              ]),
            ),
            insightsSleepProvider.overrideWith(
              (ref, _) => Stream.value(nights),
            ),
            weeklyAnalyzerProvider.overrideWithValue((_) async {
              calls++;
              throw StateError('The preview must not start analysis');
            }),
          ],
          child: MaterialApp(
            theme: lightTheme,
            home: InsightsScreen(today: today),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(
        find.text(
          'Чек-ины — 4 из 7 · Ночи — 4 из 7 · Сон и чек-ин в один день — 4 из 7',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Для сравнения нужно хотя бы по две пары'),
        findsNothing,
      );

      settings = testSettings(today, goal: 480);
      goals.add(settings);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Пары при цели 8 ч — 3 в группе «меньше цели» и 1 в группе «цель достигнута»',
        ),
        findsOneWidget,
      );
      expect(find.text('Проанализировать'), findsOneWidget);

      await tester.tap(find.text('Предыдущие 7 дней'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Чек-ины — 1 из 7 · Ночи — 1 из 7 · Сон и чек-ин в один день — 1 из 7',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          '0 в группе «меньше цели» и 1 в группе «цель достигнута»',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Для сравнения нужно хотя бы по две пары в каждой группе',
        ),
        findsOneWidget,
      );
      expect(find.text('Проанализировать'), findsOneWidget);
      expect(calls, 0);
    },
  );

  testWidgets('opens an old saved report from Insights without analyzing', (
    tester,
  ) async {
    final cache = MemoryWeeklyReportCache();
    var analyses = 0;
    Widget app() => ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          (ref) => Stream.value(testSettings(today, goal: 480)),
        ),
        weeklyReportCacheProvider.overrideWithValue(cache),
        dashboardCheckinsProvider.overrideWith(
          (ref) => Stream.value([checkin(today)]),
        ),
        insightsSleepProvider.overrideWith(
          (ref, _) => Stream.value([night(wake, 390)]),
        ),
        weeklyAnalyzerProvider.overrideWithValue((_) async {
          analyses++;
          throw StateError('Opening a saved report must not run analysis');
        }),
      ],
      child: MaterialApp(
        theme: lightTheme,
        home: InsightsScreen(today: today),
      ),
    );
    Future<void> openArchive() async {
      await tester.tap(find.text('Сохранённые отчёты'));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openArchive();
    expect(find.text('Сохранённых отчётов пока нет.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    const saved = SavedWeeklyReport(
      start: '2026-10-19',
      end: '2026-10-25',
      fingerprint: 'old',
      report: WeeklyReport(
        headline: 'Сохранённый вывод за октябрь',
        recommendations: ['Сохранённый совет'],
        modelUsed: true,
        sleepGoalMinutes: 450,
      ),
    );
    expect(await cache.save(saved, owner: cache.owner), isTrue);
    await openArchive();
    final dates = find.text('19.10.2026 – 25.10.2026');
    await tester.tap(dates);
    await tester.pumpAndSettle();
    expect(dates, findsOneWidget);
    expect(find.text('Сохранённый вывод за октябрь'), findsOneWidget);
    expect(find.text('Сохранённый совет'), findsOneWidget);
    expect(find.text('Цель сна в отчёте — 7 ч 30 мин'), findsOneWidget);
    expect(find.text('День за днём'), findsNothing);
    expect(find.text('Обновить отчёт'), findsNothing);
    expect(analyses, 0);
  });
}
