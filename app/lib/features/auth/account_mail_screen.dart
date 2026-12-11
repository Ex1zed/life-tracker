import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/providers.dart';
import '../../data/repositories/auth_repository.dart';

class AccountMailScreen extends ConsumerStatefulWidget {
  const AccountMailScreen({
    super.key,
    this.recover = false,
    this.initialUsername = '',
  });

  final bool recover;
  final String initialUsername;

  @override
  ConsumerState<AccountMailScreen> createState() => _AccountMailScreenState();
}

class _AccountMailScreenState extends ConsumerState<AccountMailScreen> {
  late final _username = TextEditingController(text: widget.initialUsername);
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _requested = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit({bool request = false}) async {
    if (_busy) return;
    final username = _username.text.trim();
    if (widget.recover && !RegExp(r'^[a-zA-Z0-9_]{3,32}$').hasMatch(username)) {
      setState(() => _error = 'Введи ник аккаунта.');
      return;
    }
    if (!request &&
        (_code.text.length != 8 ||
            widget.recover && _password.text.length < 12)) {
      setState(
        () => _error = widget.recover
            ? 'Введи 8 цифр и новый пароль (не менее 12 символов).'
            : 'Введи 8 цифр из письма.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final auth = ref.read(authRepositoryProvider);
      if (request) {
        if (widget.recover) {
          await auth.requestPasswordReset(username);
        } else {
          await auth.requestEmailConfirmation();
        }
        if (mounted) setState(() => _requested = true);
      } else {
        if (widget.recover) {
          await auth.resetPassword(username, _code.text, _password.text);
        } else {
          await auth.confirmEmail(_code.text);
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.recover
                  ? 'Пароль изменён. Войди с новым паролем.'
                  : 'Почта подтверждена.',
            ),
          ),
        );
        Navigator.of(context).pop(true);
      }
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(
        () => _error = switch (error.error) {
          AuthError.invalidCode => 'Код неверный или устарел.',
          AuthError.tooManyRequests => 'Подожди минуту перед повтором.',
          AuthError.usernameTaken =>
            'Эту почту нельзя подтвердить для этого аккаунта.',
          AuthError.network => 'Нет защищённого соединения с сервером.',
          _ => 'Не удалось выполнить запрос. Попробуй позже.',
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final recover = widget.recover;
    return Scaffold(
      appBar: AppBar(
        title: Text(recover ? 'Восстановление пароля' : 'Подтверждение почты'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (recover)
            TextField(
              controller: _username,
              enabled: !_requested && !_busy,
              decoration: const InputDecoration(labelText: 'Ник'),
            ),
          const SizedBox(height: 12),
          Text(
            recover
                ? 'Код придёт на подтверждённую почту, если восстановление настроено.'
                : 'Код придёт на почту, указанную при регистрации.',
          ),
          const SizedBox(height: 16),
          if (_requested) ...[
            TextField(
              controller: _code,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 8,
              decoration: const InputDecoration(labelText: 'Код'),
            ),
            if (recover)
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.newPassword],
                decoration: const InputDecoration(labelText: 'Новый пароль'),
              ),
          ],
          if (_error case final message?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                message,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : () => _submit(request: !_requested),
            child: Text(
              _busy
                  ? 'Подожди…'
                  : !_requested
                  ? 'Получить код'
                  : recover
                  ? 'Сохранить пароль'
                  : 'Подтвердить',
            ),
          ),
          if (_requested)
            TextButton(
              onPressed: _busy ? null : () => _submit(request: true),
              child: const Text('Запросить код ещё раз'),
            ),
        ],
      ),
    );
  }
}
