import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:granin/dictation/parser_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Platform parser settings', () {
    const channel = MethodChannel('granin/parser_settings');
    const platform = PlatformParserSettings();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('defaults to DeepSeek Flash without a stored key', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);

      final settings = await platform.read();
      expect(settings.baseUrl.toString(), 'https://api.deepseek.com');
      expect(settings.model, 'deepseek-flash');
      expect(settings.hasKey, isFalse);
      final connection = await platform.readForRequest();
      expect(connection.settings, same(settings));
      expect(connection.key, isNull);
    });

    test('reads saved custom URL, model and credentials', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'baseUrl': 'https://custom.test/compat/v1',
          'model': 'custom-model',
          'hasKey': true,
          if (call.method == 'readForRequest') 'key': 'test-key',
        },
      );

      final settings = await platform.read();
      expect(settings.baseUrl.toString(), 'https://custom.test/compat/v1');
      expect(settings.model, 'custom-model');
      expect(settings.hasKey, isTrue);
      final connection = await platform.readForRequest();
      expect(connection.settings.baseUrl, settings.baseUrl);
      expect(connection.settings.model, settings.model);
      expect(connection.key, 'test-key');
    });
  });
}
