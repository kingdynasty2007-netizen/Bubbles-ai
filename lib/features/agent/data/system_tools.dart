import 'package:flutter/services.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';

/// Phone tools backed by the native system bridge (volume, flashlight,
/// alarms, timers, dialer, SMS composer, calendar, links, settings pages).
///
/// Every tool validates its arguments before touching native code and returns
/// an honest message. Tools that hand off to another app (dialer, SMS,
/// calendar) only open it prefilled: the user taps the final button.
class SystemTools {
  const SystemTools._();

  static const MethodChannel _channel =
      MethodChannel('com.pocketstrike.app/system');

  static const List<String> settingsPages = [
    'wifi',
    'bluetooth',
    'display',
    'sound',
    'battery',
    'location',
    'accessibility',
    'notifications',
    'app_details',
  ];

  static List<AgentTool> all() => [
        getVolume(),
        setVolume(),
        setFlashlight(),
        setAlarm(),
        setTimer(),
        dialNumber(),
        composeSms(),
        addCalendarEvent(),
        openUrl(),
        openSettingsPage(),
      ];

  // ---- Helpers ----------------------------------------------------------

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _failure(PlatformException e, String action) =>
      'Could not $action: ${e.message ?? e.code}';

  static const Map<String, dynamic> _noArgs = {
    'type': 'object',
    'properties': <String, dynamic>{},
  };

  // ---- Volume -----------------------------------------------------------

  static AgentTool getVolume() => AgentTool(
        name: 'get_volume',
        description: 'Returns the current media volume as a percentage.',
        inputSchema: _noArgs,
        risk: ToolRisk.safe,
        run: (args) async {
          try {
            final data =
                await _channel.invokeMapMethod<String, dynamic>('getVolume');
            final percent = _asInt(data?['percent']);
            if (percent == null) return 'Volume unavailable on this device.';
            return 'Media volume is $percent%.';
          } on PlatformException catch (e) {
            return _failure(e, 'read the volume');
          } on MissingPluginException {
            return 'Volume unavailable on this device.';
          }
        },
      );

