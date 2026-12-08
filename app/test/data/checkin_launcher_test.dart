import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/data/home_widget/checkin_launcher.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const launcher = CheckinLauncher();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(CheckinLauncher.channel, null);
  });

  test('Android launcher gets only a date and a clear signal', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(CheckinLauncher.channel, (call) async {
      calls.add(call);
      return null;
    });
    await launcher.update('2026-12-07');
    await launcher.update(null);
    expect(calls.map((call) => call.method), ['update', 'update']);
    expect(calls.map((call) => call.arguments), ['2026-12-07', null]);
  });

  test('non-Android is a no-op and launcher failures are isolated', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(CheckinLauncher.channel, (_) async {
      calls++;
      throw PlatformException(code: 'widget_io');
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await launcher.update('2026-12-07');
    expect(calls, 0);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await launcher.update('2026-12-07');
    expect(calls, 1);
  });
}
