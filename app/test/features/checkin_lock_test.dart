import 'package:life_tracker/features/settings/settings_providers.dart';

import '../helpers/test_settings.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/dates.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/providers.dart';
import 'package:life_tracker/data/repositories/checkin_repository.dart';
import 'package:life_tracker/features/checkin/checkin_screen.dart';
import 'package:life_tracker/features/checkin/score_row.dart';
import 'package:life_tracker/features/dashboard/dashboard_providers.dart';
import 'package:life_tracker/features/insights/insight_week.dart';
import 'package:life_tracker/features/insights/insights_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'package:life_tracker/features/insights/weekly_report_cache.dart';

import '../helpers/memory_weekly_report_cache.dart';

class _Checkins implements CheckinRepository {
  _Checkins(this.currentTime, this.entry);

  @override
  DateTime currentTime;

  final DailyCheckin entry;

  @override
  Stream<DailyCheckin?> watchForDate(String date) =>
      Stream.value(date == entry.date ? entry : null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'a historical check-in stays editable until 24h then shows saved values',
    (tester) async {
      final created = DateTime(2026, 12, 6, 23, 45);
      final deadline = checkinEditDeadline(created);
      final repo = _Checkins(
        deadline.subtract(const Duration(seconds: 10)),
        DailyCheckin(
          id: 'checkin',
          date: toDateKey(created),
          mood: 6,
          energy: 7,
          productivity: 8,
          note: 'Saved note',
          createdAt: created,
          updatedAt: created,
          needsSync: false,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [checkinRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(
            theme: lightTheme,
            home: CheckinScreen(date: created),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Обновить'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).readOnly,
        isFalse,
      );
      await tester.enterText(find.byType(TextField), 'Unsaved change');

      repo.currentTime = deadline;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      expect(find.text(checkinLockedMessage), findsOneWidget);
      expect(find.text('Обновить'), findsNothing);
      final note = tester.widget<TextField>(find.byType(TextField));
      expect(note.readOnly, isTrue);
      expect(note.controller!.text, 'Saved note');
      expect(
        tester
            .widgetList<ScoreRow>(find.byType(ScoreRow))
            .every((row) => row.onChanged == null),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a locked entry opens for viewing from Insights', (tester) async {
    final today = DateTime(2026, 12, 7, 10);
    final created = today.subtract(const Duration(days: 3));
    final entry = DailyCheckin(
      id: 'checkin',
      date: toDateKey(created),
      mood: 8,
      energy: 7,
      productivity: 6,
      note: 'Original note',
      createdAt: created,
      updatedAt: created,
      needsSync: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkinRepositoryProvider.overrideWithValue(_Checkins(today, entry)),
          settingsProvider.overrideWith(
            (ref) => Stream.value(testSettings(today, goal: 450)),
          ),
          weeklyReportCacheProvider.overrideWithValue(
            MemoryWeeklyReportCache(),
          ),
          dashboardCheckinsProvider.overrideWith(
            (ref) => Stream.value([entry]),
          ),
          insightsSleepProvider.overrideWith((ref, _) => Stream.value([])),
        ],
        child: MaterialApp(
          theme: lightTheme,
          home: InsightsScreen(today: today),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entryDate = find.text(formatLongDate(created));
    await tester.scrollUntilVisible(entryDate.hitTestable(), 100);
    await tester.tap(entryDate);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Открыть чек-ин'), 100);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Открыть чек-ин'));
    await tester.pumpAndSettle();

    expect(find.text(checkinLockedMessage), findsOneWidget);
    expect(find.text('Original note'), findsOneWidget);
    expect(find.text('Обновить'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
