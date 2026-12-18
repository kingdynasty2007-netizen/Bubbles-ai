/// Forgiving app-name matching for "open `<app>`".
///
/// Handles punctuation, spacing, case, common spellings and voice-to-text
/// slips ("what's app", "WHATS APP", "watsapp", "whats up") and short
/// nicknames ("yt", "insta"). Pure Dart so it is fast and testable.
library;

/// An installed, launchable app.
class AppEntry {
  const AppEntry(this.label, this.package);

  final String label;
  final String package;
}

enum AppMatchKind { single, ambiguous, none }

class AppMatchResult {
  const AppMatchResult(this.kind, this.matches, {this.fuzzy = false});

  final AppMatchKind kind;

  /// One app for [AppMatchKind.single]; the tied candidates for
  /// [AppMatchKind.ambiguous]; empty for [AppMatchKind.none].
  final List<AppEntry> matches;

  /// True when the match relied on spelling tolerance or a nickname rather
  /// than the name as typed.
  final bool fuzzy;
}

class AppNameMatcher {
  const AppNameMatcher._();

  /// Nicknames and common mis-hearings, keyed by compact form (no spaces).
  /// Values are compact forms of the real app name.
  static const Map<String, String> aliases = {
    'wa': 'whatsapp',
    'whatsup': 'whatsapp',
    'whatsap': 'whatsapp',
    'whatsapp': 'whatsapp',
    'watsapp': 'whatsapp',
    'wassap': 'whatsapp',
    'yt': 'youtube',
    'utube': 'youtube',
    'insta': 'instagram',
    'ig': 'instagram',
    'fb': 'facebook',
    'tik': 'tiktok',
    'maps': 'maps',
    'gmaps': 'maps',
    'gallery': 'gallery',
    'pics': 'photos',
    'pictures': 'photos',
    'photos': 'photos',
    'calc': 'calculator',
    'playstore': 'playstore',
    'appstore': 'playstore',
    'sms': 'messages',
    'texts': 'messages',
    'dialer': 'phone',
    'mail': 'gmail',
    'email': 'gmail',
  };

  static const Set<String> _genericWords = {
    'app',
    'apps',
    'application',
    'applications',
    'it',
    'this',
    'that',
  };

  /// Lower-cases, removes punctuation and accents, and collapses spaces.
  static String normalize(String input) {
    var s = input.toLowerCase();
    const accents = {
      'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a',
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
      'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
      'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
      'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
      'ç': 'c', 'ñ': 'n',
    };
    accents.forEach((from, to) => s = s.replaceAll(from, to));
    s = s.replaceAll('&', ' and ');
    s = s.replaceAll(RegExp(r"['\u2018\u2019`']"), '');
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _compact(String input) => normalize(input).replaceAll(' ', '');

  static int _distance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0);
      current[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        final insert = current[j - 1] + 1;
        final delete = previous[j] + 1;
        final replace = previous[j - 1] + cost;
        var best = insert < delete ? insert : delete;
        if (replace < best) best = replace;
        current[j] = best;
      }
      previous = current;
    }
    return previous[b.length];
  }

  static double _score(String queryCompact, List<String> queryWords,
      String label) {
    final lc = _compact(label);
    final words = normalize(label).split(' ');
    if (lc.isEmpty) return 0;
    if (lc == queryCompact) return 1.0;
    if (queryCompact.length >= 2 && lc.startsWith(queryCompact)) return 0.9;
    if (words.contains(queryCompact)) return 0.85;
    if (queryWords.length > 1 && queryWords.every(words.contains)) return 0.85;
    if (queryCompact.length >= 3 && lc.contains(queryCompact)) return 0.8;
    if (lc.length >= 5 && queryCompact.contains(lc)) return 0.7;
    if (queryCompact.length >= 4 &&
        (lc.length - queryCompact.length).abs() <= 2) {
      final maxDistance = queryCompact.length <= 4 ? 1 : 2;
      final d = _distance(lc, queryCompact);
      if (d <= maxDistance) return 0.78 - 0.08 * d;
    }
    return 0;
  }

  /// Finds the app the user meant. [learned] holds nicknames the user taught
  /// the app earlier (compact form -> compact form of the real name).
  static AppMatchResult resolve(
    String query,
    List<AppEntry> apps, {
    Map<String, String> learned = const {},
  }) {
    final normalized = normalize(query);
    if (normalized.isEmpty || _genericWords.contains(normalized)) {
      return const AppMatchResult(AppMatchKind.none, []);
    }
    var queryCompact = normalized.replaceAll(' ', '');
    final alias = learned[queryCompact] ?? aliases[queryCompact];
    final usedAlias = alias != null && alias != queryCompact;
    if (alias != null) queryCompact = alias;
    final queryWords = normalized.split(' ');

    final seen = <String>{};
    final unique = [
      for (final app in apps)
        if (app.label.trim().isNotEmpty && seen.add(app.package)) app,
    ];

    var best = 0.0;
    final scored = <AppEntry, double>{};
    for (final app in unique) {
      final score = _score(queryCompact, queryWords, app.label);
      if (score > 0) {
        scored[app] = score;
        if (score > best) best = score;
      }
    }
    if (best < 0.6) return const AppMatchResult(AppMatchKind.none, []);

    final top = [
      for (final entry in scored.entries)
        if (entry.value >= best - 0.0001) entry.key,
    ];
    final fuzzy = usedAlias || best < 0.8;
    if (top.length == 1) {
      return AppMatchResult(AppMatchKind.single, top, fuzzy: fuzzy);
    }
    return AppMatchResult(AppMatchKind.ambiguous, top, fuzzy: fuzzy);
  }
}
