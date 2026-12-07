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
    return Scaffold(
      appBar: AppBar(
        title: Text(period == null ? 'Сохранённые отчёты' : 'Отчёт за неделю'),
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
