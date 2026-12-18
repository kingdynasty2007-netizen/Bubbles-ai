import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/core/phone_control_gate.dart';
import 'package:pocketstrike/features/agent/data/android_automation_tools.dart';
import 'package:pocketstrike/features/agent/data/system_tools.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.pocketstrike.app/system');
  var nativeCalls = 0;

  setUp(() {
    PhoneControlGate.enabled = true;
    nativeCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      nativeCalls++;
      if (call.method == 'getBattery') {
        return {'percent': 72, 'charging': true};
      }
      if (call.method == 'getNetwork') {
        return {'connected': true, 'type': 'wifi', 'validated': true};
      }
      return true;
    });
  });

  tearDown(() {
    PhoneControlGate.enabled = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('PhoneControlGate', () {
    test('defaults to on', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      PhoneControlGate.enabled = false;
      PhoneControlGate.load(prefs);
      expect(PhoneControlGate.enabled, isTrue);
    });

    test('saves and reloads the switch', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await PhoneControlGate.set(prefs, false);
      PhoneControlGate.enabled = true;
      PhoneControlGate.load(prefs);
      expect(PhoneControlGate.enabled, isFalse);
    });

    test('blocks tools without touching native code when off', () async {
      final tools = PhoneControlGate.wrap(SystemTools.all());
      PhoneControlGate.enabled = false;
      final result = await tools
          .firstWhere((tool) => tool.name == 'set_flashlight')
          .run({'on': true});
      expect(result, PhoneControlGate.disabledMessage);
      expect(nativeCalls, 0);
    });

    test('allows tools when on and keeps their risk level', () async {
      final tools = PhoneControlGate.wrap(SystemTools.all());
      final result = await tools
          .firstWhere((tool) => tool.name == 'set_flashlight')
          .run({'on': true});
      expect(result, 'Flashlight is on.');
      expect(tools.firstWhere((tool) => tool.name == 'open_url').risk,
          ToolRisk.external);
    });
  });

  group('battery and network use the real Android API', () {
    Future<String> run(String name) => AndroidAutomationTools.all()
        .firstWhere((tool) => tool.name == name)
        .run({});

    test('battery', () async {
      expect(await run('get_battery_status'), contains('72%'));
      expect(await run('get_battery_status'), contains('Charging'));
    });

    test('network', () async {
      expect(await run('get_network_info'),
          'Connected via Wi-Fi (internet verified).');
    });

    test('unavailable is reported honestly, never made up', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'UNAVAILABLE');
      });
      expect(await run('get_battery_status'),
          'Battery status unavailable on this device.');
      expect(await run('get_network_info'),
          'Network status unavailable on this device.');
    });
  });
}
