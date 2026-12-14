import 'package:flutter/services.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';

/// Native Android Device Automation & Hardware System Tools.
class AndroidAutomationTools {
  const AndroidAutomationTools._();

  static List<AgentTool> all() => [
        getBatteryStatus(),
        getNetworkStatus(),
        shareText(),
      ];

  static const MethodChannel _systemChannel =
      MethodChannel('com.pocketstrike.app/system');

  static const String _batteryUnavailable =
      'Battery status unavailable on this device.';
  static const String _networkUnavailable =
      'Network status unavailable on this device.';

  static AgentTool getBatteryStatus() => AgentTool(
        name: 'get_battery_status',
        description: 'Returns real-time mobile battery level percentage and charging state.',
        inputSchema: const {
          'type': 'object',
          'properties': <String, dynamic>{},
        },
        risk: ToolRisk.safe,
        run: (args) async {
          try {
            final data = await _systemChannel
                .invokeMapMethod<String, dynamic>('getBattery');
            final percent = data?['percent'];
            if (percent is! num) return _batteryUnavailable;
            final charging = data?['charging'] == true;
            return 'Battery Status:\n'
                '• Level: ${percent.round()}%\n'
                '• State: ${charging ? "Charging ⚡" : "Discharging 🔋"}';
          } on PlatformException {
            return _batteryUnavailable;
          } on MissingPluginException {
            return _batteryUnavailable;
          }
        },
      );

  static AgentTool getNetworkStatus() => AgentTool(
        name: 'get_network_info',
        description: 'Returns whether the phone is online and how it is connected (Wi-Fi or mobile data).',
        inputSchema: const {
          'type': 'object',
          'properties': <String, dynamic>{},
        },
        risk: ToolRisk.safe,
        run: (args) async {
          try {
            final data = await _systemChannel
                .invokeMapMethod<String, dynamic>('getNetwork');
            if (data == null) return _networkUnavailable;
            if (data['connected'] != true) return 'No network connection.';
            final validated = data['validated'] == true;
            final how = switch (data['type']) {
              'wifi' => 'Wi-Fi',
              'cellular' => 'mobile data',
              'ethernet' => 'ethernet',
              _ => 'another network',
            };
            return validated
                ? 'Connected via $how (internet verified).'
                : 'Connected via $how, but internet access is not verified.';
          } on PlatformException {
            return _networkUnavailable;
          } on MissingPluginException {
            return _networkUnavailable;
          }
        },
      );

  static AgentTool shareText() => AgentTool(
        name: 'share_text',
        description: 'Copies text or exports contents to the system clipboard for sharing with external apps.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'text': {
              'type': 'string',
              'description': 'Text to share.',
            },
          },
          'required': ['text'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final text = args['text'] as String? ?? '';
          if (text.isEmpty) return 'Error: Text cannot be empty.';
          try {
            await Clipboard.setData(ClipboardData(text: text));
            return 'Successfully copied text to system share buffer: "$text"';
          } catch (e) {
            return 'Failed to share text: ${e.toString()}';
          }
        },
      );
}
