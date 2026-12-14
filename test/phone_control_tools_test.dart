import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/agent/data/phone_control_tools.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.pocketstrike.app/system');

  Future<String> runTool(String name, Map<String, dynamic> args) {
    final tool = PhoneControlTools.all().firstWhere((item) => item.name == name);
    return tool.run(args);
  }

  void mockChannel(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  setUp(() {
    PhoneControlTools.clearAppCacheForTesting();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('PhoneControlTools', () {
    test('opens the exact app name', () async {
      var openedPackage = '';
      mockChannel((call) async {
        if (call.method == 'listApps') {
          return [
            {'label': 'WhatsApp', 'package': 'com.whatsapp'},
            {'label': 'WhatsApp Business', 'package': 'com.whatsapp.w4b'},
          ];
        }
        if (call.method == 'openApp') {
          openedPackage = call.arguments['package'] as String;
          return true;
        }
        return null;
      });

      final result = await runTool('open_app', {'name': 'WhatsApp'});

      expect(result, 'Opened WhatsApp.');
      expect(openedPackage, 'com.whatsapp');
    });

    test('reports ambiguous app names and does not open either app', () async {
      var openCalled = false;
      mockChannel((call) async {
        if (call.method == 'listApps') {
          return [
            {'label': 'Messenger', 'package': 'com.facebook.orca'},
            {'label': 'Messenger Lite', 'package': 'com.facebook.mlite'},
          ];
        }
        if (call.method == 'openApp') openCalled = true;
        return true;
      });

      final result = await runTool('open_app', {'name': 'Mess'});

      expect(result, contains('More than one app matches'));
      expect(result, contains('Messenger Lite'));
      expect(openCalled, isFalse);
    });

    test('reports when no app matches', () async {
      mockChannel((call) async {
        if (call.method == 'listApps') return [];
        return null;
      });

      final result = await runTool('open_app', {'name': 'AnAppThatIsNotInstalled'});

      expect(result, contains('No installed app named'));
    });

    test('reuses the installed-app cache across open calls', () async {
      var listCalls = 0;
      mockChannel((call) async {
        if (call.method == 'listApps') {
          listCalls++;
          return [
            {'label': 'WhatsApp', 'package': 'com.whatsapp'},
          ];
        }
        if (call.method == 'openApp') return true;
        return null;
      });

      expect(await runTool('open_app', {'name': 'WhatsApp'}), 'Opened WhatsApp.');
      expect(await runTool('open_app', {'name': 'WhatsApp'}), 'Opened WhatsApp.');
      expect(listCalls, 1);
    });

    test('refreshes installed apps exactly once after an unmatched name', () async {
      var listCalls = 0;
      mockChannel((call) async {
        if (call.method == 'listApps') {
          listCalls++;
          return [];
        }
        return null;
      });

      final result =
          await runTool('open_app', {'name': 'AnAppThatIsNotInstalled'});

      expect(result, contains('No installed app named'));
      expect(listCalls, 2);
    });

    test('requests contacts permission once and retries after it is granted',
        () async {
      var lookupCalls = 0;
      var permissionRequests = 0;
      mockChannel((call) async {
        switch (call.method) {
          case 'findContacts':
            lookupCalls++;
            if (lookupCalls == 1) {
              throw PlatformException(code: 'PERMISSION_DENIED');
            }
            return [
              {'name': 'Ada Lovelace', 'number': '+2348000000000'},
            ];
          case 'requestContactsPermission':
            permissionRequests++;
            return true;
          default:
            return null;
        }
      });

      final result = await runTool('find_contact', {'query': 'Ada'});

      expect(result, 'Ada Lovelace - +2348000000000');
      expect(lookupCalls, 2);
      expect(permissionRequests, 1);
    });

    test('reports denied contacts permission without retrying lookup', () async {
      var lookupCalls = 0;
      mockChannel((call) async {
        if (call.method == 'findContacts') {
          lookupCalls++;
          throw PlatformException(code: 'PERMISSION_DENIED');
        }
        if (call.method == 'requestContactsPermission') return false;
        return null;
      });

      final result = await runTool('find_contact', {'query': 'Ada'});

      expect(result, 'Contacts permission was denied.');
      expect(lookupCalls, 1);
    });

    test('reports when no contacts match', () async {
      mockChannel((call) async {
        if (call.method == 'findContacts') return [];
        return null;
      });

      final result = await runTool('find_contact', {'query': 'Nobody'});

      expect(result, 'No contacts matched "Nobody".');
    });
  });
}
