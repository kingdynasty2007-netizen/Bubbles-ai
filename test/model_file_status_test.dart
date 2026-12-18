import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/local_models/data/local_model_info.dart';

void main() {
  late Directory directory;

  LocalModelInfo model(String path, int size) => LocalModelInfo(
        id: 'test-model',
        name: 'test.gguf',
        filePath: path,
        fileSizeBytes: size,
        type: LocalModelType.chatGguf,
        quantization: 'Q4_K_M',
        importedAt: DateTime(2026),
      );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('model-status-');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('reports missing model file', () {
    expect(model('${directory.path}/missing.gguf', 100).fileStatus,
        ModelFileStatus.missing);
  });

  test('reports truncated model file as incomplete', () async {
    final file = File('${directory.path}/truncated.gguf');
    await file.writeAsBytes([0x47, 0x47, 0x55, 0x46, 1, 2, 3, 4, 5]);
    expect(model(file.path, 100).fileStatus, ModelFileStatus.incomplete);
  });

  test('accepts a complete GGUF file', () async {
    final file = File('${directory.path}/ready.gguf');
    await file.writeAsBytes([
      0x47, 0x47, 0x55, 0x46,
      ...List<int>.filled(96, 0),
    ]);
    expect(model(file.path, 100).fileStatus, ModelFileStatus.ready);
    expect(model(file.path, 100).isDownloaded, isTrue);
  });

  test('rejects same-size file without GGUF header', () async {
    final file = File('${directory.path}/wrong.gguf');
    await file.writeAsBytes([
      0x41, 0x42, 0x43, 0x44,
      ...List<int>.filled(96, 0),
    ]);
    expect(model(file.path, 100).fileStatus, ModelFileStatus.notGguf);
  });
}
