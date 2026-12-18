import 'package:flutter_test/flutter_test.dart';
import 'package:pocketstrike/features/local_models/data/local_model_engine.dart';

void main() {
  test('local provider does not advertise tool support', () {
    expect(LocalAIProvider().supportsTools, isFalse);
  });
}
