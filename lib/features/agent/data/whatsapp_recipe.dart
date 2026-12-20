/// Sends a WhatsApp message with no model: find the contact, open the chat
/// with the message pre-filled, check the screen, ask the user, press Send,
/// then check the chat again.
///
/// Every step is a plain tool call, so the result is only as strong as what
/// the screen shows. If something cannot be confirmed, the result says so and
/// hands the last step back to the user instead of claiming success.
class WhatsAppContact {
  const WhatsAppContact(this.name, this.number);

  final String name;
  final String number;
}

class WhatsAppRecipe {
  const WhatsAppRecipe._();

  /// Added to numbers saved in local format (starting with 0).
  static const String defaultCountryCode = '234';

  // ---- Pure helpers (tested directly) -----------------------------------

  /// Parses the lines "Name - number" that find_contact returns.
  static List<WhatsAppContact> parseContacts(String output) {
    final contacts = <WhatsAppContact>[];
    for (final line in output.split('\n')) {
      final at = line.lastIndexOf(' - ');
      if (at <= 0) continue;
      final name = line.substring(0, at).trim();
      final number = line.substring(at + 3).trim();
      if (name.isEmpty || number.isEmpty) continue;
      contacts.add(WhatsAppContact(name, number));
    }
    return contacts;
  }

  /// Digits only, with a country code, or null if it cannot be a phone
  /// number.
  static String? normalizeNumber(String raw) {
    var s = raw.trim();
    final plus = s.startsWith('+');
    s = s.replaceAll(RegExp(r'[^0-9]'), '');
    if (s.length < 7) return null;
    String out;
    if (plus) {
      out = s;
    } else if (s.startsWith('00')) {
      out = s.substring(2);
    } else if (s.startsWith('0')) {
      out = defaultCountryCode + s.substring(1);
    } else if (s.length <= 10) {
      out = defaultCountryCode + s;
    } else {
      out = s;
    }
    if (out.length < 8 || out.length > 15) return null;
    return out;
  }

  static String buildLink(String number, String message) =>
      'https://wa.me/$number?text=${Uri.encodeComponent(message)}';

  /// The text of [message] as it appears in a screen read: whitespace
  /// collapsed, quotes turned to apostrophes, cut to 30 characters.
  static String needle(String message) {
    final s = message
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll('"', "'")
        .trim()
        .toLowerCase();
    return s.length <= 30 ? s : s.substring(0, 30);
  }

