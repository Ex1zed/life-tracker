import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/data/health/health_sleep_service.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/providers.dart';
import 'package:life_tracker/features/sleep/sleep_providers.dart';
import 'package:life_tracker/features/sleep/sleep_screen.dart';

class _HealthService implements HealthSleepService {
  final requests = <Completer<HealthSleepImportResult>>[];

  @override
  Future<HealthSleepImportResult> importLatestSleep() {
    final request = Completer<HealthSleepImportResult>();
    requests.add(request);
    return request.future;
  }
}

void main() {
  const label = 'Импортировать из Apple Health';
  Widget screen(_HealthService service) => ProviderScope(
    overrides: [
      healthSleepServiceProvider.overrideWithValue(service),
      sleepEntriesProvider.overrideWith((ref) => Stream.value(<SleepEntry>[])),
    ],
    child: MaterialApp(theme: lightTheme, home: const SleepScreen()),
  );

  testWidgets('Android offers manual sleep entry', (tester) async {
    await tester.pumpWidget(screen(_HealthService()));
    await tester.pumpAndSettle();
    expect(find.text(label), findsNothing);
    expect(find.text('Добавить сон вручную'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'iOS waits for the current import and allows retry after an error',
    (tester) async {
      final service = _HealthService();
      await tester.pumpWidget(screen(service));
      await tester.pumpAndSettle();

      await tester.tap(find.text(label));
      await tester.tap(find.text(label));
      await tester.pump();
      expect(service.requests, hasLength(1));
      expect(find.text('Импортируем…'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byWidgetPredicate((widget) => widget is OutlinedButton),
            )
            .onPressed,
        isNull,
      );

      service.requests.single.completeError(StateError('Ошибка чтения'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Не удалось импортировать сон'),
        findsOneWidget,
      );
      await tester.tap(find.text(label));
      expect(service.requests, hasLength(2));
      service.requests.last.complete(HealthSleepImportResult.alreadyImported);
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
