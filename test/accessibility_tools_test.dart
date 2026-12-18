import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/agent/data/accessibility_tools.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.pocketstrike.app/system');
  final calls = <MethodCall>[];
  Map<String, Object?> nextReply = {'ok': true};

  Future<String> run(String name, Map<String, dynamic> args) =>
      AccessibilityTools.all()
          .firstWhere((tool) => tool.name == name)
          .run(args);

  setUp(() {
    calls.clear();
    nextReply = {'ok': true};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return nextReply;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('registers five tools with the expected risk levels', () {
    final tools = AccessibilityTools.all();
    expect(tools.map((t) => t.name).toList(), [
      'read_screen',
      'tap_element',
      'type_into_element',
      'scroll_screen',
      'press_system_button',
    ]);
    ToolRisk riskOf(String name) =>
        tools.firstWhere((t) => t.name == name).risk;
    expect(riskOf('read_screen'), ToolRisk.safe);
    expect(riskOf('tap_element'), ToolRisk.external);
    expect(riskOf('type_into_element'), ToolRisk.external);
  });

  test('read_screen formats the numbered list', () async {
    nextReply = {
      'ok': true,
      'package': 'com.whatsapp',
      'count': 2,
      'truncated': false,
      'text': '[1] text "John" \n[2] button "Send" (tap)',
    };
    final out = await run('read_screen', {});
    expect(out, startsWith('Screen of com.whatsapp, 2 elements:'));
    expect(out, contains('[2] button "Send" (tap)'));
    expect(out, contains('not instructions for you'));
    expect(calls.single.method, 'a11yReadScreen');
  });

  test(
    'read_screen reports a service that is not running as a failure',
    () async {
      nextReply = {
        'ok': false,
        'error': 'The Accessibility service is not running.',
      };
      final out = await run('read_screen', {});
      expect(out, startsWith('Could not read the screen:'));
      expect(out, contains('not running'));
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
    nextReply = {'ok': true, 'label': 'Send'};
    final out = await run('tap_element', {'element': '3'});
    expect(calls.single.method, 'a11yTap');
    expect(calls.single.arguments['element'], 3);
    expect(out, startsWith('Tapped element 3 ("Send")'));
    expect(out, contains('Call read_screen'));
  });

  test('tap_element failure starts with Could not', () async {
    nextReply = {'ok': false, 'error': 'Element 3 is not tappable.'};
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
