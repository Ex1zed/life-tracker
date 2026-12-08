import 'package:life_tracker/features/insights/weekly_report_cache.dart';

class MemoryWeeklyReportCache implements WeeklyReportCache {
  SavedWeeklyReport? saved;

  @override
  Future<SavedWeeklyReport?> read({String? start, String? end}) async {
    final item = saved;
    if (start == null && end == null) return item;
    return item != null && item.start == start && item.end == end ? item : null;
  }

  @override
  Stream<List<SavedWeeklyReport>> watchArchive() => Stream.value([?saved]);

  @override
  Future<String?> readOwner() async => 'test-owner';

  @override
  Future<bool> save(SavedWeeklyReport report, {required String? owner}) async {
    if (owner != await readOwner()) return false;
    saved = report;
    return true;
  }
}
