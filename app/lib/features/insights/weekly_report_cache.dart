import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import '../auth/auth_controller.dart';
import 'insight_week.dart';
import 'weekly_report.dart';

/// The exact inputs sent to analysis, paired with the local date range.
/// The cache stores a digest, not a second copy of the input notes.
class WeeklyReportInput {
  WeeklyReportInput(List<InsightDay> days, this.sleepGoalMinutes)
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
  Future<SavedWeeklyReport?> read();
  Future<String?> readOwner();
  Future<bool> save(SavedWeeklyReport report, {required String? owner});
}

final weeklyReportCacheProvider = Provider<WeeklyReportCache>(
  (ref) => LocalWeeklyReportCache(ref.watch(appDatabaseProvider)),
);

class LocalWeeklyReportCache implements WeeklyReportCache {
  const LocalWeeklyReportCache(this._db);

  final AppDatabase _db;
  static const _key = 'insights_weekly_report_v1';

  @override
  Future<SavedWeeklyReport?> read() => _db.transaction(() async {
    if (await readOwner() == null) return null;
    final raw = await _db.readSyncValue(_key);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      return json is Map<String, dynamic>
          ? SavedWeeklyReport.fromJson(json)
          : null;
    } on FormatException {
      return null;
    }
  });

  @override
  Future<String?> readOwner() => _db.readSyncValue(AuthController.ownerKey);

  /// Local only. Auth's normal account reset also clears this database row.
  /// Compare owners again after analysis so a late reply can't leak across accounts.
  @override
  Future<bool> save(SavedWeeklyReport report, {required String? owner}) =>
      _db.transaction(() async {
        if (owner == null || owner != await readOwner()) return false;
        await _db.writeSyncValue(_key, jsonEncode(report.toJson()));
        return true;
      });
}
