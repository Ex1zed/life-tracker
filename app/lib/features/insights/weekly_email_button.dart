import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/providers.dart';

class WeeklyEmailButton extends ConsumerStatefulWidget {
  const WeeklyEmailButton({
    super.key,
    required this.signature,
    required this.headline,
    required this.recommendations,
  });

  final String signature;
  final String headline;
  final List<String> recommendations;

  @override
  ConsumerState<WeeklyEmailButton> createState() => _WeeklyEmailButtonState();
}

class _WeeklyEmailButtonState extends ConsumerState<WeeklyEmailButton> {
  bool _busy = false;

  Future<void> _send() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Отправить сводку на почту?'),
          content: const Text(
            'На подтверждённую почту аккаунта придут вывод и рекомендации за неделю. '
            'Заметки и цитаты в письмо не войдут.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Отправить'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await ref
          .read(dioProvider)
          .post<void>(
            '/insights/weekly/email',
            data: {
              'headline': widget.headline,
              'recommendations': widget.recommendations,
              'email_signature': widget.signature,
            },
            options: Options(
              followRedirects: false,
              receiveTimeout: const Duration(seconds: 30),
            ),
          );
      _notify('Сводка отправлена на почту.');
    } on DioException catch (error) {
      _notify(switch (error.response?.statusCode) {
        401 => 'Войдите в аккаунт снова.',
        403 => 'Сначала подтвердите почту в настройках аккаунта.',
        422 => 'Обновите анализ перед отправкой.',
        429 => 'Слишком много писем. Попробуйте позже.',
        503 => 'Почтовый сервис временно недоступен.',
        _ => 'Не удалось подтвердить отправку. Проверьте почту.',
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: _busy ? null : _send,
    child: Text(_busy ? 'Отправка…' : 'Отправить сводку на почту'),
  );
}
