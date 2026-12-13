import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/dates.dart';
import '../../data/providers.dart';
import '../auth/auth_controller.dart';
import 'insight_week.dart';
import 'weekly_report.dart';
import 'weekly_report_cache.dart';

typedef WeeklyAnalyzer = Future<WeeklyReport> Function(
  Map<String, Object?> stats,
);

/// Never submit insights through the regular API if it points to a public host.
bool isLocalInsightsApi(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !{'http', 'https'}.contains(uri.scheme)) return false;
  final host = uri.host.toLowerCase();
  if (host == 'localhost' || host == '::1') return true;
  final ip = host.split('.').map(int.tryParse).toList();
  if (ip.length != 4 || ip.any((n) => n == null || n < 0 || n > 255)) {
    return false;
  }
  if (ip[0] == 127 || host == '10.0.2.2') return true;
  // A real phone may use a private backend address, but only over TLS.
  return uri.scheme == 'https' &&
      (ip[0] == 10 ||
          (ip[0] == 192 && ip[1] == 168) ||
          (ip[0] == 172 && ip[1]! >= 16 && ip[1]! <= 31));
}

final weeklyAnalyzerProvider = Provider<WeeklyAnalyzer?>(
  (ref) => _createAnalyzer(ref, '/insights/weekly', 7),
);
final periodAnalyzerProvider = Provider.family<WeeklyAnalyzer?, int>(
  (ref, length) => _createAnalyzer(ref, '/insights/period', length),
);

WeeklyAnalyzer? _createAnalyzer(Ref ref, String path, int length) {
  if (!isLocalInsightsApi(apiBaseUrl)) return null;
  final dio = ref.watch(dioProvider);
  return (stats) async {
    final result = await dio.post<Map<String, dynamic>>(
      path,
      data: stats,
      options: Options(
        receiveTimeout: const Duration(seconds: 85),
        followRedirects: false,
      ),
    );
    final body = result.data;
    if (body == null) throw const FormatException('Empty weekly analysis');
    final report = WeeklyReport.fromJson(body);
    if (report.periodDays != length) {
      throw const FormatException('Unexpected report period');
    }
    return report;
  };
}

String weeklyAnalysisError(Object error) {
  if (error is FormatException) {
    return 'Сервер вернул неполный отчёт. Попробуйте ещё раз.';
  }
  if (error is! DioException) {
    return 'Не удалось открыть отчёт. Попробуйте ещё раз.';
  }
  final status = error.response?.statusCode;
  if (error.type == DioExceptionType.receiveTimeout || status == 504) {
    return 'Модель не успела ответить. Подождите немного и повторите анализ.';
  }
  return switch (status) {
    401 => 'Сессия истекла. Войдите в Life Tracker снова.',
    404 => 'Сервер не нашёл разбор (404). Запустите backend из папки life-tracker/backend.',
    422 => 'Сервер не принял формат записей (422). Перезапустите backend и приложение.',
    503 => 'Ollama или локальная модель недоступны на Mac. Запустите Ollama и проверьте, что модель скачана.',
    final int code => 'Сервер не смог построить отчёт (HTTP $code).',
    null =>
      'Нет связи с backend на Mac. Проверьте, что сервер запущен и доступен.',
  };
}

class WeeklyAnalysisCard extends ConsumerWidget {
  const WeeklyAnalysisCard({
    super.key,
    required this.days,
    required this.sleepGoalMinutes,
  });
  final int sleepGoalMinutes;

