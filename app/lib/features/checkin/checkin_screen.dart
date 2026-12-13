import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/theme.dart';
import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/checkin_repository.dart';
import '../settings/settings_screen.dart';
import 'checkin_providers.dart';
import 'score_row.dart';
import 'week_chart.dart';

class CheckinScreen extends ConsumerStatefulWidget {
  const CheckinScreen({super.key, this.date});

  /// Null opens today's form. A date opens an existing entry from history.
  final DateTime? date;

  @override
  ConsumerState<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends ConsumerState<CheckinScreen> {
  final _noteController = TextEditingController();
  int _mood = 5;
  int _energy = 5;
  int _productivity = 5;
  bool _loading = true;
  bool _saving = false;
  bool _locked = false;
  bool _loadFailed = false;
  DailyCheckin? _saved;
  late DateTime _date;
  Timer? _timer;
  StreamSubscription<DailyCheckin?>? _subscription;
  late final AppLifecycleListener _lifecycle;

  CheckinRepository get _repository => ref.read(checkinRepositoryProvider);
  DateTime get _now => _repository.currentTime.toLocal();
  bool get _isToday => widget.date == null;
  String get _dateKey => toDateKey(_date);

  @override
  void initState() {
    super.initState();
    _date = widget.date ?? _now;
    _loadDate();
    _lifecycle = AppLifecycleListener(onResume: _refreshTime);
  }

  void _loadDate() {
    unawaited(_subscription?.cancel());
    final dateKey = _dateKey;
    _subscription = _repository
        .watchForDate(dateKey)
        .listen(
          (row) {
            if (!mounted || _dateKey != dateKey) return;
            final previous = _saved;
            setState(() {
              _saved = row;
              _loading = false;
              _loadFailed = false;
              _locked = row != null && isCheckinLocked(row.createdAt, _now);
              // A sync flag changing alone must not replace an in-progress draft.
              if (previous?.id != row?.id ||
                  previous?.mood != row?.mood ||
                  previous?.energy != row?.energy ||
                  previous?.productivity != row?.productivity ||
                  previous?.note != row?.note ||
                  _locked) {
                _showSavedValues(row);
              }
            });
            _scheduleRefresh();
          },
          onError: (Object _) {
            if (!mounted || _dateKey != dateKey) return;
            setState(() {
              _loading = false;
              _loadFailed = true;
            });
          },
        );
    _scheduleRefresh();
  }

  void _showSavedValues(DailyCheckin? row) {
    _mood = row?.mood ?? 5;
    _energy = row?.energy ?? 5;
    _productivity = row?.productivity ?? 5;
    final note = row?.note ?? '';
    if (_noteController.text != note) _noteController.text = note;
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    final now = _now;
    final midnight = DateTime(now.year, now.month, now.day + 1);
    DateTime? next = _isToday ? midnight : null;
    final saved = _saved;
    if (saved != null && !_locked) {
      final deadline = checkinEditDeadline(saved.createdAt);
      if (next == null || deadline.isBefore(next)) next = deadline;
    }
    if (next != null) {
      _timer = Timer(next.difference(now), _refreshTime);
    }
  }

  void _refreshTime() {
    if (!mounted) return;
    final now = _now;
    if (_isToday && _dateKey != toDateKey(now)) {
      FocusScope.of(context).unfocus();
      setState(() {
        _date = now;
        _saved = null;
        _loading = true;
        _loadFailed = false;
        _locked = false;
        _showSavedValues(null);
      });
      _loadDate();
      return;
    }
    final saved = _saved;
    if (!_locked && saved != null && isCheckinLocked(saved.createdAt, now)) {
      FocusScope.of(context).unfocus();
      setState(() {
        _locked = true;
        _showSavedValues(saved);
      });
    }
    _scheduleRefresh();
  }

  Future<void> _save() async {
    _refreshTime();
    if (_loading ||
        _loadFailed ||
        _locked ||
        _saving ||
        (!_isToday && _saved == null)) {
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await _repository.saveForDate(
        date: _dateKey,
        mood: _mood,
        energy: _energy,
        productivity: _productivity,
        note: _noteController.text,
      );
      // Saved locally; send it to the server in the background.
      if (!mounted) return;
      unawaited(ref.read(syncServiceProvider).syncNow());
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Чек-ин сохранён')));
    } on CheckinLockedException {
      if (!mounted) return;
      _refreshTime();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(checkinLockedMessage)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Не удалось сохранить: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openSettings() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
  }

  /// Monday..Sunday of the current week. Today shows the form's live values,
  /// so the chart reacts while the user is still picking scores.
  List<WeekDayScores> _weekDays(List<DailyCheckin> recent) {
    final now = _now;
    final monday = startOfWeek(now);
    final byDate = {for (final c in recent) c.date: c};

    return [
      for (var i = 0; i < 7; i++)
        _dayScores(DateTime(monday.year, monday.month, monday.day + i), byDate),
    ];
  }

  WeekDayScores _dayScores(DateTime day, Map<String, DailyCheckin> byDate) {
    final key = toDateKey(day);
    if (key == _dateKey) {
      return WeekDayScores(
        label: shortWeekday(day),
        isToday: true,
        mood: _mood,
        energy: _energy,
        productivity: _productivity,
      );
    }
    final checkin = byDate[key];
    return WeekDayScores(
      label: shortWeekday(day),
      isToday: false,
      mood: checkin?.mood,
      energy: checkin?.energy,
      productivity: checkin?.productivity,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer?.cancel();
    unawaited(_subscription?.cancel());
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // Recent check-ins feed the week chart; while loading, it's just empty.
    final recent = _isToday
        ? ref.watch(recentCheckinsProvider).value ?? const <DailyCheckin>[]
        : const <DailyCheckin>[];
    final canEdit = !_locked && !_saving;

    return Scaffold(
      appBar: _isToday ? null : AppBar(title: Text(formatLongDate(_date))),
      body: SafeArea(
        bottom: !_isToday,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed
            ? Center(
                child: TextButton(
                  onPressed: _loadDate,
                  child: const Text('Не удалось загрузить. Повторить'),
                ),
              )
            : !_isToday && _saved == null
            ? const Center(child: Text('Чек-ин не найден'))
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                children: [
                  if (_isToday) ...[
                    _Header(
                      date: formatLongDate(_date),
                      onSettings: _openSettings,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_locked) ...[
                    const Text(checkinLockedMessage),
                    const SizedBox(height: 12),
                  ],
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Column(
                        children: [
                          ScoreRow(
                            label: 'Настроение',
                            value: _mood,
                            color: colors.mood,
                            onChanged: canEdit
                                ? (v) => setState(() => _mood = v)
                                : null,
                          ),
                          const Divider(),
                          ScoreRow(
                            label: 'Энергия',
                            value: _energy,
                            color: colors.energy,
                            onChanged: canEdit
                                ? (v) => setState(() => _energy = v)
                                : null,
                          ),
                          const Divider(),
                          ScoreRow(
                            label: 'Продуктивность',
                            value: _productivity,
                            color: colors.productivity,
                            onChanged: canEdit
                                ? (v) => setState(() => _productivity = v)
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _noteController,
                          readOnly: !canEdit,
                          minLines: 1,
                          maxLines: 3,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Заметка',
                            hintText: 'Как прошёл день?',
                          ),
                        ),
                      ),
                      if (!_locked) ...[
                        const SizedBox(width: 10),
                        FilledButton(
                          onPressed: canEdit ? _save : null,
                          child: Text(
                            _saved != null ? 'Обновить' : 'Сохранить',
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_isToday) ...[
                    const SizedBox(height: 14),
                    WeekChart(days: _weekDays(recent)),
                  ],
                ],
              ),
      ),
    );
  }
}

/// Date, title and the settings button.
class _Header extends StatelessWidget {
  const _Header({required this.date, required this.onSettings});

  final String date;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                date,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Сегодня',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: onSettings,
          tooltip: 'Настройки',
          icon: const Icon(Icons.tune),
          style: IconButton.styleFrom(
            fixedSize: const Size(44, 44),
            backgroundColor: colors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ],
    );
  }
}
