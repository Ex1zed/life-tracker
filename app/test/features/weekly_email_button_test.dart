import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/data/providers.dart';
import 'package:life_tracker/features/insights/weekly_report.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_http.dart';

void main() {
  testWidgets('only confirmed, signed sections are sent once', (tester) async {
    final reply = Completer<ResponseBody>();
    final adapter = FakeAdapter((_) => reply.future);
    final dio = Dio()..httpClientAdapter = adapter;
    final safe = {
      'headline': 'Вывод',
      'recommendations': ['Первый шаг', 'Второй шаг'],
      'email_signature': 'a' * 64,
    };
    final report = WeeklyReport.fromJson({
      ...safe,
      'day_example': 'Личные данные',
      'note_context': 'Секретная запись',
    });
    final restored = WeeklyReport.fromJson(report.toJson());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(dio)],
        child: MaterialApp(
          theme: darkTheme,
          home: Scaffold(
            body: ListView(children: [WeeklyReportSections(report: restored)]),
          ),
        ),
      ),
    );
    final button = find.text('Отправить сводку на почту');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправка…'));
    await tester.pump();
    final request = adapter.requests.single;
    expect(request.method, 'POST');
    expect(request.path, '/insights/weekly/email');
    expect(request.data, safe);
    expect(request.followRedirects, isFalse);
    reply.complete(ResponseBody.fromString('', 204));
    await tester.pumpAndSettle();
    expect(find.text('Сводка отправлена на почту.'), findsOneWidget);
    expect(button, findsOneWidget);
  });
}
