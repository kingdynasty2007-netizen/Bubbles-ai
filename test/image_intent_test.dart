import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/local_models/data/local_model_engine.dart';

void main() {
  group('isImageGenerationRequest', () {
    test('recognizes explicit image-generation requests', () {
      const messages = [
        '/image a cat',
        '/img a cat',
        'draw me a dragon',
        'paint me a sunset',
        'please draw me a castle',
        'generate an image of a castle',
        'create a picture of the sea',
        'make an image of a robot',
        'wallpaper of mountains',
        'please create a poster',
      ];

      for (final message in messages) {
        expect(
          isImageGenerationRequest(message),
          isTrue,
          reason: 'Expected "$message" to be recognized as an image request.',
        );
      }
    });

    test('does not hijack ordinary commands or non-image drawing requests', () {
      const messages = [
        'create a folder',
        'generate a report',
        'draw the conclusion',
        'paint the wall',
        'create a task',
        'open whatsapp',
        'what time is it',
        'create a folder called taxes',
        'draw a conclusion from this',
        'image resolution settings',
        'draw the curtains',
        'draw cash from the ATM',
      ];

      for (final message in messages) {
        expect(
          isImageGenerationRequest(message),
          isFalse,
          reason: 'Expected "$message" not to be recognized as an image request.',
        );
      }
    });

    test('recognizes image models regardless of prompt wording', () {
      expect(
        isImageGenerationRequest('create a folder', isImageModel: true),
        isTrue,
      );
    });
  });
}
