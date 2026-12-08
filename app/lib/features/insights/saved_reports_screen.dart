import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'weekly_report.dart';
import 'weekly_report_cache.dart';

final savedReportsProvider =
    StreamProvider.autoDispose<List<SavedWeeklyReport>>(
      (ref) => ref.watch(weeklyReportCacheProvider).watchArchive(),
    );

String reportDateRange(String start, String end) =>
    '${_date(start)} – ${_date(end)}';

String _date(String key) {
  final date = DateTime.parse(key);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(date.day)}.${two(date.month)}.${date.year}';
}

class SavedReportsScreen extends ConsumerWidget {
  const SavedReportsScreen({super.key, this.period});
  final (String, String)? period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reports = ref.watch(savedReportsProvider);
    final selected = period;
    final title = selected == null ? 'Сохранённые отчёты' : 'Отчёт за неделю';
    final body = reports.when<Widget>(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => Center(
        child: TextButton(
          onPressed: () => ref.invalidate(savedReportsProvider),
          child: const Text('Не удалось загрузить отчёты. Повторить'),
        ),
      ),
      data: (items) {
        if (selected != null) {
          final saved = items
              .where((row) => (row.start, row.end) == selected)
              .firstOrNull;
          if (saved == null) {
            return const Center(child: Text('Отчёт больше недоступен.'));
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                reportDateRange(saved.start, saved.end),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              WeeklyReportSections(report: saved.report),
            ],
          );
        }
        if (items.isEmpty) {
          return const Center(child: Text('Сохранённых отчётов пока нет.'));
        }
        return ListView(
          children: [
            for (final item in items)
              ListTile(
                title: Text(reportDateRange(item.start, item.end)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        SavedReportsScreen(period: (item.start, item.end)),
                  ),
                ),
              ),
          ],
        );
      },
    );
    return LayoutBuilder(
      builder: (context, constraints) => Scaffold(
        appBar: _archiveBar(context, title, constraints.maxWidth),
        body: body,
      ),
    );
  }
}

AppBar _archiveBar(BuildContext context, String title, double width) {
  final style =
      AppBarTheme.of(context).titleTextStyle ??
      Theme.of(context).textTheme.titleLarge!;
  final scaler = MediaQuery.textScalerOf(context);
  const leading = 56.0;
  const gap = 16.0;
  final painter =
      TextPainter(
        text: TextSpan(text: title, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout(
        maxWidth: math.max(
          0.0,
          width - leading - 2 * gap - MediaQuery.paddingOf(context).horizontal,
        ),
      );
  final height = math.max(kToolbarHeight, painter.height + 16);
  painter.dispose();
  return AppBar(
    centerTitle: false,
    leadingWidth: leading,
    titleSpacing: gap,
    toolbarHeight: height,
    title: Text(
      title,
      style: style,
      softWrap: true,
      textScaler: scaler,
      overflow: TextOverflow.visible,
    ),
  );
}
