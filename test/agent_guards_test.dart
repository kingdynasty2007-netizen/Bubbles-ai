import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/core/models/chat_models.dart';
import 'package:pocketstrike/features/agent/data/agent_guards.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';

ChatMessage _tool(String id, String name, String content) => ChatMessage(
  id: id,
  role: MessageRole.tool,
  content: content,
  toolCallId: id,
  toolName: name,
);

void main() {
  group('AgentGuards.pruneScreenReads', () {
    test('keeps only the newest screen read in full', () {
      final messages = [
        _tool('1', 'read_screen', 'Screen of a, 3 elements:\n[1] text "A"'),
        _tool('2', 'tap_element', 'Tapped element 1.'),
        _tool('3', 'open_and_read', 'Opened X.\nScreen of x, 2 elements:'),
        _tool('4', 'read_screen', 'Screen of b, 4 elements:\n[1] text "B"'),
      ];
      AgentGuards.pruneScreenReads(messages);
      expect(messages[0].content, AgentGuards.prunedNote);
      expect(messages[1].content, 'Tapped element 1.');
      expect(messages[2].content, AgentGuards.prunedNote);
      expect(messages[3].content, contains('Screen of b'));
      expect(messages[0].toolName, 'read_screen');
      expect(messages[0].toolCallId, '1');
    });

    test('does nothing when there is no screen read', () {
      final messages = [_tool('1', 'tap_element', 'Tapped element 1.')];
      AgentGuards.pruneScreenReads(messages);
      expect(messages.single.content, 'Tapped element 1.');
    });
  });

  group('AgentGuards.isBlockedPackage', () {
    test('blocks banking, wallet and password apps', () {
      expect(AgentGuards.isBlockedPackage('com.gtbank.mobile'), isTrue);
      expect(AgentGuards.isBlockedPackage('team.opay.pay'), isTrue);
      expect(AgentGuards.isBlockedPackage('com.bitwarden.mobile'), isTrue);
    });

    test('allows normal apps', () {
      expect(AgentGuards.isBlockedPackage('com.whatsapp'), isFalse);
      expect(AgentGuards.isBlockedPackage('com.android.settings'), isFalse);
      expect(AgentGuards.isBlockedPackage(''), isFalse);
    });
  });

  group('AgentGuards.needsUserReason', () {
    test('flags a password field', () {
      final reason = AgentGuards.needsUserReason(
        'com.example',
        '[1] input (password field, hidden)',
      );
      expect(reason, contains('login screen'));
    });

    test('flags a captcha', () {
      expect(
        AgentGuards.needsUserReason(
          'com.example',
          '[1] text "I\'m not a robot"',
        ),
        contains('captcha'),
      );
    });

    test('flags a permission dialog', () {
      expect(
        AgentGuards.needsUserReason(
          'com.google.android.permissioncontroller',
          '[1] button "Allow"',
        ),
        contains('permission'),
      );
    });

    test('leaves normal screens alone', () {
      expect(
        AgentGuards.needsUserReason('com.whatsapp', '[1] text "Chats"'),
        isNull,
      );
    });
  });

  group('AgentGuards.isTransientError', () {
    test('retries busy-server and short rate-limit errors', () {
      expect(
        AgentGuards.isTransientError('HTTP 503: model is overloaded'),
        isTrue,
      );
      expect(
        AgentGuards.isTransientError('The service is UNAVAILABLE'),
        isTrue,
      );
      expect(AgentGuards.isTransientError('429 Too Many Requests'), isTrue);
      expect(AgentGuards.isTransientError('Connection reset by peer'), isTrue);
    });

    test('does not retry errors that will not fix themselves', () {
      expect(
        AgentGuards.isTransientError('HTTP 401: invalid API key'),
        isFalse,
      );
      expect(AgentGuards.isTransientError('HTTP 400: bad request'), isFalse);
    });
  });

  group('slimTools', () {
    AgentTool tool(String name) => AgentTool(
      name: name,
      description: name,
      inputSchema: const {'type': 'object', 'properties': <String, dynamic>{}},
      risk: ToolRisk.safe,
      run: (args) async => '',
    );
    final all = [tool('read_screen'), tool('open_app'), tool('web_search')];
    ChatMessage user(String text) =>
        ChatMessage(id: 'u', role: MessageRole.user, content: text);

    test('detects phone tasks', () {
      expect(AgentGuards.isPhoneTask('open whatsapp'), isTrue);
      expect(AgentGuards.isPhoneTask('tap the search icon'), isTrue);
      expect(AgentGuards.isPhoneTask('write a python script'), isFalse);
      expect(AgentGuards.isPhoneTask(''), isFalse);
    });

    test('a phone task gets only phone tools', () {
      final slim = AgentGuards.slimTools(all, [user('open whatsapp')]);
      expect(slim.map((t) => t.name).toList(), ['read_screen', 'open_app']);
    });

    test('other tasks keep every tool', () {
      final slim = AgentGuards.slimTools(all, [
        user('search the web for dogs'),
      ]);
      expect(slim.length, 3);
    });
  });

  group('LoopGuard', () {
    test('stops after the time limit', () {
      var now = Duration.zero;
      final guard = LoopGuard(
        maxDuration: const Duration(minutes: 3),
        elapsed: () => now,
      );
      expect(guard.checkTime(), isNull);
      now = const Duration(minutes: 3, seconds: 1);
      expect(guard.checkTime(), contains('3 minutes'));
    });

    test('stops when the same screen is read three times', () {
      final guard = LoopGuard();
      const screen = 'Screen of a, 1 elements:\n[1] text "A"';
      expect(guard.record('read_screen', screen, isError: false), isNull);
      expect(guard.record('read_screen', screen, isError: false), isNull);
      expect(
        guard.record('read_screen', screen, isError: false),
        contains('has not changed'),
      );
    });

    test('a changed screen resets the same-screen count', () {
      final guard = LoopGuard();
      expect(guard.record('read_screen', 'Screen A', isError: false), isNull);
      expect(guard.record('read_screen', 'Screen A', isError: false), isNull);
      expect(guard.record('read_screen', 'Screen B', isError: false), isNull);
      expect(guard.record('read_screen', 'Screen B', isError: false), isNull);
    });

    test('stops after five failures in a row and resets on success', () {
      final guard = LoopGuard();
      for (var i = 0; i < 4; i++) {
        expect(
          guard.record(
            'tap_element',
            'Could not tap element 9: gone.',
            isError: false,
          ),
          isNull,
        );
      }
      expect(
        guard.record('press_system_button', 'Pressed home.', isError: false),
        isNull,
      );
      for (var i = 0; i < 4; i++) {
        expect(
          guard.record(
            'tap_element',
            'Could not tap element 9: gone.',
            isError: false,
          ),
          isNull,
        );
      }
      expect(
        guard.record(
          'tap_element',
          'Could not tap element 9: gone.',
          isError: false,
        ),
        contains('5 actions in a row'),
      );
    });

    test('stops at once when a screen needs the user', () {
      final guard = LoopGuard();
      final reason = guard.record(
        'read_screen',
        'Screen of x, 1 elements:\n[1] text "A"\n'
            'NEEDS_USER: This looks like a login screen. Please sign in yourself.',
        isError: false,
      );
      expect(reason, startsWith('This looks like a login screen'));
    });
  });
}
