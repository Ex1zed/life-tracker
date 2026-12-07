import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';

DateTime weekStart(DateTime today) =>
    DateTime(today.year, today.month, today.day - 6);

final insightsSleepProvider = StreamProvider.autoDispose
    .family<List<SleepEntry>, String>(
      (ref, start) =>
          ref.watch(sleepRepositoryProvider).watchSince(DateTime.parse(start)),
    );

class InsightDay {
  const InsightDay(this.date, this.checkin, this.sleep);
  final DateTime date;
  final DailyCheckin? checkin;
  final SleepEntry? sleep;

  int? get sleepMinutes =>
      sleep?.sleepEnd.difference(sleep!.sleepStart).inMinutes;
  bool get matched => sleep != null && checkin != null;

  String? get noteForAnalysis {
    final note = checkin?.note?.trim();
    if (note == null || note.isEmpty) return null;
    // Keep requests small enough for a week of notes on the local model.
    return String.fromCharCodes(note.runes.take(500));
  }

  Map<String, Object> toModelData(int day) => {
    'day': day,
    if (checkin case final scores?) ...{
      'mood': scores.mood,
      'energy': scores.energy,
      'productivity': scores.productivity,
      'note': ?noteForAnalysis,
    },
    'sleep_minutes': ?sleepMinutes,
    'sleep_quality': ?sleep?.quality,
  };
}

/// Nights belong to the local day of waking. The longest interval is the main
/// sleep; this avoids adding naps or counting overlapping manual/Health rows.
List<InsightDay> buildInsightWeek(
  DateTime today,
  List<DailyCheckin> checkins,
  List<SleepEntry> sleep,
) {
  final start = weekStart(today);
  final scores = {
    for (final row in checkins)
      if (row.deletedAt == null) row.date: row,
  };
  final nights = <String, SleepEntry>{};
  for (final entry in sleep) {
    final minutes = entry.sleepEnd.difference(entry.sleepStart).inMinutes;
    if (entry.deletedAt != null || minutes < 1 || minutes > 1440) continue;
    final day = toDateKey(entry.sleepEnd.toLocal());
    final old = nights[day];
    final oldDuration = old?.sleepEnd.difference(old.sleepStart);
    final duration = entry.sleepEnd.difference(entry.sleepStart);
    if (oldDuration == null ||
        duration > oldDuration ||
        (duration == oldDuration &&
            old?.quality == null &&
            entry.quality != null)) {
      nights[day] = entry;
    }
  }
  return List.generate(7, (i) {
    final date = DateTime(start.year, start.month, start.day + i);
    final key = toDateKey(date);
    return InsightDay(date, scores[key], nights[key]);
  }, growable: false);
}
