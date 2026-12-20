import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/agent/data/command_router.dart';

void main() {
  group('direct screen commands', () {
    test('read screen runs read_screen and allows PocketStrike itself', () {
      final r = CommandRouter.route('read screen')!;
      expect(r.tool, 'read_screen');
      expect(r.args['allow_own_app'], true);
      expect(r.delaySeconds, 0);
    });

    test('read screen in 5 waits so the user can switch apps', () {
      final r = CommandRouter.route('Read the screen in 5 seconds')!;
      expect(r.tool, 'read_screen');
      expect(r.delaySeconds, 5);
      expect(r.args['allow_own_app'], false);
    });

    test('delay is capped at 30 seconds', () {
      expect(CommandRouter.route('read screen in 99')!.delaySeconds, 30);
    });

    test('tap N is a direct user command with an intent', () {
      final r = CommandRouter.route('tap 3')!;
      expect(r.tool, 'tap_element');
      expect(r.args['element'], 3);
      expect(r.args['intent'], contains('Tap element 3'));
      expect(r.userDirect, isTrue);
    });

    test('tap element N in S sets the delay', () {
      final r = CommandRouter.route('tap element 12 in 4')!;
      expect(r.args['element'], 12);
      expect(r.delaySeconds, 4);
    });

    test('scroll and press commands', () {
      expect(CommandRouter.route('scroll down')!.args['direction'], 'down');
      expect(CommandRouter.route('press home')!.args['button'], 'home');
      expect(CommandRouter.route('go back')!.args['button'], 'back');
      expect(CommandRouter.route('press recent')!.args['button'], 'recents');
      expect(CommandRouter.route('press home')!.userDirect, isFalse);
    });

    test('type needs quotes and keeps the original case', () {
      final r = CommandRouter.route('type "Hi John" into 4')!;
      expect(r.tool, 'type_into_element');
      expect(r.args['text'], 'Hi John');
      expect(r.args['element'], 4);
      expect(r.userDirect, isTrue);
      final noElement = CommandRouter.route('type "hello there"')!;
      expect(noElement.args.containsKey('element'), isFalse);
    });

    test('open X and read screen uses open_and_read', () {
      final r = CommandRouter.route('open whatsapp and read screen')!;
      expect(r.tool, 'open_and_read');
      expect(r.args['name'], 'whatsapp');
    });

    test('ordinary sentences are not hijacked', () {
      expect(CommandRouter.route('how do I tap a button'), isNull);
      expect(CommandRouter.route('type of cloud storage'), isNull);
      expect(CommandRouter.route('tap dance history'), isNull);
    });

    test('older rules still work', () {
      expect(CommandRouter.route('what time is it')!.tool, 'get_current_time');
    });
  });

  group('routeRecipe', () {
    test('send NAME on WhatsApp: message', () {
      final r = CommandRouter.routeRecipe(
        "send John on WhatsApp: I'm on my way",
      )!;
      expect(r.kind, 'whatsapp_send');
      expect(r.args['name'], 'John');
      expect(r.args['message'], "I'm on my way");
    });

    test('send a whatsapp message to NAME saying ...', () {
      final r = CommandRouter.routeRecipe(
        'send a whatsapp message to Mary saying I will be late',
      )!;
      expect(r.args['name'], 'Mary');
      expect(r.args['message'], 'I will be late');
    });

    test('whatsapp NAME: message', () {
      final r = CommandRouter.routeRecipe('whatsapp Mom: dinner is ready')!;
      expect(r.args['name'], 'Mom');
      expect(r.args['message'], 'dinner is ready');
    });

    test('message NAME on whatsapp saying ...', () {
      final r = CommandRouter.routeRecipe(
        'message Chuks on whatsapp saying hello',
      )!;
      expect(r.args['name'], 'Chuks');
      expect(r.args['message'], 'hello');
    });

    test('smart apostrophes are normalised', () {
      final r = CommandRouter.routeRecipe('send John on WhatsApp: I’m late')!;
      expect(r.args['message'], "I'm late");
    });

    test('needs the word whatsapp and a separator', () {
      expect(CommandRouter.routeRecipe('send John: hello'), isNull);
      expect(CommandRouter.routeRecipe('tell me how to use whatsapp'), isNull);
      expect(CommandRouter.routeRecipe('open whatsapp'), isNull);
    });
  });
}
