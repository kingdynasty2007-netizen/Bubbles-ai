/// Keeps the app honest about what actually happened.
///
/// Models (especially small local ones) often say "Done!" or "I've opened
/// WhatsApp" when nothing ran. The app, not the model, decides what happened:
/// only tool results count.
library;

/// The outcome of one tool call.
class ToolOutcome {
  const ToolOutcome(this.tool, {required this.ok});

  /// Builds an outcome from a tool's returned text. Tools return plain
  /// strings, so a result that reports a problem counts as a failure even
  /// when no exception was thrown.
  factory ToolOutcome.fromResult(
    String tool,
    String result, {
    bool isError = false,
  }) =>
      ToolOutcome(tool, ok: !isError && !ClaimGuard.looksLikeFailure(result));

  final String tool;
  final bool ok;
}

class ClaimGuard {
  const ClaimGuard._();

  static const String noActionNote =
      '⚠️ Nothing was actually done: no action ran successfully.';

  /// Phrases a tool uses when it did NOT do what was asked.
  static const List<String> _failurePrefixes = [
    'error',
    'could not',
    'unable to',
    'failed',
    'no installed app',
    'more than one app',
    'contacts permission not granted',
    'phone control is turned off',
    'please provide',
    'no contacts',
    'not found',
  ];

  static const List<String> _failureContains = [
    'unavailable on this device',
    'permission was denied',
    'is not allowed',
    'does not look like',
  ];

  static bool looksLikeFailure(String result) {
    final r = result.trim().toLowerCase();
    if (r.isEmpty) return true;
    for (final prefix in _failurePrefixes) {
      if (r.startsWith(prefix)) return true;
    }
    for (final part in _failureContains) {
      if (r.contains(part)) return true;
    }
    return false;
  }

  static const String _doneVerbs =
      'opened|sent|set|turned|switched|called|dialed|dialled|texted|launched|'
      'enabled|disabled|muted|unmuted|deleted|removed|installed|downloaded|'
      'scheduled|booked';

  static final RegExp _claim = RegExp(
    '^\\s*(all done|done|completed|task completed|finished)\\b|'
    '\\bi(\\'ve| have)\\s+(just\\s+|now\\s+)?($_doneVerbs)\\b(?! up)|'
    '\\bi\\s+($_doneVerbs)\\b(?! up)|'
    '\\b(has|have|was|were) been ($_doneVerbs)\\b(?! up)|'
    '\\btask completed\\b|✅',
    caseSensitive: false,
  );

  /// True when [text] says (or implies) that an action was carried out.
  static bool claimsCompletion(String text) => _claim.hasMatch(text);

  /// Appends a warning to [text] when it claims more than the tools did.
  static String guard(String text, List<ToolOutcome> outcomes) {
    if (!claimsCompletion(text)) return text;
    final succeeded = outcomes.where((o) => o.ok).length;
    final failed = outcomes.length - succeeded;
    if (succeeded == 0) {
      final detail = failed > 0
          ? '⚠️ Nothing was actually done: $failed action'
              '${failed == 1 ? '' : 's'} failed.'
          : noActionNote;
      return '$text\n\n$detail';
    }
    if (failed > 0) {
      return '$text\n\n⚠️ $failed of ${outcomes.length} actions failed. '
          'Check the steps above.';
    }
    return text;
  }

  /// What to show when the model produced no text of its own.
  static String summary(List<ToolOutcome> outcomes) {
    if (outcomes.isEmpty) return "I didn't take any action.";
    final ok = outcomes.where((o) => o.ok).toList();
    final failed = outcomes.length - ok.length;
    if (failed == 0) {
      final names = ok.map((o) => o.tool).toSet().join(', ');
      return '✅ Ran ${ok.length} action${ok.length == 1 ? '' : 's'} '
          'successfully ($names).';
    }
    if (ok.isEmpty) {
      return '⚠️ Nothing was done: all $failed '
          'action${failed == 1 ? '' : 's'} failed.';
    }
    return '⚠️ ${ok.length} of ${outcomes.length} actions succeeded; '
        '$failed failed.';
  }
}
