import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import '../checkin/score_row.dart';

/// Same editor as the daily scores, but saving happens once, not every drag.
class SleepQualityEditor extends ConsumerStatefulWidget {
  const SleepQualityEditor({super.key, required this.entry});

  final SleepEntry entry;

  @override
  ConsumerState<SleepQualityEditor> createState() => _SleepQualityEditorState();
}

class _SleepQualityEditorState extends ConsumerState<SleepQualityEditor> {
  int? _draft;
  int? _saved;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant SleepQualityEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.quality != widget.entry.quality) _saved = null;
  }

  Future<void> _save() async {
    final value = _draft;
    if (_saving || value == null) return;
    final id = widget.entry.id;
    setState(() => _saving = true);
    try {
      await ref
          .read(sleepRepositoryProvider)
          .saveQuality(id: id, quality: value);
      if (!mounted) return;
      unawaited(ref.read(syncServiceProvider).syncNow());
      setState(() {
        _saved = value;
        _draft = null;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Оценка сна сохранена')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось сохранить оценку. Попробуйте ещё раз.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved ?? widget.entry.quality;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScoreRow(
          label: 'Качество сна',
          value: _draft ?? saved,
          color: AppColors.of(context).sleep,
          describeScore: (score) => score <= 3 ? 'плохо' : scoreHint(score),
          onChanged: _saving ? null : (value) => setState(() => _draft = value),
        ),
        if (_draft != null && _draft != saved)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Сохраняю…' : 'Сохранить оценку'),
            ),
          ),
      ],
    );
  }
}
