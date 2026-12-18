import 'package:shared_preferences/shared_preferences.dart';

import '../features/agent/domain/agent_tool.dart';

/// Master switch for every phone-control tool.
///
/// When [enabled] is false the wrapped tools return a fixed message and never
/// touch native code. The switch is persisted and shown in
/// Settings > Permissions & phone control.
class PhoneControlGate {
  const PhoneControlGate._();

  static const String prefsKey = 'phone_control_enabled';
  static const String disabledMessage =
      'Phone control is turned off in Settings > Permissions & phone control.';

  /// Defaults to on so existing behaviour does not change.
  static bool enabled = true;

  /// Reads the stored value. Call once at startup.
  static void load(SharedPreferences prefs) {
    enabled = prefs.getBool(prefsKey) ?? true;
  }

  /// Updates and persists the switch.
  static Future<void> set(SharedPreferences prefs, bool value) async {
    enabled = value;
    await prefs.setBool(prefsKey, value);
  }

  /// Returns copies of [tools] that check the switch before running.
  static List<AgentTool> wrap(List<AgentTool> tools) => [
        for (final tool in tools)
          AgentTool(
            name: tool.name,
            description: tool.description,
            inputSchema: tool.inputSchema,
            risk: tool.risk,
            mcpServerId: tool.mcpServerId,
            run: (args) async {
              if (!enabled) return disabledMessage;
              return tool.run(args);
            },
          ),
      ];
}
