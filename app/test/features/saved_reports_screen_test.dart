import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/features/insights/saved_reports_screen.dart';
import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:life_tracker/features/insights/weekly_report_cache.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/memory_weekly_report_cache.dart';

void main() {
  for (final scale in [1.5, 2.0]) {
    testWidgets('archive titles fit at 375 pt with ${scale}x text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 750);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final cache = MemoryWeeklyReportCache();
      await cache.save(
        const SavedWeeklyReport(
          start: '2026-10-19',
          end: '2026-10-25',
          fingerprint: 'synthetic',
          report: WeeklyReport(
            headline: 'Сохранённый вывод',
            recommendations: ['Сохранённый совет'],
            modelUsed: false,
          ),
        ),
        owner: cache.owner,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [weeklyReportCacheProvider.overrideWithValue(cache)],
          child: MaterialApp(
            theme: lightTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SavedReportsScreen(),
                    ),
                  ),
                  child: const Text('Открыть архив'),
                ),
              ),
            ),
          ),
        ),
      );
      void expectFullTitle(String text) {
        final title = tester.renderObject<RenderParagraph>(find.text(text));
        final toolbar = tester.widget<AppBar>(find.byType(AppBar));
        expect(title.textScaler.scale(1), scale);
        expect(title.didExceedMaxLines, isFalse);
        expect(title.size.height, lessThanOrEqualTo(toolbar.toolbarHeight!));
      }

      await tester.tap(find.text('Открыть архив'));
      await tester.pumpAndSettle();
      expectFullTitle('Сохранённые отчёты');
      await tester.tap(find.text('19.10.2026 – 25.10.2026'));
      await tester.pumpAndSettle();
      expectFullTitle('Отчёт за неделю');
      expect(find.text('Сохранённый вывод'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
