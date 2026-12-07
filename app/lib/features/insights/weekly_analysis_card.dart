import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../data/providers.dart';
import 'insight_week.dart';
import 'weekly_report.dart';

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
    return 'Модель не успела ответить. Попробуйте ещё раз.';
  }
  return switch (status) {
    401 => 'Сессия истекла. Войдите в Life Tracker снова.',
    404 => 'Сервер не нашёл разбор (404). Запустите backend из папки life-tracker/backend.',
    422 => 'Сервер не принял формат записей (422). Перезапустите backend и приложение.',
    503 => 'Ollama или скачанная модель недоступна на Mac (503).',
    final int code => 'Сервер не смог построить отчёт (HTTP $code).',
    null => 'Нет связи с backend на Mac. Проверьте, что запущен uvicorn.',
  };
}

class WeeklyAnalysisCard extends ConsumerWidget {
  const WeeklyAnalysisCard({super.key, required this.days});

  final List<InsightDay> days;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analyze = ref.watch(weeklyAnalyzerProvider);
    final count = days.where((day) => day.checkin != null).length;
    final hasNotes = days.any((day) => day.noteForAnalysis != null);
    if (count < 3 && !hasNotes) {
      return const Text(
        'Для разбора сохраните заметку или заполните три чек-ина.',
      );
    }
    if (analyze == null) {
      return const Text('Разбор пока недоступен. Данные недели ниже.');
    }
    final data = <String, Object?>{
      'first_weekday': days.first.date.weekday,
      'days': [
        for (var i = 0; i < days.length; i++) days[i].toModelData(i + 1),
      ],
    };
    return _AnalysisRequest(
      key: ValueKey(jsonEncode(data)),
      analyze: analyze,
      data: data,
      hasNotes: hasNotes,
    );
  }
}

class _AnalysisRequest extends StatefulWidget {
  const _AnalysisRequest({
    super.key,
    required this.analyze,
    required this.data,
    required this.hasNotes,
  });

  final WeeklyAnalyzer analyze;
  final Map<String, Object?> data;
  final bool hasNotes;

  @override
  State<_AnalysisRequest> createState() => _AnalysisRequestState();
}

class _AnalysisRequestState extends State<_AnalysisRequest> {
  bool _loading = false;
  String? _error;
  WeeklyReport? _analysis;

  Future<void> _run() async {
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final result = await widget.analyze(widget.data);
      if (mounted) setState(() => _analysis = result);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = weeklyAnalysisError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_analysis case final analysis?) ...[
        WeeklyReportSections(report: analysis),
        const SizedBox(height: 8),
      ],
      if (_error case final error?) Text(error),
      if (widget.hasNotes && _analysis == null)
        const Text('Разбор учитывает заметки из «Сегодня».'),
      TextButton(
        onPressed: _loading ? null : _run,
        child: Text(
          _loading
              ? 'Анализирую…'
              : _analysis == null
              ? 'Проанализировать'
              : 'Обновить разбор',
        ),
      ),
    ],
  );
}
