import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pocketstrike/features/agent/data/app_name_matcher.dart';
import 'package:pocketstrike/features/agent/domain/agent_tool.dart';

/// Android app launching and contacts lookup through the native system bridge.
class PhoneControlTools {
  const PhoneControlTools._();

  static const MethodChannel _channel =
      MethodChannel('com.pocketstrike.app/system');

  static List<dynamic>? _cachedApps;
  static DateTime? _cachedAppsAt;

  @visibleForTesting
  static void clearAppCacheForTesting() {
    _cachedApps = null;
    _cachedAppsAt = null;
  }

  static Future<List<dynamic>> _installedApps({bool refresh = false}) async {
    final cached = _cachedApps;
    final cachedAt = _cachedAppsAt;
    if (!refresh &&
        cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(minutes: 5)) {
      return cached;
    }
    final apps =
        await _channel.invokeListMethod<dynamic>('listApps') ?? const [];
    _cachedApps = apps;
    _cachedAppsAt = DateTime.now();
    return apps;
  }

  static List<Map<String, String>> _appEntries(List<dynamic> apps) => apps
      .whereType<Map>()
      .map((app) => {
            'label': app['label']?.toString() ?? '',
            'package': app['package']?.toString() ?? '',
          })
      .where((app) => app['label']!.isNotEmpty && app['package']!.isNotEmpty)
      .toList();

  static List<Map<String, String>> _matchingApps(
    List<Map<String, String>> entries,
    String needle,
  ) {
    var matches = entries
        .where((app) => app['label']!.toLowerCase() == needle)
        .toList();
    if (matches.isEmpty) {
      matches = entries
          .where((app) => app['label']!.toLowerCase().startsWith(needle))
          .toList();
    }
    if (matches.isEmpty) {
      matches = entries
          .where((app) => app['label']!.toLowerCase().contains(needle))
          .toList();
    }
    return matches;
  }

  static List<AgentTool> all() => [
        listApps(),
        openApp(),
        findContact(),
      ];

  static AgentTool listApps() => AgentTool(
        name: 'list_apps',
        description: 'Lists installed Android apps that can be launched.',
        inputSchema: const {
          'type': 'object',
          'properties': <String, dynamic>{},
        },
        risk: ToolRisk.safe,
        run: (args) async {
          try {
            final apps = await _installedApps();
            if (apps.isEmpty) return 'No launchable apps were found.';
            final labels = apps
                .whereType<Map>()
                .map((app) => app['label']?.toString() ?? '')
                .where((label) => label.isNotEmpty)
                .take(150)
                .toList();
            if (labels.isEmpty) return 'No launchable apps were found.';
            return 'Installed apps (up to 150):\n${labels.join('\n')}';
          } on PlatformException catch (e) {
            return 'Unable to list installed apps: ${e.message ?? e.code}';
          } catch (e) {
            return 'Unable to list installed apps: $e';
          }
        },
      );

  static AgentTool openApp() => AgentTool(
        name: 'open_app',
        description: 'Opens an installed Android app by its displayed name.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Displayed app name to open.',
            },
          },
          'required': ['name'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final requestedName = args['name']?.toString().trim() ?? '';
          if (requestedName.isEmpty) return 'Please provide an app name.';
          try {
            var entries = _appEntries(await _installedApps());
            final match = AppNameMatcher.resolve(
              requestedName,
              [
                for (final entry in entries)
                  AppEntry(entry['label']!, entry['package']!),
              ],
            );
            if (match.kind == AppMatchKind.none) {
              return 'No installed app named "$requestedName" was found.';
            }
            if (match.kind == AppMatchKind.ambiguous) {
              final candidates =
                  match.matches.take(5).map((app) => app.label).join(', ');
              return 'More than one app matches "$requestedName": $candidates. '
                  'Please specify the exact app name.';
            }
            final app = {
              'label': match.matches.first.label,
              'package': match.matches.first.package,
            };
            await _channel.invokeMethod<bool>(
              'openApp',
              {'package': app['package']},
            );
            return 'Opened ${app['label']}.';
          } on PlatformException catch (e) {
            if (e.code == 'NOT_FOUND') {
              return 'The selected app is no longer available to open.';
            }
            return 'Unable to open app: ${e.message ?? e.code}';
          } catch (e) {
            return 'Unable to open app: $e';
          }
        },
      );

  static AgentTool findContact() => AgentTool(
        name: 'find_contact',
        description: 'Finds a saved phone contact by name and returns up to five matching numbers.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'query': {
              'type': 'string',
              'description': 'Name or part of a contact name to search for.',
            },
          },
          'required': ['query'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final query = args['query']?.toString().trim() ?? '';
          if (query.isEmpty) return 'Please provide a contact name to search for.';
          try {
            var contacts = await _findContacts(query);
            if (contacts == null) {
              final granted = await _channel.invokeMethod<bool>(
                    'requestContactsPermission',
                  ) ??
                  false;
              if (!granted) return 'Contacts permission was denied.';
              contacts = await _findContacts(query);
              if (contacts == null) {
                return 'Contacts permission is still unavailable.';
              }
            }
            if (contacts.isEmpty) return 'No contacts matched "$query".';
            return contacts.take(5).map((contact) {
              final name = contact['name']?.toString() ?? 'Unknown';
              final number = contact['number']?.toString() ?? '';
              return '$name - $number';
            }).join('\n');
          } on PlatformException catch (e) {
            if (e.code == 'PERMISSION_DENIED') {
              return 'Contacts permission was denied.';
            }
            return 'Unable to search contacts: ${e.message ?? e.code}';
          } catch (e) {
            return 'Unable to search contacts: $e';
          }
        },
      );

  static Future<List<dynamic>?> _findContacts(String query) async {
    try {
      return await _channel.invokeListMethod<dynamic>(
        'findContacts',
        {'query': query},
      );
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED') return null;
      rethrow;
    }
  }
}
