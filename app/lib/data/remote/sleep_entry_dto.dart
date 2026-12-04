import '../local/app_database.dart';
import '../local/tables.dart';

/// A sleep entry as the API sends and receives it (JSON, snake_case, UTC).
class SleepEntryDto {
  const SleepEntryDto({
    required this.id,
    required this.sleepStart,
    required this.sleepEnd,
    required this.source,
    required this.quality,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
    required this.deletedAt,
  });

  final String id;
  final DateTime sleepStart;
  final DateTime sleepEnd;
  final SleepSource source;
  final int? quality;
  final String? note;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  factory SleepEntryDto.fromJson(Map<String, dynamic> json) => SleepEntryDto(
    id: json['id'] as String,
    sleepStart: DateTime.parse(json['sleep_start'] as String),
    sleepEnd: DateTime.parse(json['sleep_end'] as String),
    source: SleepSource.values.byName(json['source'] as String),
    quality: json['quality'] as int?,
    note: json['note'] as String?,
    createdAt: DateTime.parse(json['created_at'] as String),
    updatedAt: DateTime.parse(json['updated_at'] as String),
    deletedAt: json['deleted_at'] == null
        ? null
        : DateTime.parse(json['deleted_at'] as String),
  );

  factory SleepEntryDto.fromRow(SleepEntry row) => SleepEntryDto(
    id: row.id,
    sleepStart: row.sleepStart,
    sleepEnd: row.sleepEnd,
    source: row.source,
    quality: row.quality,
    note: row.note,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    deletedAt: row.deletedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'sleep_start': sleepStart.toUtc().toIso8601String(),
    'sleep_end': sleepEnd.toUtc().toIso8601String(),
    'source': source.name,
    'quality': quality,
    'note': note,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'deleted_at': deletedAt?.toUtc().toIso8601String(),
  };
}
