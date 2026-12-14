import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/phone_control_gate.dart';
import 'core/storage/prefs_provider.dart';
import 'features/telegram/background_relay_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  PhoneControlGate.load(prefs);

  try {
    await initializeBackgroundRelayService();
  } catch (_) {}

  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const PocketStrikeApp(),
    ),
  );
}