  /// Element number of the Send button, or null.
  static int? findSendElement(String screen) {
    final m = RegExp(
      r'^\[(\d+)\] \w+ "send"',
      multiLine: true,
      caseSensitive: false,
    ).firstMatch(screen);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// True if an input element on the screen contains the message.
  static bool inputHasMessage(String screen, String message) {
    final n = needle(message);
    return screen
        .split('\n')
        .any(
          (line) =>
              RegExp(r'^\[\d+\] input ').hasMatch(line) &&
              line.toLowerCase().contains(n),
        );
  }

  /// True if a text element (a chat bubble, not the input box) contains the
  /// message.
  static bool bubbleHasMessage(String screen, String message) {
    final n = needle(message);
    return screen
        .split('\n')
        .any(
          (line) =>
              RegExp(r'^\[\d+\] text ').hasMatch(line) &&
              line.toLowerCase().contains(n),
        );
  }

  static bool saysNotOnWhatsApp(String screen) {
    final lower = screen.toLowerCase();
    return lower.contains('not on whatsapp') ||
        lower.contains("isn't on whatsapp") ||
        lower.contains('url is invalid');
  }

  static String _last4(String number) =>
      number.length <= 4 ? number : number.substring(number.length - 4);

  // ---- The recipe -------------------------------------------------------

  /// [call] runs a tool by name and returns its text. [confirmSend] shows the
  /// user a confirmation card and returns true if they allowed it.
  static Future<String> run({
    required String contactName,
    required String message,
    required Future<String> Function(String tool, Map<String, dynamic> args)
    call,
    required Future<bool> Function(String intent) confirmSend,
    Duration pollEvery = const Duration(seconds: 1),
    int pollAttempts = 8,
  }) async {
    // 1. Find the contact.
    final found = await call('find_contact', {'query': contactName});
    var contacts = parseContacts(found);
    if (contacts.isEmpty) {
      final reason = found.startsWith('No contacts')
          ? 'no saved contact matches "$contactName"'
          : found;
      return 'Could not send the message: $reason.';
    }
    final exact = contacts
        .where((c) => c.name.toLowerCase() == contactName.toLowerCase())
        .toList();
    if (exact.isNotEmpty) contacts = exact;

    final byNumber = <String, WhatsAppContact>{};
    for (final c in contacts) {
      final n = normalizeNumber(c.number);
      if (n != null) byNumber.putIfAbsent(n, () => c);
    }
    if (byNumber.isEmpty) {
      return 'Could not send the message: the saved number for '
          '"$contactName" does not look like a phone number.';
    }
    if (byNumber.length > 1) {
      final options = byNumber.entries
          .map((e) => '${e.value.name} (ends ${_last4(e.key)})')
          .join(', ');
      return 'I found more than one match for "$contactName": $options. '
          'Say the full name, for example: send ${byNumber.values.first.name} '
          'on WhatsApp: $message';
    }
    final number = byNumber.keys.first;
    final contact = byNumber.values.first;

    // 2. Open the chat with the message typed in.
    final opened = await call('open_url', {'url': buildLink(number, message)});
    if (!opened.startsWith('Opened ')) {
      return 'Could not open WhatsApp: $opened';
    }

    // 3. Wait for the chat to come to the front and read it.
    var screen = '';
    for (var i = 0; i < pollAttempts; i++) {
      await Future<void>.delayed(pollEvery);
      screen = await call('read_screen', {});
      if (screen.startsWith('Screen of com.whatsapp')) break;
      if (screen.startsWith('Could not read the screen')) {
        return 'WhatsApp is opening your message to ${contact.name}, but I '
            'cannot press Send for you: ${screen.substring(0, screen.length > 160 ? 160 : screen.length)} '
            'Press Send yourself.';
      }
    }
    if (!screen.startsWith('Screen of com.whatsapp')) {
      return 'Could not see the WhatsApp chat after opening it. Check WhatsApp '
          'and press Send yourself if your message is there.';
    }
    if (saysNotOnWhatsApp(screen)) {
      return 'Could not send the message: WhatsApp says ${contact.name}\'s '
          'number is not on WhatsApp.';
    }
    if (screen.contains('NEEDS_USER:')) {
      final reason = screen.split('NEEDS_USER:').last.trim().split('\n').first;
      return 'WhatsApp needs you first: $reason';
    }

    // 4. Check the message is typed and find Send.
    if (!inputHasMessage(screen, message)) {
      return 'WhatsApp opened a chat, but I could not see your message typed '
          'in the box, so I did not press Send. Check the chat and send it '
          'yourself.';
    }
    final send = findSendElement(screen);
    if (send == null) {
      return 'Your message to ${contact.name} is typed in WhatsApp, but I '
          'could not find the Send button. Press Send yourself.';
    }

    // 5. Ask the user.
    final intent =
        'Send "$message" to ${contact.name} '
        '(number ending ${_last4(number)}) on WhatsApp';
    final allowed = await confirmSend(intent);
    if (!allowed) {
      return 'Cancelled. Your message is still typed in WhatsApp and I did '
          'not send it.';
    }

    // 6. Press Send, then check the chat.
    final tapped = await call('tap_element', {
      'element': send,
      'intent': intent,
    });
    if (tapped.startsWith('Could not')) {
      return 'Could not press Send: $tapped';
    }
    final after = await call('read_screen', {});
    if (bubbleHasMessage(after, message) && !inputHasMessage(after, message)) {
      return 'Sent "$message" to ${contact.name} on WhatsApp. I can see it in '
          'the chat.';
    }
    return 'I pressed Send, but I could not see your message in the chat, so '
        'I cannot confirm it was sent. Please check WhatsApp.';
  }
}