  static AgentTool setVolume() => AgentTool(
        name: 'set_volume',
        description:
            'Sets the media volume. Give either percent (0-100) for an '
            'absolute level or delta_percent (for example 10 or -10) to '
            'change it relative to the current level.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'percent': {
              'type': 'integer',
              'description': 'Absolute volume from 0 to 100.',
            },
            'delta_percent': {
              'type': 'integer',
              'description': 'Relative change from -100 to 100.',
            },
          },
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final percent = _asInt(args['percent']);
          final delta = _asInt(args['delta_percent']);
          if (percent == null && delta == null) {
            return 'Error: give percent (0-100) or delta_percent.';
          }
          try {
            var target = percent;
            if (target == null) {
              final data =
                  await _channel.invokeMapMethod<String, dynamic>('getVolume');
              final current = _asInt(data?['percent']);
              if (current == null) return 'Volume unavailable on this device.';
              target = current + delta!;
            }
            target = target.clamp(0, 100);
            final now = await _channel.invokeMethod<Object?>(
              'setVolume',
              {'percent': target},
            );
            return 'Media volume is now ${_asInt(now) ?? target}%.';
          } on PlatformException catch (e) {
            return _failure(e, 'change the volume');
          } on MissingPluginException {
            return 'Volume control unavailable on this device.';
          }
        },
      );

  // ---- Flashlight -------------------------------------------------------

  static AgentTool setFlashlight() => AgentTool(
        name: 'set_flashlight',
        description: 'Turns the flashlight on or off.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'on': {'type': 'boolean', 'description': 'true for on, false for off.'},
          },
          'required': ['on'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final on = args['on'];
          if (on is! bool) return 'Error: on must be true or false.';
          try {
            await _channel.invokeMethod<Object?>('setFlashlight', {'on': on});
            return on ? 'Flashlight is on.' : 'Flashlight is off.';
          } on PlatformException catch (e) {
            return _failure(e, 'switch the flashlight');
          } on MissingPluginException {
            return 'Flashlight unavailable on this device.';
          }
        },
      );

  // ---- Alarm / timer ----------------------------------------------------

  static AgentTool setAlarm() => AgentTool(
        name: 'set_alarm',
        description:
            'Sets an alarm in the clock app for a time of day. Hour is 0-23.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'hour': {'type': 'integer', 'description': 'Hour, 0-23.'},
            'minute': {'type': 'integer', 'description': 'Minute, 0-59.'},
            'label': {'type': 'string', 'description': 'Optional label.'},
          },
          'required': ['hour', 'minute'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final hour = _asInt(args['hour']);
          final minute = _asInt(args['minute']);
          if (hour == null || minute == null) {
            return 'Error: hour and minute are required.';
          }
          if (hour < 0 || hour > 23) return 'Error: hour must be 0-23.';
          if (minute < 0 || minute > 59) return 'Error: minute must be 0-59.';
          final label = (args['label'] as String?)?.trim() ?? '';
          try {
            await _channel.invokeMethod<Object?>('setAlarm', {
              'hour': hour,
              'minute': minute,
              'label': label,
            });
            return 'Alarm set for ${_two(hour)}:${_two(minute)}.';
          } on PlatformException catch (e) {
            return _failure(e, 'set the alarm');
          } on MissingPluginException {
            return 'Alarms unavailable on this device.';
          }
        },
      );

  static AgentTool setTimer() => AgentTool(
        name: 'set_timer',
        description: 'Starts a countdown timer in the clock app.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'seconds': {
              'type': 'integer',
              'description': 'Duration in seconds, 1-86400.',
            },
            'label': {'type': 'string', 'description': 'Optional label.'},
          },
          'required': ['seconds'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final seconds = _asInt(args['seconds']);
          if (seconds == null) return 'Error: seconds is required.';
          if (seconds < 1 || seconds > 86400) {
            return 'Error: seconds must be between 1 and 86400.';
          }
          final label = (args['label'] as String?)?.trim() ?? '';
          try {
            await _channel.invokeMethod<Object?>('setTimer', {
              'seconds': seconds,
              'label': label,
            });
            return 'Timer started for ${_describeDuration(seconds)}.';
          } on PlatformException catch (e) {
            return _failure(e, 'start the timer');
          } on MissingPluginException {
            return 'Timers unavailable on this device.';
          }
        },
      );

  static String _describeDuration(int seconds) {
    if (seconds % 3600 == 0) {
      final h = seconds ~/ 3600;
      return '$h hour${h == 1 ? '' : 's'}';
    }
    if (seconds % 60 == 0) {
      final m = seconds ~/ 60;
      return '$m minute${m == 1 ? '' : 's'}';
    }
    return '$seconds second${seconds == 1 ? '' : 's'}';
  }

  // ---- Dialer, SMS, calendar, links ------------------------------------

  static final RegExp _phonePattern = RegExp(r'^[+\d][\d\s\-().]{2,24}$');

  static AgentTool dialNumber() => AgentTool(
        name: 'dial_number',
        description:
            'Opens the phone dialer with a number filled in. The user must '
            'press the call button themselves.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'number': {'type': 'string', 'description': 'Phone number.'},
          },
          'required': ['number'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final number = (args['number'] as String?)?.trim() ?? '';
          if (!_phonePattern.hasMatch(number)) {
            return 'Error: that does not look like a phone number.';
          }
          try {
            await _channel.invokeMethod<Object?>('dial', {'number': number});
            return 'Opened the dialer with $number. Press the call button to dial.';
          } on PlatformException catch (e) {
            return _failure(e, 'open the dialer');
          } on MissingPluginException {
            return 'Dialer unavailable on this device.';
          }
        },
      );

  static AgentTool composeSms() => AgentTool(
        name: 'compose_sms',
        description:
            'Opens the SMS composer with a number and message filled in. '
            'Nothing is sent until the user presses send.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'number': {'type': 'string', 'description': 'Phone number.'},
            'body': {'type': 'string', 'description': 'Message text.'},
          },
          'required': ['number', 'body'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final number = (args['number'] as String?)?.trim() ?? '';
          final body = (args['body'] as String?) ?? '';
          if (!_phonePattern.hasMatch(number)) {
            return 'Error: that does not look like a phone number.';
          }
          if (body.trim().isEmpty) return 'Error: the message is empty.';
          try {
            await _channel.invokeMethod<Object?>('composeSms', {
              'number': number,
              'body': body,
            });
            return 'Opened the message composer for $number. '
                'It has not been sent: press send to send it.';
          } on PlatformException catch (e) {
            return _failure(e, 'open the message composer');
          } on MissingPluginException {
            return 'SMS composer unavailable on this device.';
          }
        },
      );

  static AgentTool addCalendarEvent() => AgentTool(
        name: 'add_calendar_event',
        description:
            'Opens the calendar app with a new event filled in. The user '
            'must press save. Times are ISO 8601 local time such as '
            '2026-12-14T15:30:00.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'title': {'type': 'string'},
            'start_iso': {'type': 'string', 'description': 'Start, ISO 8601.'},
            'end_iso': {
              'type': 'string',
              'description': 'End, ISO 8601. Defaults to one hour after start.',
            },
            'location': {'type': 'string'},
            'description': {'type': 'string'},
          },
          'required': ['title', 'start_iso'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final title = (args['title'] as String?)?.trim() ?? '';
          if (title.isEmpty) return 'Error: title is required.';
          final start = DateTime.tryParse((args['start_iso'] as String?) ?? '');
          if (start == null) return 'Error: start_iso is not a valid date.';
          final endRaw = (args['end_iso'] as String?) ?? '';
          final end = endRaw.isEmpty
              ? start.add(const Duration(hours: 1))
              : DateTime.tryParse(endRaw);
          if (end == null) return 'Error: end_iso is not a valid date.';
          if (end.isBefore(start)) return 'Error: the end is before the start.';
          try {
            await _channel.invokeMethod<Object?>('addCalendarEvent', {
              'title': title,
              'startMillis': start.millisecondsSinceEpoch,
              'endMillis': end.millisecondsSinceEpoch,
              'location': (args['location'] as String?) ?? '',
              'description': (args['description'] as String?) ?? '',
            });
            return 'Opened the calendar with "$title". '
                'It is not saved yet: press save.';
          } on PlatformException catch (e) {
            return _failure(e, 'open the calendar');
          } on MissingPluginException {
            return 'Calendar unavailable on this device.';
          }
        },
      );

  /// True only for well-formed http and https links with a host.
  static bool isSafeUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
  }

  static AgentTool openUrl() => AgentTool(
        name: 'open_url',
        description: 'Opens an http or https link in the browser.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'url': {'type': 'string', 'description': 'An http(s) link.'},
          },
          'required': ['url'],
        },
        // A link can be used to lure the user somewhere harmful, so this one
        // goes through the confirmation card.
        risk: ToolRisk.external,
        run: (args) async {
          final url = (args['url'] as String?)?.trim() ?? '';
          if (!isSafeUrl(url)) {
            return 'Error: only http and https links are allowed.';
          }
          try {
            await _channel.invokeMethod<Object?>('openUrl', {'url': url});
            return 'Opened $url.';
          } on PlatformException catch (e) {
            return _failure(e, 'open the link');
          } on MissingPluginException {
            return 'Opening links is unavailable on this device.';
          }
        },
      );

  static AgentTool openSettingsPage() => AgentTool(
        name: 'open_settings_page',
        description:
            'Opens a system settings page. Allowed pages: '
            '${settingsPages.join(', ')}.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'page': {
              'type': 'string',
              'enum': [
                'wifi',
                'bluetooth',
                'display',
                'sound',
                'battery',
                'location',
                'accessibility',
                'notifications',
                'app_details',
              ],
            },
          },
          'required': ['page'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final page = (args['page'] as String?)?.trim().toLowerCase() ?? '';
          if (!settingsPages.contains(page)) {
            return 'Error: unknown page. Allowed: ${settingsPages.join(', ')}.';
          }
          try {
            await _channel.invokeMethod<Object?>('openSettingsPage', {'page': page});
            return 'Opened the $page settings page.';
          } on PlatformException catch (e) {
            return _failure(e, 'open settings');
          } on MissingPluginException {
            return 'Settings pages are unavailable on this device.';
          }
        },
      );
}
