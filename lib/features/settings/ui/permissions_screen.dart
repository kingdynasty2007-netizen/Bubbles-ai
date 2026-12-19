import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pocketstrike/app/theme/glass_tokens.dart';
import 'package:pocketstrike/core/phone_control_gate.dart';
import 'package:pocketstrike/core/storage/prefs_provider.dart';
import 'package:pocketstrike/shared/widgets/app_icons.dart';

/// Master switch and per-permission status for phone control.
///
/// Permissions are never requested up front: each one is asked for the first
/// time a tool needs it, or from this screen.
class PermissionsScreen extends ConsumerStatefulWidget {
  const PermissionsScreen({super.key});

  @override
  ConsumerState<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionRow {
  const _PermissionRow(this.key, this.title, this.purpose, this.action);

  final String key;
  final String title;
  final String purpose;

  /// 'grant' asks Android directly; 'settings' opens the right settings page.
  final String action;
}

class _PermissionsScreenState extends ConsumerState<PermissionsScreen>
    with WidgetsBindingObserver {
  static const MethodChannel _channel =
      MethodChannel('com.pocketstrike.app/system');

  static const List<_PermissionRow> _rows = [
    _PermissionRow(
      'contacts',
      'Contacts',
      'Lets the agent look up a contact name to get a phone number. '
          'Only the few matching contacts are returned.',
      'grant',
    ),
    _PermissionRow(
      'notifications',
      'Notifications',
      'Lets the app show task and background-service notifications.',
      'settings',
    ),
    _PermissionRow(
      'allFilesAccess',
      'All files access',
      'Needed only for file tools on folders outside the app. Leave off '
          'unless you use them.',
      'settings',
    ),
    _PermissionRow(
      'accessibilityService',
      'Accessibility service',
      'Lets the agent read the screen and tap, type and scroll in other '
          'apps when you ask it to. Password fields are never read. Turn it '
          'on under Accessibility > PocketStrike. If the switch is greyed out '
          '(Android 13 or newer), open App info, tap the menu (three dots) '
          'and choose Allow restricted settings, then try again. Some phones '
          'switch it off to save battery, so also turn on Run in background '
          'below.',
      'accessibility',
    ),
    _PermissionRow(
      'batteryOptimizationExempt',
      'Run in background',
      'Stops Android from stopping long tasks and the Telegram relay.',
      'battery',
    ),
  ];

  Map<String, String> _status = const {};
  bool _loading = true;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final data =
          await _channel.invokeMapMethod<String, String>('permissionStatus');
      if (!mounted) return;
      setState(() {
        _status = data ?? const {};
        _unavailable = data == null;
        _loading = false;
      });
    } on PlatformException {
      if (!mounted) return;
      setState(() {
        _unavailable = true;
        _loading = false;
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _unavailable = true;
        _loading = false;
      });
    }
  }

  Future<void> _act(_PermissionRow row) async {
    try {
      switch (row.action) {
        case 'grant':
          await _channel.invokeMethod<Object?>('requestContactsPermission');
        case 'battery':
          await _channel.invokeMethod<Object?>(
              'openSettingsPage', {'page': 'battery_exempt'});
        case 'accessibility':
          await _channel.invokeMethod<Object?>(
              'openSettingsPage', {'page': 'accessibility'});
        default:
          await _channel.invokeMethod<Object?>('openAppSettings');
      }
    } on PlatformException {
      // The status refresh below still shows the truth.
    } on MissingPluginException {
      // Not running on Android.
    }
    await _refresh();
  }

  String _label(String? value) => switch (value) {
        'granted' => 'Granted',
        'denied' => 'Not granted',
        'not_required' => 'Not needed on this Android version',
        _ => 'Unknown',
      };

  @override
  Widget build(BuildContext context) {
    final tokens = context.glass;
    final prefs = ref.watch(sharedPreferencesProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Permissions & phone control',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.glassColor,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: tokens.glassBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(AppIcons.shieldCheck, color: tokens.accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Allow phone control',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Switch(
                      value: PhoneControlGate.enabled,
                      onChanged: (value) async {
                        await PhoneControlGate.set(prefs, value);
                        if (mounted) setState(() {});
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'When off, the agent cannot open apps, read the battery or '
                  'network, look up contacts, set alarms or timers, change the '
                  'volume or flashlight, or open the dialer, messages, '
                  'calendar, links or settings pages, or read and control the '
                  'screen of other apps.',
                  style: TextStyle(color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'ANDROID PERMISSIONS',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                  color: tokens.textSecondary,
                ),
          ),
          const SizedBox(height: 8),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_unavailable)
            Text(
              'Permission status is unavailable on this device.',
              style: TextStyle(color: tokens.textSecondary),
            )
          else
            for (final row in _rows) _buildRow(context, row),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, _PermissionRow row) {
    final tokens = context.glass;
    final value = _status[row.key];
    final granted = value == 'granted';
    final notNeeded = value == 'not_required';
    final buttonText = switch (row.action) {
      'grant' => 'Grant',
      _ => 'Open settings',
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.glassColor,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row.title,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (granted)
                Icon(AppIcons.checkCircle2, color: tokens.accent, size: 18),
              if (granted) const SizedBox(width: 6),
              Text(
                _label(value),
                style: TextStyle(color: tokens.textSecondary, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(row.purpose, style: TextStyle(color: tokens.textSecondary)),
          if (!granted && !notNeeded)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _act(row),
                child: Text(buttonText),
              ),
            ),
        ],
      ),
    );
  }
}
