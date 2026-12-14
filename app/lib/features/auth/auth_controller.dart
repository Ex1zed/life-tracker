import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/auth_repository.dart';

/// Whether the user is signed in. The whole app switches on this value.
final authControllerProvider = AsyncNotifierProvider<AuthController, bool>(
  AuthController.new,
);

class AuthController extends AsyncNotifier<bool> {
  /// sync_state key: which account the local data belongs to.
  static const ownerKey = AppDatabase.ownerKey;

  /// Runs at startup: signed in if a token is stored.
  /// Also starts listening for "token rejected" from the HTTP layer.
  @override
  Future<bool> build() async {
    final subscription = ref
        .watch(sessionEventsProvider)
        .expired
        .listen((_) => _onSessionExpired());
    ref.onDispose(subscription.cancel);
    return ref.watch(authRepositoryProvider).isSignedIn();
  }

  /// Throws AuthException on failure; the login screen shows the message.
  Future<void> verifyCode(String email, String code) async {
    await _signIn((auth) => auth.verifyCode(email, code));
  }

  Future<void> signInWithPassword(String username, String password) =>
      _signIn((auth) => auth.signInWithPassword(username, password));

  Future<void> registerWithPassword(
    String username,
    String password,
    String email,
  ) => _signIn((auth) => auth.registerWithPassword(username, password, email));

  Future<void> _signIn(
    Future<void> Function(AuthRepository) authenticate,
  ) async {
    final auth = ref.read(authRepositoryProvider);
    await authenticate(auth);
    try {
      final me = await auth.fetchMe();
      await _claimLocalData(me.id);
    } catch (_) {
      // Token saved but we don't know whose it is: half signed-in is
      // worse than not signed in, so drop the token and report the error.
      await auth.signOut();
      rethrow;
    }
    state = const AsyncData(true);
  }

  /// Removes the token, active records and reminders. Reports stay scoped to their owner.
  Future<void> signOut() async {
    await ref.read(authRepositoryProvider).signOut();
    await ref.read(reminderSchedulerProvider).cancelAll();
    await ref.read(appDatabaseProvider).clearActiveAccountData();
    state = const AsyncData(false);
  }

  /// Local data belongs to one account. The same account signing in again
  /// keeps it (unsent check-ins go up on the next sync); another account
  /// starts from a clean database.
  Future<void> _claimLocalData(String userId) async {
    final db = ref.read(appDatabaseProvider);
    await db.transaction(() async {
      final owner = await db.readSyncValue(ownerKey);
      if (owner != null && owner != userId) {
        await db.clearActiveAccountData(); // also removes the old sync cursor
      } else {
        await db.scopeReportArchive();
      }
      await db.writeSyncValue(ownerKey, userId);
    });
  }

  /// Token rejected: back to the login screen, local data stays.
  Future<void> _onSessionExpired() async {
    if (state.value != true) return; // already signed out
    await ref.read(authRepositoryProvider).signOut();
    state = const AsyncData(false);
  }
}
