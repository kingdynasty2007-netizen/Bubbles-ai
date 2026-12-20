import '../../../core/models/chat_models.dart';
import '../domain/agent_tool.dart';
import 'claim_guard.dart';

/// Pure helpers that keep the phone-control agent loop safe and cheap.
class AgentGuards {
  const AgentGuards._();

  /// Tools whose result is a full screen read.
  static const Set<String> screenTools = {'read_screen', 'open_and_read'};

  /// A tool adds this marker when a human must take over (login, captcha,
  /// permission dialog). The loop stops when it sees it.
  static const String needsUserMarker = 'NEEDS_USER:';

  static const String prunedNote =
      '[Older screen read removed to save space. Call read_screen again if '
      'you need the current screen.]';

  /// Best-effort blocklist by package name: banking, wallet, payment and
  /// password apps are never read or controlled.
  static const List<String> _blockedWords = [
    'bank',
    'wallet',
    'paypal',
    'opay',
    'palmpay',
    'kuda',
    'moniepoint',
    'paystack',
    'flutterwave',
    'authenticator',
    'bitwarden',
    'lastpass',
    'keepass',
    '1password',
    'dashlane',
    'passwordmanager',
  ];

  static const Set<String> _dialogPackages = {
    'com.google.android.permissioncontroller',
    'com.android.permissioncontroller',
    'com.android.packageinstaller',
    'com.google.android.packageinstaller',
  };

  static const List<String> _humanCheckPhrases = [
    'captcha',
    'not a robot',
    'verify you are human',
  ];

  static bool isBlockedPackage(String package) {
    final lower = package.toLowerCase();
    if (lower.isEmpty) return false;
    return _blockedWords.any(lower.contains);
  }

  /// A plain-words reason when the screen needs the user (login, captcha or
  /// a permission dialog), otherwise null.
  static String? needsUserReason(String package, String screenText) {
    if (_dialogPackages.contains(package)) {
      return 'A permission or install dialog is on screen. Please handle it '
          'yourself, then ask me to continue.';
    }
    final lower = screenText.toLowerCase();
    if (lower.contains('password field')) {
      return 'This looks like a login screen because a password field is '
          'showing. Please sign in yourself, then ask me to continue.';
    }
    for (final phrase in _humanCheckPhrases) {
      if (lower.contains(phrase)) {
        return 'This screen asks for a captcha or human check. Please '
            'complete it yourself, then ask me to continue.';
      }
    }
    return null;
  }

  /// Replaces every screen-read result except the newest with a short note,
  /// so long runs do not pile up tokens.
  static void pruneScreenReads(List<ChatMessage> messages) {
    var newest = -1;
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (m.role == MessageRole.tool && screenTools.contains(m.toolName)) {
        newest = i;
        break;
      }
    }
    if (newest < 0) return;
    for (var i = 0; i < newest; i++) {
      final m = messages[i];
      if (m.role == MessageRole.tool &&
          screenTools.contains(m.toolName) &&
          m.content != prunedNote) {
        messages[i] = m.copyWith(content: prunedNote);
      }
    }
  }

  /// True for errors that usually clear by themselves: a busy or overloaded
  /// server, a short rate limit, or a dropped connection.
  static bool isTransientError(String message) {
    final lower = message.toLowerCase();
    const markers = [
      '503',
      '502',
      '504',
      '500',
      '429',
      'unavailable',
      'overloaded',
      'high demand',
      'timeout',
      'timed out',
      'temporarily',
      'connection',
      'socket',
    ];
    return markers.any(lower.contains);
  }

  /// Tools used for phone control. A phone task is sent only these, which
  /// keeps each request small.
  static const Set<String> phoneToolNames = {
    'open_and_read',
    'read_screen',
    'tap_element',
    'type_into_element',
    'scroll_screen',
    'press_system_button',
    'open_app',
    'list_apps',
    'find_contact',
    'open_url',
    'dial_number',
    'compose_sms',
    'share_text',
    'get_volume',
    'set_volume',
    'set_flashlight',
    'set_alarm',
    'set_timer',
    'add_calendar_event',
    'open_settings_page',
    'get_battery_status',
    'get_network_info',
    'get_current_time',
  };

  static final RegExp _phoneTask = RegExp(
    r'\b(whatsapp|telegram|instagram|facebook|tiktok|snapchat|screen|tap|scroll|flashlight|alarm|timer|wi-?fi|bluetooth)\b',
    caseSensitive: false,
  );

  /// True when a message is about using the phone.
  static bool isPhoneTask(String text) {
    final t = text.trim().toLowerCase();
    if (t.isEmpty) return false;
    return RegExp(r'^(open|launch|start) ').hasMatch(t) ||
        _phoneTask.hasMatch(t);
  }

  /// For a phone task, keeps only the phone tools. Otherwise (or if none are
  /// available) returns [tools] unchanged.
  static List<AgentTool> slimTools(
    List<AgentTool> tools,
    List<ChatMessage> history,
  ) {
    String latest = '';
    for (var i = history.length - 1; i >= 0; i--) {
      if (history[i].role == MessageRole.user) {
        latest = history[i].content;
        break;
      }
    }
    if (!isPhoneTask(latest)) return tools;
    final slim = tools.where((t) => phoneToolNames.contains(t.name)).toList();
    return slim.isEmpty ? tools : slim;
  }

  static String shorten(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max)}…';
}

/// Decides when a run should stop: too long, stuck on one screen, too many
/// failures in a row, or a screen that needs the user.
class LoopGuard {
  LoopGuard({
    this.maxDuration = const Duration(minutes: 3),
    this.maxSameScreen = 3,
    this.maxFailuresInRow = 5,
    Duration Function()? elapsed,
  }) : _clock = elapsed;

  final Duration maxDuration;
  final int maxSameScreen;
  final int maxFailuresInRow;

  final Duration Function()? _clock;
  final Stopwatch _watch = Stopwatch()..start();

  String? _lastScreen;
  int _sameScreen = 0;
  int _failures = 0;

  Duration get _now => _clock != null ? _clock() : _watch.elapsed;

  /// Call before each model step.
  String? checkTime() {
    if (_now <= maxDuration) return null;
    return 'this took longer than ${maxDuration.inMinutes} minutes. Ask me to '
        'continue and I will pick up from the current screen.';
  }

  /// Call after every tool result. Returns a stop reason or null.
  String? record(String toolName, String observation, {required bool isError}) {
    final markerAt = observation.indexOf(AgentGuards.needsUserMarker);
    if (markerAt >= 0) {
      final rest = observation
          .substring(markerAt + AgentGuards.needsUserMarker.length)
          .trim();
      final firstLine = rest.split('\n').first.trim();
      return firstLine.isEmpty ? 'this screen needs you.' : firstLine;
    }

    final failed = isError || ClaimGuard.looksLikeFailure(observation);
    if (failed) {
      _failures++;
      if (_failures >= maxFailuresInRow) {
        return 'I failed $maxFailuresInRow actions in a row. Last problem: '
            '${AgentGuards.shorten(observation.trim(), 120)}';
      }
      return null;
    }
    _failures = 0;

    if (AgentGuards.screenTools.contains(toolName)) {
      if (observation == _lastScreen) {
        _sameScreen++;
      } else {
        _lastScreen = observation;
        _sameScreen = 1;
      }
      if (_sameScreen >= maxSameScreen) {
        return 'the screen has not changed after $maxSameScreen reads, so my '
            'actions are not working. Please check your phone, then ask me '
            'to try again.';
      }
    }
    return null;
  }
}
