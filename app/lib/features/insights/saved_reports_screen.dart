import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import 'weekly_report.dart';
import 'weekly_report_cache.dart';

final _savedReportsProvider =
    StreamProvider.autoDispose<List<SavedWeeklyReport>>(
      (ref) => ref.watch(weeklyReportCacheProvider).watchArchive(),
    );

class SavedReportsScreen extends ConsumerWidget {
  const SavedReportsScreen({super.key}) : _period = null;

  const SavedReportsScreen._report(this._period);

  final (String, String)? _period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = _period;
    final reports = ref.watch(_savedReportsProvider);
    final from = period == null ? null : DateTime.parse(period.$1);
    final isWeek =
        from != null &&
        toDateKey(DateTime(from.year, from.month, from.day + 6)) == period?.$2;
    final title = period == null
        ? 'Сохранённые отчёты'
        : isWeek
        ? 'Отчёт за неделю'
        : 'Отчёт';
    final theme = Theme.of(context);
    final titleStyle =
        theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleLarge!;
    final scaler = MediaQuery.textScalerOf(context);
    const leadingWidth = kToolbarHeight;
    const titleSpacing = NavigationToolbar.kMiddleSpacing;
    final titleWidth =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal -
        leadingWidth -
        2 * titleSpacing;
    final titlePainter = TextPainter(
      text: TextSpan(text: title, style: titleStyle),
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout(maxWidth: math.max(0, titleWidth));
    final toolbarHeight = math.max(kToolbarHeight, titlePainter.height + 12);
    titlePainter.dispose();

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: toolbarHeight,
        leadingWidth: leadingWidth,
        titleSpacing: titleSpacing,
        title: Text(
          title,
          style: titleStyle,
          textScaler: scaler,
          softWrap: true,
          overflow: TextOverflow.clip,
        ),
      ),
      body: reports.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: TextButton(
            onPressed: () => ref.invalidate(_savedReportsProvider),
            child: const Text('Не удалось загрузить отчёты. Повторить'),
          ),
        ),
        data: (items) {
          if (period != null) {
            final saved = items
                .where((item) => (item.start, item.end) == period)
                .firstOrNull;
            if (saved == null) {
              return const Center(child: Text('Отчёт больше недоступен.'));
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                Text(
                  formatDateRange(saved.start, saved.end),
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
                  title: Text(formatDateRange(item.start, item.end)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          SavedReportsScreen._report((item.start, item.end)),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