  final List<InsightDay> days;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = days.where((day) => day.checkin != null).length;
    final hasNotes = days.any((day) => day.noteForAnalysis != null);
    final input = WeeklyReportInput(days, sleepGoalMinutes);
    final period = (input.start, input.end);
    final analysis = ref.watch(_analysisProvider(period));
    final isWeek = days.length == 7;
    final analyze = isWeek
        ? ref.watch(weeklyAnalyzerProvider)
        : ref.watch(periodAnalyzerProvider(days.length));
    final eligible = isWeek
        ? count >= 3 || hasNotes
        : count > 0 || days.any((day) => day.sleep != null);
    final saved = analysis.saved;
    final stale = saved != null && !saved.matches(input);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (analysis.restoring) const Text('Загружаю сохранённый отчёт…'),
        if (saved != null) ...[
          Text('Отчёт за ${formatDateRange(saved.start, saved.end)}'),
          if (stale)
            const Text('Данные изменились. Ниже предыдущая версия отчёта.'),
          const SizedBox(height: 8),
          WeeklyReportSections(report: saved.report),
          const SizedBox(height: 8),
        ],
        if (analysis.error case final error?) Text(error),
        if (analysis.storageMessage case final message?) Text(message),
        if (!analysis.restoring)
          if (!eligible)
            Text(
              isWeek
                  ? 'Для разбора сохраните заметку или заполните три чек-ина.'
                  : 'Добавьте сон или дневную оценку за этот период.',
            )
          else if (analyze == null)
            const Text('Анализ доступен при подключении к локальному серверу.')
          else ...[
            if (hasNotes && saved == null)
              Text(
                days.length == 30
                    ? 'Анализ учитывает до трёх последних заметок из «Сегодня».'
                    : 'Анализ учитывает заметки из «Сегодня».',
              ),
            TextButton(
              onPressed: analysis.loading
                  ? null
                  : () => unawaited(
                      ref
                          .read(_analysisProvider(period).notifier)
                          .run(input, analyze),
                    ),
              child: Text(
                analysis.loading
                    ? 'Анализирую…'
                    : analysis.error != null
                    ? 'Повторить анализ'
                    : saved == null
                    ? 'Проанализировать'
                    : 'Обновить отчёт',
              ),
            ),
          ],
      ],
    );
  }
}

final _analysisProvider = NotifierProvider.autoDispose
    .family<_AnalysisRequest, _AnalysisState, (String, String)>(
      _AnalysisRequest.new,
    );

class _AnalysisState {
  const _AnalysisState({
    this.restoring = false,
    this.loading = false,
    this.saved,
    this.error,
    this.storageMessage,
  });

  final bool restoring;
  final bool loading;
  final SavedWeeklyReport? saved;
  final String? error;
  final String? storageMessage;
}

class _AnalysisRequest extends Notifier<_AnalysisState> {
  _AnalysisRequest(this.period);

  final (String, String) period;

  @override
  _AnalysisState build() {
    final cache = ref.watch(weeklyReportCacheProvider);
    final requestRef = ref;
    // Keep listening to session changes when the period has no visible card.
    final session = requestRef.container.listen(authControllerProvider, (
      previous,
      next,
    ) {
      if (previous?.value == true && next.value != true) {
        requestRef.invalidateSelf();
      }
    });
    requestRef.onDispose(session.close);
    unawaited(_restore(cache, requestRef));
    return const _AnalysisState(restoring: true);
  }

  Future<void> _restore(WeeklyReportCache cache, Ref requestRef) async {
    try {
      final saved = await cache.read(start: period.$1, end: period.$2);
      if (requestRef.mounted) state = _AnalysisState(saved: saved);
    } catch (_) {
      if (requestRef.mounted) {
        state = const _AnalysisState(
          storageMessage: 'Не удалось прочитать сохранённый отчёт.',
        );
      }
    }
  }

  Future<void> run(WeeklyReportInput input, WeeklyAnalyzer analyze) async {
    if (state.restoring || state.loading) return;
    final requestRef = ref;
    final cache = requestRef.read(weeklyReportCacheProvider);
    // Keep the period's request alive until it settles, even with no open card.
    final keepAlive = requestRef.keepAlive();
    final previous = state.saved;
    state = _AnalysisState(saved: previous, loading: true);
    try {
      String? owner;
      try {
        owner = await cache.readOwner();
      } catch (_) {
        // Ownership could not be confirmed, so this run can only show a preview.
      }
      if (!requestRef.mounted) return;
      final report = await analyze(input.payload);
      if (!requestRef.mounted) return;
      final saved = SavedWeeklyReport(
        start: input.start,
        end: input.end,
        fingerprint: input.fingerprint,
        report: report,
      );
      var stored = false;
      if (owner != null) {
        try {
          final currentOwner = await cache.readOwner();
          if (!requestRef.mounted) return;
          if (currentOwner != owner || !await cache.save(saved, owner: owner)) {
            if (requestRef.mounted) state = const _AnalysisState();
            return;
          }
          stored = true;
        } catch (_) {
          // A storage failure still allows a preview in the current session.
        }
      }
      if (!requestRef.mounted) return;
      state = _AnalysisState(
        saved: saved,
        storageMessage: stored ? null : 'Отчёт не сохранился на устройстве.',
      );
    } catch (error) {
      if (requestRef.mounted) {
        state = _AnalysisState(
          saved: previous,
          error: weeklyAnalysisError(error),
        );
      }
    } finally {
      keepAlive.close();
    }
  }
}
