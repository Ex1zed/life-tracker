import 'dart:math';

import 'package:dio/dio.dart';

import '../local/app_database.dart';
import '../remote/checkin_dto.dart';
import '../remote/sleep_entry_dto.dart';
import '../remote/sync_api.dart';
import '../repositories/checkin_repository.dart';
import '../repositories/sleep_repository.dart';

/// Two-way sync of check-ins and sleep entries.
class SyncService {
  // Callers still pass api:, checkins:, sleepEntries:, db:.
  SyncService({
    required this._api,
    required this._checkins,
    required this._sleepEntries,
    required this._db,
  });

  final SyncApi _api;
  final CheckinRepository _checkins;
  final SleepRepository _sleepEntries;
  final AppDatabase _db;

  static const _cursorKey = 'sync_cursor';
  static const _batchSize = 500; // the server accepts at most 500 per push

  Future<bool>? _running;
  bool _syncRequested = false;

  /// If the server cannot be reached, unsent rows stay pending for next time.
  /// Expired edits explicitly rejected by the server are reconciled instead.
  Future<bool> syncNow() {
    _syncRequested = true;
    return _running ??= _run();
  }

  Future<bool> _run() async {
    try {
      // Saves during a network request need another pass over the local queue.
      do {
        _syncRequested = false;
        await _push();
        await _pull();
      } while (_syncRequested);
      return true;
    } on DioException {
      return false; // offline, server down, or rejected: try again later
    } finally {
      _running = null;
    }
  }

  Future<void> _push() async {
    final pending = await _checkins.pendingSync();
    for (var start = 0; start < pending.length; start += _batchSize) {
      final batch = pending.sublist(
        start,
        min(start + _batchSize, pending.length),
      );
      final locked = await _api.pushChanges(
        checkins: batch.map(CheckinDto.fromRow).toList(),
      );
      await _checkins.markSynced(batch, lockedCheckins: locked);
    }

    final pendingSleep = await _sleepEntries.pendingSync();
    for (var start = 0; start < pendingSleep.length; start += _batchSize) {
      final batch = pendingSleep.sublist(
        start,
        min(start + _batchSize, pendingSleep.length),
      );
      await _api.pushChanges(
        sleepEntries: batch.map(SleepEntryDto.fromRow).toList(),
      );
      await _sleepEntries.markSynced(batch);
    }
  }

  Future<void> _pull() async {
    var cursor = await _db.readSyncValue(_cursorKey);
    while (true) {
      final page = await _api.pullChanges(since: cursor);
      await _checkins.applyRemote(page.checkins);
      await _sleepEntries.applyRemote(page.sleepEntries);
      if (page.cursor != null) {
        cursor = page.cursor;
        await _db.writeSyncValue(_cursorKey, cursor!);
      }
      if (!page.hasMore) break;
    }
  }
}
