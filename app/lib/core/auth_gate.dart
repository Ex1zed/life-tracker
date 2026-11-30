import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/auth/auth_controller.dart';
import '../features/auth/login_screen.dart';
import 'app_shell.dart';

/// Shows the app only to a signed-in user; otherwise the login screen.
class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Signed out from anywhere (e.g. the session expired while Settings
    // was open): close pushed screens, so the login screen is on top.
    ref.listen(authControllerProvider, (previous, next) {
      if (previous?.value == true && next.value == false) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });

    final auth = ref.watch(authControllerProvider);
    return auth.when(
      data: (signedIn) => signedIn ? const AppShell() : const LoginScreen(),
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      // Can't read the token storage: safest is to ask to sign in again.
      error: (_, _) => const LoginScreen(),
    );
  }
}