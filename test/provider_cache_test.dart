import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pocketstrike/core/db/app_database.dart';
import 'package:pocketstrike/core/models/chat_models.dart';
import 'package:pocketstrike/core/storage/secure_keys.dart';
import 'package:pocketstrike/features/providers/application/providers_controller.dart';
import 'package:pocketstrike/features/providers/domain/provider_types.dart';

class _FakeSecureKeyStore extends SecureKeyStore {
  @override
  Future<void> deleteProviderKey(String configId) async {}
}

void main() {
  test('active provider cache refreshes after deleting the default', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        secureKeyStoreProvider.overrideWith((ref) => _FakeSecureKeyStore()),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final actions = container.read(providerActionsProvider);

    Future<String> saveProvider(String model) => actions.saveProvider(
          type: ProviderType.mock,
          name: 'Test provider',
          baseUrl: '',
          defaultModel: model,
          params: const GenerationParams(),
          makeDefault: true,
        );

    await saveProvider('model-a');
    final first = await container.read(activeProviderConfigProvider.future);
    expect(first?.defaultModel, 'model-a');

    await actions.deleteProvider(first!.id);
    await saveProvider('model-b');

    final second = await container.read(activeProviderConfigProvider.future);
    expect(second?.defaultModel, 'model-b');
  });
}
