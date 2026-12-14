import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import 'insight_week.dart';
import 'weekly_report.dart';

/// The exact inputs sent to analysis, paired with the local date range.
/// The cache stores a digest, not a second copy of the input notes.
class WeeklyReportInput {
  WeeklyReportInput(List<InsightDay> days, this.sleepGoalMinutes)
    : start = toDateKey(days.first.date),
      end = toDateKey(days.last.date),
      _weekData = _analysisInput(days);

  static Map<String, Object?> _analysisInput(List<InsightDay> days) {
    final sampledDays = days.length == 30
        ? days.reversed
              .where((day) => day.noteForAnalysis != null)
              .take(3)
              .toSet()
        : null;
    return {
      'first_weekday': days.first.date.weekday,
      'days': [
        for (var i = 0; i < days.length; i++)
          days[i].toModelData(
            i + 1,
            noteLimit: sampledDays == null
                ? 500
                : sampledDays.contains(days[i])
                ? 160
                : 0,
          ),
      ],
    };
  }

  final String start;
  final String end;
  final int sleepGoalMinutes;
  final Map<String, Object?> _weekData;
  Map<String, Object?> get payload => {
    ..._weekData,
    'sleep_goal_minutes': sleepGoalMinutes,
  };

  // Keep the original week digest so pre-goal reports still match at 7 hours.
  String get fingerprint =>
      sha256.convert(utf8.encode(jsonEncode(_weekData))).toString();
}

class SavedWeeklyReport {
  const SavedWeeklyReport({
    required this.start,
    required this.end,
    required this.fingerprint,
    required this.report,
  });

  factory SavedWeeklyReport.fromJson(Map<String, dynamic> json) {
    final start = json['start'];
    final end = json['end'];
    final fingerprint = json['fingerprint'];
    final report = json['report'];
    if (start is! String ||
        DateTime.tryParse(start) == null ||
        end is! String ||
        DateTime.tryParse(end) == null ||
        fingerprint is! String ||
        report is! Map<String, dynamic>) {
      throw const FormatException('Invalid saved weekly report');
    }
    return SavedWeeklyReport(
      start: start,
      end: end,
      fingerprint: fingerprint,
      report: WeeklyReport.fromJson(report),
    );
  }

  final String start;
  final String end;
  final String fingerprint;
  final WeeklyReport report;

  bool samePeriod(WeeklyReportInput input) =>
      start == input.start && end == input.end;

  bool matches(WeeklyReportInput input) =>
      samePeriod(input) &&
      report.sleepGoalMinutes == input.sleepGoalMinutes &&
      fingerprint == input.fingerprint;

  Map<String, Object?> toJson() => {
    'start': start,
    'end': end,
    'fingerprint': fingerprint,
    'report': report.toJson(),
  };
}

abstract interface class WeeklyReportCache {
  Future<SavedWeeklyReport?> read({required String start, required String end});
  Stream<List<SavedWeeklyReport>> watchArchive();
  Future<String?> readOwner();
  Future<bool> save(SavedWeeklyReport report, {required String? owner});
}

final weeklyReportCacheProvider = Provider<WeeklyReportCache>(
  (ref) => LocalWeeklyReportCache(ref.watch(appDatabaseProvider)),
);

class LocalWeeklyReportCache implements WeeklyReportCache {
  const LocalWeeklyReportCache(this._db);

  final AppDatabase _db;
  static const _reportLimit = 14;

  SavedWeeklyReport? _decodeReport(Object? json) {
    try {
      return json is Map<String, dynamic>
          ? SavedWeeklyReport.fromJson(json)
          : null;
    } on FormatException {
      return null;
    }
  }

  Object? _decodeJson(String? raw) {
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  List<SavedWeeklyReport> _decodeReports(String? raw) {
    final json = _decodeJson(raw);
    return json is List
        ? json.map(_decodeReport).nonNulls.toList()
        : <SavedWeeklyReport>[];
  }

  // Read only the active owner's rows in the same SQLite snapshot as the
  // owner marker. Old keys can still exist in a session restored after upgrade.
  Selectable<QueryRow> _activeArchive() => _db.customSelect(
    """
    SELECT coalesce(current_report.value, old_current.value) AS reports,
           coalesce(legacy_report.value, old_legacy.value) AS legacy
    FROM sync_state AS owner
    LEFT JOIN sync_state AS current_report ON current_report.name = ? || owner.value
    LEFT JOIN sync_state AS legacy_report ON legacy_report.name = ? || owner.value
    LEFT JOIN sync_state AS old_current ON old_current.name = ?
    LEFT JOIN sync_state AS old_legacy ON old_legacy.name = ?
    WHERE owner.name = ?
    """,
    variables: const [
      Variable(AppDatabase.reportsPrefix),
      Variable(AppDatabase.legacyReportPrefix),
      Variable(AppDatabase.reportArchiveKey),
      Variable(AppDatabase.legacyReportKey),
      Variable(AppDatabase.ownerKey),
    ],
    readsFrom: {_db.syncState},
  );

  List<SavedWeeklyReport> _archive(QueryRow? row) {
    if (row == null) return [];
    final reports = _decodeReports(row.readNullable<String>('reports'));
    final legacy = _decodeReport(
      _decodeJson(row.readNullable<String>('legacy')),
    );
    if (legacy != null &&
        !reports.any(
          (entry) => entry.start == legacy.start && entry.end == legacy.end,
        )) {
      reports.add(legacy);
    }
    return reports;
  }

  @override
  Stream<List<SavedWeeklyReport>> watchArchive() => _activeArchive()
      .watchSingleOrNull()
      .map((row) => _archive(row)..sort((a, b) => b.end.compareTo(a.end)));

  @override
  Future<SavedWeeklyReport?> read({
    required String start,
    required String end,
  }) async {
    final reports = _archive(await _activeArchive().getSingleOrNull());
    return reports
        .where((report) => report.start == start && report.end == end)
        .firstOrNull;
  }

  @override
  Future<String?> readOwner() => _db.readSyncValue(AppDatabase.ownerKey);

  /// Compare owners again after analysis so a late reply cannot cross accounts.
  @override
  Future<bool> save(SavedWeeklyReport report, {required String? owner}) =>
      _db.transaction(() async {
        if (owner == null || owner != await readOwner()) return false;
        await _db.scopeReportArchive();
        final key = '${AppDatabase.reportsPrefix}$owner';
        final retained = _decodeReports(await _db.readSyncValue(key)).where(
          (entry) => entry.start != report.start || entry.end != report.end,
        );
        await _db.writeSyncValue(
          key,
          jsonEncode([
            report.toJson(),
            for (final entry in retained.take(_reportLimit - 1)) entry.toJson(),
          ]),
        );
        return true;
      });
}
