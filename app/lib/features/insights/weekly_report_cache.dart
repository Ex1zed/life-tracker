import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates.dart';
import '../../core/sleep_goal.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import '../auth/auth_controller.dart';
import 'insight_week.dart';
import 'weekly_report.dart';

/// The exact inputs sent to analysis, paired with the local date range.
/// The cache stores a digest, not a second copy of the input notes.
class WeeklyReportInput {
  WeeklyReportInput(List<InsightDay> days, [this.goal = legacySleepGoalMinutes])
    : start = toDateKey(days.first.date),
      end = toDateKey(days.last.date),
      _weekData = {
        'first_weekday': days.first.date.weekday,
        'days': [
          for (var i = 0; i < days.length; i++) days[i].toModelData(i + 1),
        ],
      };

  final String start;
  final String end;
  final int goal;
  final Map<String, Object?> _weekData;
  Map<String, Object?> get payload => {
    ..._weekData,
    'sleep_goal_minutes': goal,
  };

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
      report.sleepGoalMinutes == input.goal &&
      fingerprint == input.fingerprint;

  Map<String, Object?> toJson() => {
    'start': start,
    'end': end,
    'fingerprint': fingerprint,
    'report': report.toJson(),
  };
}

abstract interface class WeeklyReportCache {
  Future<SavedWeeklyReport?> read({String? start, String? end});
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
  static const _legacy = 'insights_weekly_report_v1';
  static const _key = 'insights_weekly_reports_v2';

  Object? _decode(String? raw) {
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  SavedWeeklyReport? _entry(Object? json) {
    try {
      return json is Map<String, dynamic>
          ? SavedWeeklyReport.fromJson(json)
          : null;
    } on FormatException {
      return null;
    }
  }

  List<SavedWeeklyReport> _archive(String? raw, String? legacyRaw) {
    final json = _decode(raw);
    final items = json is List
        ? json.map(_entry).nonNulls.toList()
        : <SavedWeeklyReport>[];
    final legacy = _entry(_decode(legacyRaw));
    if (legacy != null &&
        !items.any(
          (item) => item.start == legacy.start && item.end == legacy.end,
        )) {
      items.add(legacy);
    }
    return items;
  }

  @override
  Future<SavedWeeklyReport?> read({String? start, String? end}) =>
      _db.transaction(() async {
        if (await readOwner() == null) return null;
        final items = _archive(
          await _db.readSyncValue(_key),
          await _db.readSyncValue(_legacy),
        );
        return start == null && end == null
            ? items.firstOrNull
            : items
                  .where((item) => item.start == start && item.end == end)
                  .firstOrNull;
      });

  @override
  Stream<List<SavedWeeklyReport>> watchArchive() =>
      (_db.select(_db.syncState)..where(
            (row) => row.name.isIn([_key, _legacy, AuthController.ownerKey]),
          ))
          .watch()
          .map((rows) {
            final values = {for (final row in rows) row.name: row.value};
            if (values[AuthController.ownerKey] == null) return [];
            return _archive(values[_key], values[_legacy])
              ..sort((a, b) => b.end.compareTo(a.end));
          });

  @override
  Future<String?> readOwner() => _db.readSyncValue(AuthController.ownerKey);

  /// Local only. Auth's normal account reset also clears this database row.
  /// Compare owners again after analysis so a late reply can't leak across accounts.
  @override
  Future<bool> save(
    SavedWeeklyReport report, {
    required String? owner,
  }) => _db.transaction(() async {
    if (owner == null || owner != await readOwner()) return false;
    final retained = _archive(await _db.readSyncValue(_key), null)
        .where((item) => item.start != report.start || item.end != report.end)
        .take(13);
    await _db.writeSyncValue(
      _key,
      jsonEncode([report.toJson(), for (final item in retained) item.toJson()]),
    );
    return true;
  });
}
