/// Instant command routing for simple, unambiguous phone commands.
///
/// Pure Dart (no Flutter imports) so it is fast and trivially testable.
/// A message that does not match a rule exactly returns null and is handled
/// by the normal agent flow (the model). The router never guesses.
library;

/// A command the router decided it can run directly, without a model call.
class RoutedCommand {
  const RoutedCommand(this.tool, this.args, this.rule);

  /// Name of the agent tool to run (must exist in the built-in tool list).
  final String tool;

  /// Arguments for the tool.
  final Map<String, dynamic> args;

  /// Short rule id, used for logging and tests.
  final String rule;

  @override
  String toString() => 'RoutedCommand($tool, $args, rule=$rule)';
}

class CommandRouter {
  const CommandRouter._();

  /// Messages longer than this many words are never routed.
  static const int maxWords = 8;

  static const List<String> _blockedPhrases = [
    'how do i',
    'how to',
    'how does',
    'why ',
    'explain',
    'what is a ',
    'what is an ',
    'what are',
    'tell me about',
    'difference between',
    ' and then ',
    ' then ',
  ];

  static const Set<String> _notAnAppWords = {
    'folder',
    'folders',
    'file',
    'files',
    'document',
    'documents',
    'link',
    'url',
    'website',
    'page',
    'tab',
    'chat',
    'conversation',
    'message',
    'messages',
  };

  /// Returns a [RoutedCommand] when [input] matches a rule exactly.
  static RoutedCommand? route(String input) {
    final text = _normalize(input);
    if (text.isEmpty) return null;
    if (text.split(' ').length > maxWords) return null;
    for (final phrase in _blockedPhrases) {
      if (' $text '.contains(phrase)) return null;
    }
    return _time(text) ??
        _battery(text) ??
        _network(text) ??
        _flashlight(text) ??
        _volume(text) ??
        _timer(text) ??
        _alarm(text) ??
        _openApp(text);
  }

  static String _normalize(String input) {
    var t = input.toLowerCase().trim();
    t = t.replaceAll(RegExp(r'[\u2018\u2019]'), "'");
    t = t.replaceAll(RegExp(r'[.,!?;:]+$'), '').trim();
    t = t.replaceAll(RegExp(r'\s+'), ' ');
    // Politeness wrappers that never change the meaning.
    final leading = RegExp(
        r"^(hey|hi|hello|ok|okay|yo|um|uh|just|quickly|please|can you|could you|would you|will you|go ahead and|i want you to|i need you to)\s+");
    var previous = '';
    while (previous != t) {
      previous = t;
      t = t.replaceFirst(leading, '');
    }
    final trailing = RegExp(r'\s+(please|for me|now|thanks|thank you)$');
    previous = '';
    while (previous != t) {
      previous = t;
      t = t.replaceFirst(trailing, '');
    }
    return t.trim();
  }

  static RoutedCommand? _time(String t) {
    const rules = {
      'what time is it',
      "what's the time",
      'what is the time',
      'whats the time',
      'time',
      'current time',
      'time now',
      "what's the date",
      'what is the date',
      "what's today's date",
      "today's date",
      'todays date',
      'what date is it',
      'date',
      'what day is it',
      "what's the date today",
    };
    if (rules.contains(t)) {
      return const RoutedCommand('get_current_time', {}, 'time');
    }
    return null;
  }

  static RoutedCommand? _battery(String t) {
    final ok = RegExp(
      r"^(battery|battery (level|percentage|percent|status)|(what's|what is|whats) my battery( level| percentage| percent| status)?|how much battery( do i have| is left| left)?|check (my )?battery)$",
    ).hasMatch(t);
    return ok
        ? const RoutedCommand('get_battery_status', {}, 'battery')
        : null;
  }

  static RoutedCommand? _network(String t) {
    final ok = RegExp(
      r"^(network|network status|wi-?fi status|internet status|am i online|am i connected( to the internet)?|is my internet working|check (my )?(network|internet|wi-?fi))$",
    ).hasMatch(t);
    return ok
        ? const RoutedCommand('get_network_info', {}, 'network')
        : null;
  }

