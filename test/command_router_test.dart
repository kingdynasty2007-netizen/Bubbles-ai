import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/agent/data/command_router.dart';

void main() {
  void routes(String input, String tool, [Map<String, dynamic>? args]) {
    final routed = CommandRouter.route(input);
    expect(routed, isNotNull, reason: '"$input" should route');
    expect(routed!.tool, tool, reason: '"$input" tool');
    if (args != null) {
      for (final entry in args.entries) {
        expect(routed.args[entry.key], entry.value,
            reason: '"$input" arg ${entry.key}');
      }
    }
  }

  void goesToModel(String input) {
    expect(CommandRouter.route(input), isNull,
        reason: '"$input" should go to the model');
  }

  group('routes simple commands', () {
    test('time and date', () {
      routes('What time is it?', 'get_current_time');
      routes("what's the time", 'get_current_time');
      routes('time', 'get_current_time');
      routes("What's the date today?", 'get_current_time');
      routes('what day is it', 'get_current_time');
    });

    test('battery and network', () {
      routes('battery', 'get_battery_status');
      routes("What's my battery level?", 'get_battery_status');
      routes('how much battery do i have', 'get_battery_status');
      routes('hey check my battery please', 'get_battery_status');
      routes('am I online', 'get_network_info');
      routes('wifi status', 'get_network_info');
      routes('is my internet working?', 'get_network_info');
    });

    test('flashlight', () {
      routes('flashlight on', 'set_flashlight', {'on': true});
      routes('Flashlight off', 'set_flashlight', {'on': false});
      routes('turn on the flashlight', 'set_flashlight', {'on': true});
      routes('turn the torch off', 'set_flashlight', {'on': false});
      routes('please switch off my flashlight', 'set_flashlight', {'on': false});
    });

    test('volume', () {
      routes('volume up', 'set_volume', {'delta_percent': 10});
      routes('Turn the volume down', 'set_volume', {'delta_percent': -10});
      routes('set volume to 40', 'set_volume', {'percent': 40});
      routes('volume 40', 'set_volume', {'percent': 40});
      routes('set volume to 75 percent', 'set_volume', {'percent': 75});
      routes('volume 100%', 'set_volume', {'percent': 100});
      routes('volume 0', 'set_volume', {'percent': 0});
    });

    test('timers', () {
      routes('Set a timer for 10 minutes', 'set_timer', {'seconds': 600});
      routes('10 minute timer', 'set_timer', {'seconds': 600});
      routes('set timer 30 seconds', 'set_timer', {'seconds': 30});
      routes('start a timer for 2 hours', 'set_timer', {'seconds': 7200});
      routes('timer for 5 mins', 'set_timer', {'seconds': 300});
      routes('set a timer for 1 minute', 'set_timer', {'seconds': 60});
    });

    test('alarms', () {
      routes('set alarm for 7:30 am', 'set_alarm', {'hour': 7, 'minute': 30});
      routes('Set an alarm at 6 pm', 'set_alarm', {'hour': 18, 'minute': 0});
      routes('set alarm for 12 am', 'set_alarm', {'hour': 0, 'minute': 0});
      routes('set alarm for 12 pm', 'set_alarm', {'hour': 12, 'minute': 0});
      routes('set alarm for 19:45', 'set_alarm', {'hour': 19, 'minute': 45});
      routes('set alarm for 7', 'set_alarm', {'hour': 7, 'minute': 0});
    });

    test('open app', () {
      routes('open WhatsApp', 'open_app', {'name': 'whatsapp'});
      routes('Please open WhatsApp', 'open_app', {'name': 'whatsapp'});
      routes('launch the camera', 'open_app', {'name': 'camera'});
      routes('can you open youtube for me', 'open_app', {'name': 'youtube'});
      routes('open google maps', 'open_app', {'name': 'google maps'});
      routes('open settings', 'open_app', {'name': 'settings'});
    });
  });

  group('leaves everything else to the model', () {
    test('invalid values', () {
      goesToModel('volume 101');
      goesToModel('set volume to loud');
      goesToModel('volume');
      goesToModel('set a timer for 0 minutes');
      goesToModel('set a timer for 25 hours');
      goesToModel('set a timer');
      goesToModel('set an alarm for 25:00');
      goesToModel('set alarm for 7:75 am');
      goesToModel('set alarm for 13 pm');
      goesToModel('set alarm for 0 am');
      goesToModel('set alarm');
    });

    test('not an app', () {
      goesToModel('open a folder called taxes and move my files');
      goesToModel('open the file');
      goesToModel('open https://example.com');
      goesToModel('open a new tab');
      goesToModel('open');
      goesToModel('open youtube.com');
    });

    test('questions, tasks and long sentences', () {
      goesToModel('explain how a battery works');
      goesToModel('why is my battery draining so fast');
      goesToModel('how do i set a timer');
      goesToModel('what is a timer in programming');
      goesToModel('what is an alarm clock');
      goesToModel('create a task');
      goesToModel('create a folder');
      goesToModel('send John a message');
      goesToModel('send john on whatsapp: i am on my way');
      goesToModel('write a poem about the battery');
      goesToModel('turn on the flashlight and then open whatsapp');
      goesToModel('please set a timer for 10 minutes and then remind me about the report');
      goesToModel('one two three four five six seven eight nine timer');
      goesToModel('');
      goesToModel('   ');
      goesToModel('hello');
    });
  });
}
