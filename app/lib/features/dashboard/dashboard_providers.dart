import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import 'dashboard_stats.dart';

/// Check-ins of the last [dashboardHistoryDays] days; updates on every change.
final dashboardCheckinsProvider = StreamProvider<List<DailyCheckin>>((ref) {
  final now = DateTime.now();
  final from = DateTime(
    now.year,
    now.month,
    now.day - (dashboardHistoryDays - 1),
  );
  return ref.watch(checkinRepositoryProvider).watchSince(toDateKey(from));
});