  static RoutedCommand? _flashlight(String t) {
    final m = RegExp(
      r'^(?:turn |switch )?(?:(on|off) (?:the |my )?(?:flashlight|torch)|(?:the |my )?(?:flashlight|torch) (on|off))$',
    ).firstMatch(t);
    if (m == null) return null;
    final state = m.group(1) ?? m.group(2);
    return RoutedCommand(
      'set_flashlight',
      {'on': state == 'on'},
      'flashlight',
    );
  }

  static RoutedCommand? _volume(String t) {
    final rel = RegExp(r'^(?:turn )?(?:the )?volume (up|down)$').firstMatch(t);
    if (rel != null) {
      final up = rel.group(1) == 'up';
      return RoutedCommand(
        'set_volume',
        {'delta_percent': up ? 10 : -10},
        'volume_relative',
      );
    }
    final abs = RegExp(
      r'^(?:set )?(?:the )?volume (?:to )?(\d{1,3})(?: ?(?:percent|%))?$',
    ).firstMatch(t);
    if (abs != null) {
      final value = int.parse(abs.group(1)!);
      if (value > 100) return null;
      return RoutedCommand('set_volume', {'percent': value}, 'volume_set');
    }
    return null;
  }

  static int? _unitSeconds(String unit) {
    if (unit.startsWith('sec')) return 1;
    if (unit.startsWith('min')) return 60;
    if (unit.startsWith('hour') || unit.startsWith('hr')) return 3600;
    return null;
  }

  static RoutedCommand? _timer(String t) {
    const unit = r'(seconds?|secs?|minutes?|mins?|hours?|hrs?)';
    final a = RegExp(
      '^(?:set|start|create) (?:a |an )?timer (?:for )?(\\d{1,5}) ?$unit\$',
    ).firstMatch(t);
    final b = RegExp('^(\\d{1,5}) ?$unit timer\$').firstMatch(t);
    final c = RegExp('^timer (?:for )?(\\d{1,5}) ?$unit\$').firstMatch(t);
    final m = a ?? b ?? c;
    if (m == null) return null;
    final n = int.parse(m.group(1)!);
    final mult = _unitSeconds(m.group(2)!);
    if (mult == null) return null;
    final seconds = n * mult;
    if (seconds < 1 || seconds > 86400) return null;
    return RoutedCommand('set_timer', {'seconds': seconds}, 'timer');
  }

  static RoutedCommand? _alarm(String t) {
    final m = RegExp(
      r'^(?:set|create) (?:an? )?alarm (?:for|at) (\d{1,2})(?::(\d{2}))? ?(am|pm|a\.m\.|p\.m\.)?$',
    ).firstMatch(t);
    if (m == null) return null;
    var hour = int.parse(m.group(1)!);
    final minute = m.group(2) == null ? 0 : int.parse(m.group(2)!);
    final suffix = m.group(3)?.replaceAll('.', '');
    if (minute < 0 || minute > 59) return null;
    if (suffix != null) {
      if (hour < 1 || hour > 12) return null;
      if (suffix == 'am') {
        if (hour == 12) hour = 0;
      } else {
        if (hour != 12) hour += 12;
      }
    } else if (hour < 0 || hour > 23) {
      return null;
    }
    return RoutedCommand(
      'set_alarm',
      {'hour': hour, 'minute': minute},
      'alarm',
    );
  }

  static RoutedCommand? _openApp(String t) {
    final m = RegExp(r'^(?:open|launch|start)(?: up)? (?:the |my )?(.+)$').firstMatch(t);
    if (m == null) return null;
    final name = m.group(1)!.trim();
    if (name.isEmpty) return null;
    final words = name.split(' ');
    if (words.length > 4) return null;
    for (final w in words) {
      if (_notAnAppWords.contains(w)) return null;
      if (w == 'a' || w == 'an') return null;
    }
    if (name.startsWith('http') || name.contains('/') || name.contains('.')) {
      return null;
    }
    return RoutedCommand('open_app', {'name': name}, 'open_app');
  }
}
