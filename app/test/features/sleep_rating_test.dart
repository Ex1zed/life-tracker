import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/core/theme.dart';
import 'package:life_tracker/data/local/app_database.dart';
import 'package:life_tracker/data/local/tables.dart';
import 'package:life_tracker/data/providers.dart';
import 'package:life_tracker/data/repositories/sleep_repository.dart';
import 'package:life_tracker/data/sync/sync_service.dart';
import 'package:life_tracker/features/sleep/sleep_providers.dart';
import 'package:life_tracker/features/sleep/sleep_screen.dart';
import 'package:material_ui/material_ui.dart';

class _LocalSleep implements SleepRepository {
  ({String id, int quality})? saved;

  @override
  Future<void> saveQuality({required String id, required int quality}) async {
    saved = (id: id, quality: quality);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SlowSync implements SyncService {
  final done = Completer<bool>();
  int calls = 0;

  @override
  Future<bool> syncNow() {
    calls++;
    return done.future;
  }
}

void main() {
  testWidgets(
    'inline sleep rating has no star and saves without waiting for sync',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final date = DateTime(2026, 12, 7, 8);
      final entry = SleepEntry(
        id: 'test-sleep',
        createdAt: date,
        updatedAt: date,
        needsSync: false,
        sleepStart: date.subtract(const Duration(hours: 8)),
        sleepEnd: date,
        source: SleepSource.manual,
      );
      final repository = _LocalSleep();
      final sync = _SlowSync();
      addTearDown(() => sync.done.complete(false));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sleepEntriesProvider.overrideWith((ref) => Stream.value([entry])),
            sleepRepositoryProvider.overrideWithValue(repository),
            syncServiceProvider.overrideWithValue(sync),
          ],
          child: MaterialApp(theme: lightTheme, home: const SleepScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.star_outline), findsNothing);
      expect(find.text('выберите оценку'), findsOneWidget);
      expect(repository.saved, isNull);
      await tester.tap(find.byTooltip('Качество сна: больше'));
      await tester.pump();
      await tester.tap(find.text('Сохранить оценку'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(repository.saved, (id: 'test-sleep', quality: 6));
      expect(sync.calls, 1);
      expect(find.text('Как ты спал?'), findsNothing);
      expect(find.text('Оценка сна сохранена'), findsOneWidget);
    },
  );
}
