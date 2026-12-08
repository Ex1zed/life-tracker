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
    testWidgets('titles are not clipped at ${scale}x', (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final cache = MemoryWeeklyReportCache()
        ..saved = const SavedWeeklyReport(
          start: '2026-11-30',
          end: '2026-12-06',
          fingerprint: 'fixture',
          report: WeeklyReport(
            headline: 'Тестовый вывод',
            recommendations: ['Один небольшой шаг'],
            modelUsed: true,
          ),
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
            home: const SavedReportsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      void checkTitle(String label) {
        final title = find.text(label);
        final titleRect = tester.getRect(title);
        final bar = tester.getRect(find.byType(AppBar));
        expect(titleRect.top, greaterThanOrEqualTo(bar.top));
        expect(titleRect.bottom, lessThanOrEqualTo(bar.bottom));
        final context = tester.element(title);
        final painter = TextPainter(
          text: TextSpan(text: label, style: tester.widget<Text>(title).style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: titleRect.width);
        expect(titleRect.height, greaterThanOrEqualTo(painter.height - 1));
        painter.dispose();
        expect(tester.takeException(), isNull);
      }

      checkTitle('Сохранённые отчёты');
      await tester.tap(find.text('30.11.2026 – 06.12.2026'));
      await tester.pumpAndSettle();
      checkTitle('Отчёт за неделю');
      expect(find.text('Тестовый вывод'), findsOneWidget);
    });
  }
}
