import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/sleep_goal.dart';
import '../../data/providers.dart';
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

final weeklyAnalyzerProvider = Provider<WeeklyAnalyzer?>((ref) {
  if (!isLocalInsightsApi(apiBaseUrl)) return null;
  final dio = ref.watch(dioProvider);
  return (stats) async {
    final result = await dio.post<Map<String, dynamic>>(
      '/insights/weekly',
      data: stats,
      options: Options(
        receiveTimeout: const Duration(seconds: 85),
        followRedirects: false,
      ),
    );
    final body = result.data;
    if (body == null) throw const FormatException('Empty weekly analysis');
    return WeeklyReport.fromJson(body);
  };
});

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
    503 => 'Ollama или скачанная модель недоступны. Проверьте запуск Ollama и имя модели.',
    final int code => 'Сервер не смог построить отчёт (HTTP $code).',
    null => 'Нет связи с сервером Life Tracker. Проверьте, что backend запущен и доступен.',
  };
}

class WeeklyAnalysisCard extends ConsumerWidget {
  const WeeklyAnalysisCard({
    super.key,
    required this.days,
    this.goal = legacySleepGoalMinutes,
    this.carryPrevious = true,
  });

  final List<InsightDay> days;
  final int goal;
  final bool carryPrevious;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = days.where((day) => day.checkin != null).length;
    final hasNotes = days.any((day) => day.noteForAnalysis != null);
    return _AnalysisRequest(
      analyze: ref.watch(weeklyAnalyzerProvider),
      cache: ref.watch(weeklyReportCacheProvider),
      input: WeeklyReportInput(days, goal),
      carryPrevious: carryPrevious,
      hasNotes: hasNotes,
      eligible: count >= 3 || hasNotes,
    );
  }
}

class _AnalysisRequest extends StatefulWidget {
  const _AnalysisRequest({
    required this.analyze,
    required this.cache,
    required this.input,
    required this.hasNotes,
    required this.eligible,
    required this.carryPrevious,
  });

  final WeeklyAnalyzer? analyze;
  final WeeklyReportCache cache;
  final WeeklyReportInput input;
  final bool hasNotes;
  final bool eligible;
  final bool carryPrevious;

  @override
  State<_AnalysisRequest> createState() => _AnalysisRequestState();
}

class _AnalysisRequestState extends State<_AnalysisRequest> {
  bool _restoring = true;
  bool _loading = false;
  String? _error;
  String? _storageMessage;
  SavedWeeklyReport? _saved;
  int _restoreRevision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void didUpdateWidget(covariant _AnalysisRequest oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.input.start != widget.input.start ||
        oldWidget.input.end != widget.input.end ||
        oldWidget.cache != widget.cache) {
      _restoring = true;
      _error = null;
      _storageMessage = null;
      if (!widget.carryPrevious) _saved = null;
      unawaited(_restore());
    }
  }

  Future<void> _restore() async {
    final revision = ++_restoreRevision;
    try {
      final input = widget.input;
      final cache = widget.cache;
      final keepPrevious = widget.carryPrevious;
      final saved =
          await cache.read(start: input.start, end: input.end) ??
          (keepPrevious ? await cache.read() : null);
      if (mounted && revision == _restoreRevision) {
        setState(() => _saved = saved);
      }
    } catch (_) {
      if (mounted && revision == _restoreRevision) {
        setState(
          () => _storageMessage = 'Не удалось прочитать сохранённый отчёт.',
        );
      }
    } finally {
      if (mounted && revision == _restoreRevision) {
        setState(() => _restoring = false);
      }
    }
  }

  Future<void> _run() async {
    final analyze = widget.analyze;
    if (analyze == null || _restoring || _loading || !widget.eligible) return;
    final input = widget.input; // The report always reflects this snapshot.
    final cache = widget.cache;
    setState(() {
      _error = null;
      _storageMessage = null;
      _loading = true;
    });
    try {
      String? owner;
      try {
        owner = await cache.readOwner();
      } catch (_) {
        // A storage error shouldn't prevent analysis.
      }
      if (!mounted) return;
      final report = await analyze(input.payload);
      final saved = SavedWeeklyReport(
        start: input.start,
        end: input.end,
        fingerprint: input.fingerprint,
        report: report,
      );
      if (mounted && saved.samePeriod(widget.input)) {
        // An older restore must not replace the completed report.
        _restoreRevision++;
        setState(() {
          _saved = saved;
          _restoring = false;
        });
      }
      var stored = false;
      try {
        stored = await cache.save(saved, owner: owner);
      } catch (_) {
        // Keep the new report visible even if local storage is unavailable.
      }
      if (!stored && mounted && saved.samePeriod(widget.input)) {
        setState(() => _storageMessage = 'Отчёт не сохранился на устройстве.');
      }
    } catch (error) {
      if (mounted &&
          input.start == widget.input.start &&
          input.end == widget.input.end) {
        setState(() => _error = weeklyAnalysisError(error));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _shortDate(String key) {
    final date = DateTime.parse(key);
    return '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    final analyze = widget.analyze;
    final stale = saved != null && !saved.matches(widget.input);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_restoring) const Text('Загружаю сохранённый отчёт…'),
        if (saved != null) ...[
          Text(
            'Отчёт за ${_shortDate(saved.start)} – ${_shortDate(saved.end)}',
          ),
          if (stale)
            Text(
              saved.samePeriod(widget.input)
                  ? 'Данные изменились. Ниже предыдущая версия отчёта.'
                  : 'Период изменился. Ниже отчёт за предыдущие даты.',
            ),
          const SizedBox(height: 8),
          WeeklyReportSections(report: saved.report),
          const SizedBox(height: 8),
        ],
        if (_error case final error?) Text(error),
        if (_storageMessage case final message?) Text(message),
        if (!_restoring)
          if (!widget.eligible)
            const Text(
              'Для разбора сохраните заметку или заполните три чек-ина.',
            )
          else if (analyze == null)
            const Text('Новый разбор пока недоступен. Данные недели ниже.')
          else ...[
            if (widget.hasNotes && saved == null)
              const Text('Разбор учитывает заметки из «Сегодня».'),
            TextButton(
              onPressed: _loading ? null : _run,
              child: Text(
                _loading
                    ? 'Анализирую…'
                    : _error != null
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
