import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/agent/data/system_tools.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.pocketstrike.app/system');
  final calls = <MethodCall>[];
  var volume = 50;

  Future<String> run(String name, Map<String, dynamic> args) =>
      SystemTools.all().firstWhere((tool) => tool.name == name).run(args);

  void mock(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  setUp(() {
    calls.clear();
    volume = 50;
    mock((call) async {
      calls.add(call);
      switch (call.method) {
        case 'getVolume':
          return {'percent': volume, 'level': 7, 'max': 15};
        case 'setVolume':
          volume = call.arguments['percent'] as int;
          return volume;
      }
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('tool names are unique', () {
    final names = SystemTools.all().map((tool) => tool.name).toList();
    expect(names.toSet().length, names.length);
  });

  group('volume', () {
    test('sets an absolute level and clamps it', () async {
      expect(await run('set_volume', {'percent': 40}), 'Media volume is now 40%.');
      expect(await run('set_volume', {'percent': 150}), 'Media volume is now 100%.');
      expect(await run('set_volume', {'percent': -5}), 'Media volume is now 0%.');
    });

    test('changes relative to the current level', () async {
      expect(await run('set_volume', {'delta_percent': 10}), 'Media volume is now 60%.');
      expect(await run('set_volume', {'delta_percent': -10}), 'Media volume is now 50%.');
    });

    test('needs a level', () async {
      expect(await run('set_volume', {}), 'Error: give percent (0-100) or delta_percent.');
    });
  });

  group('alarms and timers', () {
    test('valid alarm reaches the native side', () async {
      expect(await run('set_alarm', {'hour': 7, 'minute': 30}), 'Alarm set for 07:30.');
      expect(calls.single.method, 'setAlarm');
      expect(calls.single.arguments['hour'], 7);
      expect(calls.single.arguments['minute'], 30);
    });

    test('invalid alarm never reaches the native side', () async {
      expect(await run('set_alarm', {'hour': 24, 'minute': 0}), 'Error: hour must be 0-23.');
      expect(await run('set_alarm', {'hour': 5, 'minute': 60}), 'Error: minute must be 0-59.');
      expect(await run('set_alarm', {'hour': 5}), 'Error: hour and minute are required.');
      expect(calls, isEmpty);
    });

    test('timer limits', () async {
      expect(await run('set_timer', {'seconds': 600}), 'Timer started for 10 minutes.');
      expect(await run('set_timer', {'seconds': 0}), 'Error: seconds must be between 1 and 86400.');
      expect(await run('set_timer', {'seconds': 90000}), 'Error: seconds must be between 1 and 86400.');
    });
  });

  group('dialer, sms and calendar', () {
    test('dial passes the number and rejects junk', () async {
      expect(await run('dial_number', {'number': '+234 801 234 5678'}), contains('Press the call button'));
      expect(calls.single.arguments['number'], '+234 801 234 5678');
      expect(await run('dial_number', {'number': 'abc'}), 'Error: that does not look like a phone number.');
      expect(await run('dial_number', {'number': '123;rm -rf'}), 'Error: that does not look like a phone number.');
    });

    test('sms says it has not been sent', () async {
      final result = await run('compose_sms', {'number': '0801234567', 'body': 'hi'});
      expect(result, contains('It has not been sent'));
      expect(await run('compose_sms', {'number': '0801234567', 'body': ' '}), 'Error: the message is empty.');
    });

    test('calendar defaults to one hour and validates dates', () async {
      final result = await run('add_calendar_event', {'title': 'Exam', 'start_iso': '2026-12-14T15:30:00'});
      expect(result, contains('press save'));
      final args = calls.single.arguments as Map;
      expect((args['endMillis'] as int) - (args['startMillis'] as int), 3600000);
      expect(await run('add_calendar_event', {'title': 'x', 'start_iso': 'tomorrow'}), 'Error: start_iso is not a valid date.');
      expect(
        await run('add_calendar_event', {
          'title': 'x',
          'start_iso': '2026-12-14T15:30:00',
          'end_iso': '2026-12-14T14:00:00',
        }),
        'Error: the end is before the start.',
      );
    });
  });

  group('links and settings', () {
    test('only http and https links open', () async {
      expect(await run('open_url', {'url': 'https://example.com'}), 'Opened https://example.com.');
      for (final bad in [
        'javascript:alert(1)',
        'file:///etc/passwd',
        'intent://x#Intent;end',
        'content://x',
        'https://',
        'example.com',
        '',
      ]) {
        expect(await run('open_url', {'url': bad}), 'Error: only http and https links are allowed.', reason: bad);
      }
      expect(calls.length, 1);
    });

    test('open_url needs a confirmation card', () {
      expect(SystemTools.openUrl().risk, ToolRisk.external);
    });

    test('settings pages are an allow-list', () async {
      expect(await run('open_settings_page', {'page': 'wifi'}), 'Opened the wifi settings page.');
      expect(await run('open_settings_page', {'page': 'developer'}), startsWith('Error: unknown page.'));
    });
  });

  test('native failures are reported honestly', () async {
    mock((call) async => throw PlatformException(code: 'NOT_FOUND', message: 'No clock app'));
    expect(await run('set_alarm', {'hour': 7, 'minute': 0}), 'Could not set the alarm: No clock app');
  });
}
