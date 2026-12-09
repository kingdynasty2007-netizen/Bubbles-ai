import 'dart:io';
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
            // Read Android battery level via system shell
            final process = await Process.run('dumpsys', ['battery']);
            if (process.exitCode == 0 && process.stdout.toString().isNotEmpty) {
              final out = process.stdout.toString();
              final levelMatch = RegExp(r'level:\s*(\d+)').firstMatch(out);
              final statusMatch = RegExp(r'status:\s*(\d+)').firstMatch(out);
              final level = levelMatch?.group(1) ?? 'Unknown';
              final isCharging = statusMatch?.group(1) == '2';
              return 'Battery Status:\n'
                  '• Level: $level%\n'
                  '• State: ${isCharging ? "Charging ⚡" : "Discharging 🔋"}';
            }
          } catch (_) {}
          return 'Battery status unavailable on this device.';
        },
      );

  static AgentTool getNetworkStatus() => AgentTool(
        name: 'get_network_info',
        description: 'Returns real-time network connectivity status and local hostname.',
        inputSchema: const {
          'type': 'object',
          'properties': <String, dynamic>{},
        },
        risk: ToolRisk.safe,
        run: (args) async {
          try {
            final interfaces = await NetworkInterface.list();
            final buffer = StringBuffer('Network Connectivity Status:\n');
            for (final interface in interfaces) {
              buffer.writeln('• ${interface.name}:');
              for (final addr in interface.addresses) {
                buffer.writeln('   - ${addr.address} (${addr.type.name})');
              }
            }
            if (interfaces.isEmpty) {
              buffer.writeln('• No network interfaces were reported by the system.');
            }
            return buffer.toString().trim();
          } catch (e) {
            return 'Network status unavailable on this device.';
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
