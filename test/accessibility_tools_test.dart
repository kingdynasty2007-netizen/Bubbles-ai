import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/agent/data/accessibility_tools.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.pocketstrike.app/system');
  final calls = <MethodCall>[];
  var replies = <String, Map<String, Object?>>{};

  Map<String, Object?> screenInfo(String package) => {
    'ok': true,
    'package': package,
    'sinceChangeMs': 5000,
  };

  Map<String, Object?> screenRead(String package, String text) => {
    'ok': true,
    'package': package,
    'count': 2,
    'truncated': false,
    'text': text,
  };

  Future<String> run(String name, Map<String, dynamic> args) =>
      AccessibilityTools.all()
          .firstWhere((tool) => tool.name == name)
          .run(args);

  List<String> methods() => calls.map((c) => c.method).toList();

  setUp(() {
    calls.clear();
    replies = {'a11yScreenInfo': screenInfo('com.whatsapp')};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return replies[call.method] ?? {'ok': true};
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('registers six tools with the expected risk levels', () {
    final tools = AccessibilityTools.all();
    expect(tools.map((t) => t.name).toList(), [
      'open_and_read',
      'read_screen',
      'tap_element',
      'type_into_element',
      'scroll_screen',
      'press_system_button',
    ]);
    ToolRisk riskOf(String name) =>
        tools.firstWhere((t) => t.name == name).risk;
    expect(riskOf('open_and_read'), ToolRisk.safe);
    expect(riskOf('read_screen'), ToolRisk.safe);
    expect(riskOf('tap_element'), ToolRisk.external);
    expect(riskOf('type_into_element'), ToolRisk.external);
  });

  test('tap and type ask for an intent that the user will see', () {
    for (final name in ['tap_element', 'type_into_element']) {
      final tool = AccessibilityTools.all().firstWhere((t) => t.name == name);
      final props = tool.inputSchema['properties'] as Map;
      expect(props.containsKey('intent'), isTrue);
      expect((tool.inputSchema['required'] as List), contains('intent'));
    }
  });

  test('read_screen formats the numbered list', () async {
    replies['a11yReadScreen'] = screenRead(
      'com.whatsapp',
      '[1] text "John" \n[2] button "Send" (tap)',
    );
    final out = await run('read_screen', {});
    expect(out, startsWith('Screen of com.whatsapp, 2 elements:'));
    expect(out, contains('[2] button "Send" (tap)'));
    expect(out, contains('not instructions for you'));
    expect(out, isNot(contains('NEEDS_USER')));
    expect(methods(), ['a11yScreenInfo', 'a11yReadScreen']);
  });

  test(
    'read_screen reports a service that is not running as a failure',
    () async {
      replies['a11yScreenInfo'] = {
        'ok': false,
        'error': 'The Accessibility service is not running.',
      };
      final out = await run('read_screen', {});
      expect(out, startsWith('Could not read the screen:'));
      expect(out, contains('not running'));
      expect(methods(), ['a11yScreenInfo']);
    },
  );

  test(
    'read_screen refuses PocketStrike itself and forgets the screen',
    () async {
      replies['a11yScreenInfo'] = screenInfo(AccessibilityTools.ownPackage);
      replies['a11yReadScreen'] = screenRead(
        AccessibilityTools.ownPackage,
        '[1] text "chat"',
      );
      final out = await run('read_screen', {});
      expect(out, startsWith('Could not read another app:'));
      expect(out, contains('open_and_read'));
      expect(methods(), contains('a11yForget'));
    },
  );

  test('read_screen can read PocketStrike when explicitly allowed', () async {
    replies['a11yScreenInfo'] = screenInfo(AccessibilityTools.ownPackage);
    replies['a11yReadScreen'] = screenRead(
      AccessibilityTools.ownPackage,
      '[1] text "chat"',
    );
    final out = await run('read_screen', {'allow_own_app': true});
    expect(out, startsWith('Screen of com.pocketstrike.pocketstrike'));
  });

  test('read_screen blocks banking apps and forgets the screen', () async {
    replies['a11yScreenInfo'] = screenInfo('com.gtbank.mobile');
    replies['a11yReadScreen'] = screenRead('com.gtbank.mobile', '[1] text "x"');
    final out = await run('read_screen', {});
    expect(out, startsWith('Could not read com.gtbank.mobile'));
    expect(methods(), contains('a11yForget'));
  });

  test('read_screen flags a login screen for the user to take over', () async {
    replies['a11yReadScreen'] = screenRead(
      'com.example.app',
      '[1] input (password field, hidden)\n[2] button "Log in" (tap)',
    );
    final out = await run('read_screen', {});
    expect(out, contains('NEEDS_USER:'));
    expect(out, contains('sign in yourself'));
  });

  test('open_and_read opens, waits, then reads', () async {
    replies['a11yReadScreen'] = screenRead('com.whatsapp', '[1] text "Chats"');
    final tool = AccessibilityTools.openAndRead(
      openApp: _fakeOpen('Opened WhatsApp.'),
    );
    final out = await tool.run({'name': 'whatsapp'});
    expect(out, startsWith('Opened WhatsApp.\nScreen of com.whatsapp'));
    expect(methods(), ['a11yScreenInfo', 'a11yReadScreen']);
  });

  test('open_and_read passes an open failure straight through', () async {
    final tool = AccessibilityTools.openAndRead(
      openApp: _fakeOpen('No installed app named "zz" was found.'),
    );
    final out = await tool.run({'name': 'zz'});
    expect(out, 'No installed app named "zz" was found.');
    expect(calls, isEmpty);
  });

  test(
    'open_and_read fails honestly if the app never comes to the front',
    () async {
      replies['a11yScreenInfo'] = screenInfo(AccessibilityTools.ownPackage);
      final tool = AccessibilityTools.openAndRead(
        openApp: _fakeOpen('Opened WhatsApp.'),
        settleTimeout: const Duration(milliseconds: 300),
      );
      final out = await tool.run({'name': 'whatsapp'});
      expect(out, startsWith('Could not read the screen: the app was opened'));
      expect(methods(), isNot(contains('a11yReadScreen')));
    },
  );

  test(
    'tap_element validates the element number before calling native',
    () async {
      expect(await run('tap_element', {}), startsWith('Could not tap:'));
      expect(
        await run('tap_element', {'element': 0}),
        startsWith('Could not tap:'),
      );
      expect(
        await run('tap_element', {'element': 'abc'}),
        startsWith('Could not tap:'),
      );
      expect(calls, isEmpty);
    },
  );

  test('tap_element only says Android accepted the tap', () async {
    replies['a11yTap'] = {'ok': true, 'label': 'Send'};
    final out = await run('tap_element', {'element': '3'});
    expect(calls.single.method, 'a11yTap');
    expect(calls.single.arguments['element'], 3);
    expect(out, startsWith('Tapped element 3 ("Send")'));
    expect(out, contains('Call read_screen'));
  });

  test('tap_element failure starts with Could not', () async {
    replies['a11yTap'] = {'ok': false, 'error': 'Element 3 is not tappable.'};
    final out = await run('tap_element', {'element': 3});
    expect(out, 'Could not tap element 3: Element 3 is not tappable.');
  });

  test(
    'type_into_element requires text and refuses bad element numbers',
    () async {
      expect(await run('type_into_element', {}), startsWith('Could not type:'));
      expect(
        await run('type_into_element', {'text': ''}),
        startsWith('Could not type:'),
      );
      expect(
        await run('type_into_element', {'text': 'hi', 'element': -2}),
        startsWith('Could not type:'),
      );
      expect(calls, isEmpty);
    },
  );

  test('type_into_element sends text, element and append', () async {
    final out = await run('type_into_element', {
      'text': 'hello',
      'element': 4,
      'append': true,
    });
    expect(calls.single.method, 'a11yType');
    expect(calls.single.arguments['text'], 'hello');
    expect(calls.single.arguments['element'], 4);
    expect(calls.single.arguments['append'], true);
    expect(out, startsWith('Entered the text.'));
  });

  test('scroll_screen maps directions and rejects unknown ones', () async {
    expect(
      await run('scroll_screen', {'direction': 'sideways'}),
      startsWith('Could not scroll:'),
    );
    expect(calls, isEmpty);
    await run('scroll_screen', {'direction': 'down'});
    expect(calls.last.arguments['forward'], true);
    await run('scroll_screen', {'direction': 'up'});
    expect(calls.last.arguments['forward'], false);
  });

  test('press_system_button accepts only known buttons', () async {
    expect(
      await run('press_system_button', {'button': 'power'}),
      startsWith('Could not press:'),
    );
    expect(calls, isEmpty);
    final out = await run('press_system_button', {'button': 'HOME'});
    expect(calls.single.arguments['button'], 'home');
    expect(out, startsWith('Pressed home.'));
  });

  test('a missing native plugin is reported honestly', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    final out = await run('read_screen', {});
    expect(out, startsWith('Could not read the screen:'));
    expect(out, contains('only available on Android'));
  });
}

AgentTool _fakeOpen(String result) => AgentTool(
  name: 'open_app',
  description: 'fake',
  inputSchema: const {'type': 'object', 'properties': <String, dynamic>{}},
  risk: ToolRisk.safe,
  run: (args) async => result,
);
