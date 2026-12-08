import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The launcher receives only today's completion date, never scores or notes.
class CheckinLauncher {
  const CheckinLauncher();

  static const channel = MethodChannel('life_tracker/checkin_widget');

  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> update(String? date) async {
    if (!supported) return;
    try {
      await channel.invokeMethod<void>('update', date);
    } on PlatformException {
      // Launcher errors must not block check-ins or account changes.
    } on MissingPluginException {
      // Not every Android runner provides the widget.
    }
  }
}
