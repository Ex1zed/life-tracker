import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';

DateTime insightStart(DateTime end, int length) =>
    DateTime(end.year, end.month, end.day - length + 1);

DateTime weekStart(DateTime today) => insightStart(today, 7);

final insightsDayCheckinProvider = StreamProvider.autoDispose
    .family<List<DailyCheckin>, String>(
      (ref, date) => ref
          .watch(checkinRepositoryProvider)
          .watchForDate(date)
          .map((row) => [?row]),
    );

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

  String? _notePreview(int limit) {
    final note = noteForAnalysis;
    return note == null ? null : String.fromCharCodes(note.runes.take(limit));
  }

  Map<String, Object> toModelData(int day, {int noteLimit = 500}) => {
    'day': day,
    if (checkin case final scores?) ...{
      'mood': scores.mood,
      'energy': scores.energy,
      'productivity': scores.productivity,
      if (noteLimit > 0) 'note': ?_notePreview(noteLimit),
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
) => buildInsightPeriod(today, 7, checkins, sleep);

List<InsightDay> buildInsightPeriod(
  DateTime end,
  int length,
  List<DailyCheckin> checkins,
  List<SleepEntry> sleep,
) {
  final start = insightStart(end, length);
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
  return List.generate(length, (i) {
    final date = DateTime(start.year, start.month, start.day + i);
    final key = toDateKey(date);
    return InsightDay(date, scores[key], nights[key]);
  }, growable: false);
}
