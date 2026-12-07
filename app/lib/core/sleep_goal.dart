const legacySleepGoalMinutes = 7 * 60;
final sleepGoalOptions = [
  for (int minutes = 4 * 60; minutes <= 12 * 60; minutes += 30) minutes,
];

String formatSleepGoal(int minutes) {
  final hours = minutes ~/ 60;
  final remainder = minutes % 60;
  return remainder == 0 ? '$hours ч' : '$hours ч $remainder мин';
}
