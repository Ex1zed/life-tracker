import 'package:dio/dio.dart';

import 'checkin_dto.dart';
import 'sleep_entry_dto.dart';

/// One page of check-ins and sleep entries from GET /sync/pull.
class PulledChanges {
  const PulledChanges({
    required this.checkins,
    required this.sleepEntries,
    required this.cursor,
    required this.hasMore,
  });

  final List<CheckinDto> checkins;
  final List<SleepEntryDto> sleepEntries;

  /// Opaque server cursor: we store it and send it back as `since`.
  final String? cursor;
  final bool hasMore;
}

/// HTTP calls of the sync API. Errors are DioException; SyncService handles them.
class SyncApi {
  SyncApi(this._dio);

  final Dio _dio;

  /// Server versions of check-ins whose edit window has expired.
  Future<List<CheckinDto>> pushChanges({
    List<CheckinDto> checkins = const [],
    List<SleepEntryDto> sleepEntries = const [],
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/sync/push',
      data: {
        'checkins': [for (final item in checkins) item.toJson()],
        'sleep_entries': [for (final item in sleepEntries) item.toJson()],
      },
    );
    return [
      for (final item in response.data?['locked_checkins'] as List? ?? const [])
        CheckinDto.fromJson(item as Map<String, dynamic>),
    ];
  }

  Future<PulledChanges> pullChanges({String? since}) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/sync/pull',
      // ?since: the key is left out entirely when since is null.
      queryParameters: {'since': ?since},
    );
    final body = response.data!;
    final sleepEntries = body['sleep_entries'] as List? ?? const [];
    return PulledChanges(
      checkins: [
        for (final item in body['checkins'] as List)
          CheckinDto.fromJson(item as Map<String, dynamic>),
      ],
      sleepEntries: [
        for (final item in sleepEntries)
          SleepEntryDto.fromJson(item as Map<String, dynamic>),
      ],
      cursor: body['cursor'] as String?,
      hasMore: body['has_more'] as bool,
    );
  }
}
