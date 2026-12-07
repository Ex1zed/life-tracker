import 'package:life_tracker/data/local/app_database.dart';

UserSettings testSettings(DateTime now, {int goal = 480}) => UserSettings(
  id: 'settings',
  createdAt: now,
  updatedAt: now,
  needsSync: false,
  timezone: 'UTC',
  sleepGoalMinutes: goal,
  bedtime: 1380,
  windDownMinutes: 120,
  shareNotesWithAi: false,
);
