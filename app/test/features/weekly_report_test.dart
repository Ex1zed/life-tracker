import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:material_ui/material_ui.dart';

const chart = {
  'short_days': 3,
  'long_days': 4,
  'metrics': [
    {'metric': 'mood', 'short_average': 5.3, 'long_average': 7.2},
    {'metric': 'energy', 'short_average': 4.3, 'long_average': 7.8},
    {'metric': 'productivity', 'short_average': 4.7, 'long_average': 7.8},
  ],
};

void main() {
  testWidgets(
    'a phone shows three comparisons, two actions and a folded example',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 750));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final report = WeeklyReport.fromJson({
        'headline': 'После коротких ночей все три оценки были ниже.',
        'comparison': chart,
        'recommendations': [
          'Закончите работу на 30 минут раньше.',
          'Отметьте нагрузку в заметке.',
        ],
        'day_example': 'Среда: сон 8 ч 15 мин.',
        'note_context': 'Утром поработал без спешки.',
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme,
          home: Scaffold(
            body: ListView(children: [WeeklyReportSections(report: report)]),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      for (final text in [
        'Главное за неделю',
        'На чём основан вывод',
        'Меньше 7 ч',
        '7 ч и больше',
        'Настроение',
        'Энергия',
        'Продуктивность',
        '5,3',
        '7,2',
        '4,3',
        '4,7',
        'Что попробовать на следующей неделе',
        'Закончите работу на 30 минут раньше.',
        'Отметьте нагрузку в заметке.',
      ]) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.text('Утром поработал без спешки.'), findsNothing);
      final more = find.text('Почему такой вывод?');
      await tester.scrollUntilVisible(more, 180);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Утром поработал без спешки.'), findsOneWidget);
      expect(find.text('Среда: сон 8 ч 15 мин.'), findsOneWidget);
    },
  );

  test('accepts a legacy analysis and does not invent a comparison', () {
    final report = WeeklyReport.fromJson({
      'summary': 'Сводка',
      'next_step': 'Заполните чек-ин.',
    });
    expect(report.headline, 'Сводка');
    expect(report.comparison, isNull);
    expect(report.recommendations, ['Заполните чек-ин.']);
    expect(
      WeekComparison.fromJson({'short_days': 1, 'long_days': 4, 'metrics': []}),
      isNull,
    );
  });
}
