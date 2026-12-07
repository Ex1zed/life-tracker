import 'package:life_tracker/features/insights/weekly_report_cache.dart';

class MemoryWeeklyReportCache implements WeeklyReportCache {
  SavedWeeklyReport? saved;
  String owner = 'test-owner';
  final _reports = <(String, String), SavedWeeklyReport>{};

  @override
  Future<SavedWeeklyReport?> read({
    required String start,
    required String end,
  }) async => _reports[(start, end)];

  @override
  Stream<List<SavedWeeklyReport>> watchArchive() =>
      Stream.value(_reports.values.toList());

  @override
  Future<String?> readOwner() async => owner;

  @override
  Future<bool> save(SavedWeeklyReport report, {required String? owner}) async {
    if (owner != await readOwner()) return false;
    saved = report;
    _reports[(report.start, report.end)] = report;
    return true;
  }
}
