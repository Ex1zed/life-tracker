const defaultSleepGoalMinutes = 480;
const legacySleepGoalMinutes = 420;
const sleepGoalOptions = [
  240,
  270,
  300,
  330,
  360,
  390,
  420,
  450,
  480,
  510,
  540,
  570,
  600,
  630,
  660,
  690,
  720,
];

String formatSleepGoal(int minutes) {
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours ч' : '$hours ч $rest мин';
}
