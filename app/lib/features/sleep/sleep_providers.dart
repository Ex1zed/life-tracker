import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/app_database.dart';
import '../../data/providers.dart';

/// Recent sleep entries; the screen refreshes when the local table changes.
final sleepEntriesProvider = StreamProvider<List<SleepEntry>>(
  (ref) => ref.watch(sleepRepositoryProvider).watchRecent(),
);
