import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/dates.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/local/tables.dart';
import 'package:life_tracker/features/auth/auth_controller.dart';
import 'package:life_tracker/features/insights/insight_week.dart';
import 'package:life_tracker/features/insights/weekly_analysis_card.dart';
import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:life_tracker/features/insights/weekly_report_cache.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/memory_weekly_report_cache.dart';

class _Session extends AuthController {
  @override
  Future<bool> build() async => true;

  void setSignedIn(bool signedIn) => state = AsyncData(signedIn);
}

class _UnavailableCache extends MemoryWeeklyReportCache {
  int saveCalls = 0;

  @override
  Future<SavedWeeklyReport?> read({
    required String start,
    required String end,
  }) async {
    throw StateError('Cache read failed');
  }

  @override
  Future<String?> readOwner() async {
    throw StateError('Owner lookup failed');
  }

  @override
  Future<bool> save(SavedWeeklyReport report, {required String? owner}) async {
    saveCalls++;
    return false;
  }
}

void main() {
  final today = DateTime(2026, 12, 7, 9);
  final tomorrow = DateTime(2026, 12, 8, 9);
  List<InsightDay> week({
    int? quality,
    String note = 'One day',
    DateTime? end,
  }) => buildInsightWeek(
    end ?? today,
    [
      DailyCheckin(
        id: 'checkin',
        date: toDateKey(today),
        createdAt: today,
        updatedAt: today,
        mood: 5,
        energy: 7,
        productivity: 8,
        note: note,
        needsSync: false,
      ),
    ],
    [
      SleepEntry(
        id: 'sleep',
        createdAt: today,
        updatedAt: today,
        needsSync: false,
        sleepStart: today.subtract(const Duration(hours: 7)),
        sleepEnd: today,
        source: SleepSource.manual,
        quality: quality,
      ),
    ],
  );

  const initial = WeeklyReport(
    headline: 'Original report',
    sleepGoalMinutes: 450,
    comparison: WeekComparison(2, 2, {
      'mood': (5, 6),
      'energy': (4, 7),
      'productivity': (5, 8),
    }),
    recommendations: ['One', 'Two'],
    modelUsed: true,
  );
  const updated = WeeklyReport(
    headline: 'Updated report',
    sleepGoalMinutes: 450,
    recommendations: ['One', 'Two'],
    modelUsed: true,
  );

  Widget page(
    MemoryWeeklyReportCache cache,
    WeeklyAnalyzer? analyze,
    ValueNotifier<List<InsightDay>> days, {
    int goal = 450,
    _Session? session,
  }) => ProviderScope(
    overrides: [
      if (session != null) authControllerProvider.overrideWith(() => session),
      weeklyReportCacheProvider.overrideWithValue(cache),
      weeklyAnalyzerProvider.overrideWithValue(analyze),
    ],
    child: MaterialApp(
      theme: lightTheme,
      home: Scaffold(
        body: SingleChildScrollView(
          child: ValueListenableBuilder<List<InsightDay>>(
            valueListenable: days,
            builder: (_, current, _) =>
                WeeklyAnalysisCard(days: current, sleepGoalMinutes: goal),
          ),
        ),
      ),
    ),
  );

  testWidgets('restores a cached report without calling the analyzer', (
    tester,
  ) async {
    final cache = MemoryWeeklyReportCache();
    final days = ValueNotifier(week());
    addTearDown(days.dispose);
    var calls = 0;
    await tester.pumpWidget(
      page(cache, (_) async {
        calls++;
        return initial;
      }, days),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('Проанализировать'));
    await tester.pumpAndSettle();
    expect(find.text('Original report'), findsOneWidget);
    expect(cache.saved, isNotNull);
    expect(calls, 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(cache, null, days));
    await tester.pumpAndSettle();
    expect(find.text('Original report'), findsOneWidget);
    expect(find.text('Отчёт за 01.12.2026 – 07.12.2026'), findsOneWidget);
    expect(find.textContaining('Данные изменились'), findsNothing);
    expect(calls, 1);
    await tester.pumpWidget(page(cache, null, days, goal: 480));
    await tester.pumpAndSettle();
    expect(find.textContaining('Данные изменились'), findsOneWidget);
    expect(find.text('Меньше 7 ч 30 мин'), findsOneWidget);
    expect(find.text('7 ч 30 мин и больше'), findsOneWidget);

    days.value = week(end: tomorrow);
    await tester.pumpAndSettle();
    expect(find.text('Original report'), findsNothing);
  });

  final request = RequestOptions(path: '/insights/weekly');
  for (final failure in [
    DioException(
      requestOptions: request,
      type: DioExceptionType.connectionError,
    ),
    DioException(
      requestOptions: request,
      type: DioExceptionType.receiveTimeout,
    ),
    DioException(
      requestOptions: request,
      response: Response<void>(requestOptions: request, statusCode: 503),
      type: DioExceptionType.badResponse,
    ),
  ]) {
    testWidgets(
      'retries once with current inputs after ${failure.type.name} ${failure.response?.statusCode ?? ''}',
      (tester) async {
        final cache = MemoryWeeklyReportCache();
        final days = ValueNotifier(week(quality: 4));
        addTearDown(days.dispose);
        var calls = 0;
        final pending = Completer<WeeklyReport>();
        await tester.pumpWidget(
          page(cache, (payload) async {
            switch (++calls) {
              case 1:
                return initial;
              case 2:
                throw failure;
              default:
                final row = (payload['days'] as List).last as Map;
                expect(row['note'], 'Changed before retry');
                return pending.future;
            }
          }, days),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Проанализировать'));
        await tester.pumpAndSettle();

        days.value = week(quality: 8);
        await tester.pumpAndSettle();
        expect(find.textContaining('Данные изменились'), findsOneWidget);
        expect(calls, 1);

        await tester.ensureVisible(find.text('Обновить отчёт'));
        await tester.tap(find.text('Обновить отчёт'));
        await tester.pumpAndSettle();
        expect(find.text(weeklyAnalysisError(failure)), findsOneWidget);
        expect(find.text('Original report'), findsOneWidget);
        expect(cache.saved!.report.headline, 'Original report');

        days.value = week(quality: 8, note: 'Changed before retry');
        await tester.pumpAndSettle();
        expect(calls, 2);
        final retry = find.text('Повторить анализ');
        await tester.ensureVisible(retry);
        await tester.pump();
        await tester.tap(retry);
        await tester.tap(
          retry,
        ); // Two taps before the disabled button rebuilds.
        await tester.pumpAndSettle();
        expect(calls, 3);
        days.value = week(quality: 8, note: 'Changed during analysis');
        await tester.pumpAndSettle();
        pending.complete(updated);
        await tester.pumpAndSettle();
        expect(calls, 3);
        expect(find.text('Updated report'), findsOneWidget);
        expect(find.textContaining('Данные изменились'), findsOneWidget);
        expect(
          cache.saved!.matches(
            WeeklyReportInput(
              week(quality: 8, note: 'Changed before retry'),
              450,
            ),
          ),
          isTrue,
        );
        expect(
          cache.saved!.matches(WeeklyReportInput(days.value, 450)),
          isFalse,
        );
      },
    );
  }

  testWidgets('keeps one request per period and saves after leaving it', (
    tester,
  ) async {
    final cache = MemoryWeeklyReportCache();
    final periodA = week();
    final periodB = week(end: DateTime(2026, 11, 30));
    final days = ValueNotifier(periodA);
    addTearDown(days.dispose);
    final pending = Completer<WeeklyReport>();
    var calls = 0;
    await tester.pumpWidget(
      page(cache, (_) {
        calls++;
        return pending.future;
      }, days),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Проанализировать'));
    await tester.pumpAndSettle();

    days.value = periodB;
    await tester.pumpAndSettle();
    expect(find.text('Анализирую…'), findsNothing);
    expect(find.text('Original report'), findsNothing);
    days.value = periodA;
    await tester.pumpAndSettle();
    final loading = find.widgetWithText(TextButton, 'Анализирую…');
    expect(tester.widget<TextButton>(loading).onPressed, isNull);
    expect(calls, 1);

    // Complete while the card for A is absent.
    days.value = periodB;
    await tester.pumpAndSettle();
    pending.complete(initial);
    await tester.pumpAndSettle();
    expect(find.text('Original report'), findsNothing);
    expect(cache.saved!.matches(WeeklyReportInput(periodA, 450)), isTrue);
    expect(await cache.read(start: '2026-11-24', end: '2026-11-30'), isNull);

    days.value = periodA;
    await tester.pumpAndSettle();
    expect(find.text('Original report'), findsOneWidget);
    expect(find.text('Обновить отчёт'), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('a late response is discarded after the cache changes owner', (
    tester,
  ) async {
    final cache = MemoryWeeklyReportCache();
    final days = ValueNotifier(week());
    addTearDown(days.dispose);
    final pending = Completer<WeeklyReport>();
    await tester.pumpWidget(page(cache, (_) => pending.future, days));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Проанализировать'));
    await tester.pumpAndSettle();

    cache.owner = 'different-owner';
    pending.complete(initial);
    await tester.pumpAndSettle();
    expect(cache.saved, isNull);
    expect(find.text('Original report'), findsNothing);
    expect(find.text('Анализирую…'), findsNothing);
    expect(find.text('Проанализировать'), findsOneWidget);
  });

  testWidgets(
    'shows an unsaved preview during a cache failure and clears it on session change',
    (tester) async {
      final cache = _UnavailableCache();
      final days = ValueNotifier(week());
      addTearDown(days.dispose);
      final session = _Session();
      await tester.pumpWidget(
        page(cache, (_) async => updated, days, session: session),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Не удалось прочитать сохранённый отчёт.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Проанализировать'));
      await tester.pumpAndSettle();
      expect(find.text('Updated report'), findsOneWidget);
      expect(find.text('Отчёт не сохранился на устройстве.'), findsOneWidget);
      expect(cache.saveCalls, 0);

      session.setSignedIn(false);
      await tester.pumpAndSettle();
      session.setSignedIn(true);
      await tester.pumpAndSettle();
      expect(find.text('Updated report'), findsNothing);
      expect(cache.saved, isNull);
    },
  );

  testWidgets(
    'discards an unsaved response after session change with the period hidden',
    (tester) async {
      final cache = _UnavailableCache();
      final periodA = week();
      final days = ValueNotifier(periodA);
      addTearDown(days.dispose);
      final session = _Session();
      final pending = Completer<WeeklyReport>();
      await tester.pumpWidget(
        page(cache, (_) => pending.future, days, session: session),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Проанализировать'));
      await tester.pumpAndSettle();
      days.value = week(end: DateTime(2026, 11, 30));
      await tester.pumpAndSettle();

      session.setSignedIn(false);
      session.setSignedIn(true);
      pending.complete(updated);
      days.value = periodA;
      await tester.pumpAndSettle();
      expect(find.text('Updated report'), findsNothing);
      expect(find.text('Проанализировать'), findsOneWidget);
      expect(cache.saveCalls, 0);
    },
  );
}
