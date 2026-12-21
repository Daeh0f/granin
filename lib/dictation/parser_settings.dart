import 'package:flutter/services.dart';

final class ParserSettings {
  const ParserSettings({
    required this.baseUrl,
    required this.model,
    this.hasKey = false,
  });

  static const _deepSeekHost = 'api.deepseek.com';
  static final defaults = ParserSettings(
    baseUrl: Uri.https(_deepSeekHost),
    model: 'deepseek-flash',
  );

  final Uri baseUrl;
  final String model;
  final bool hasKey;

  bool get requiresKey =>
      hasKey ||
      baseUrl.host == _deepSeekHost ||
      baseUrl.host == '$_deepSeekHost.';
}

final class ParserConnection {
  const ParserConnection(this.settings, {this.key});

  final ParserSettings settings;
  final String? key;
}

Uri parserBaseUrl(String input) {
  final url = Uri.tryParse(input.trim());
  if (url == null ||
      (url.scheme != 'https' && url.scheme != 'http') ||
      url.host.isEmpty ||
      url.authority.contains('@') ||
      url.hasQuery ||
      url.hasFragment) {
    throw const FormatException('invalid_parser_url');
  }
  return url.replace(path: url.path.replaceFirst(RegExp(r'/+$'), ''));
}

final class PlatformParserSettings {
  const PlatformParserSettings();

  static const _channel = MethodChannel('granin/parser_settings');

  Future<ParserSettings> read() async {
    final fields = await _channel.invokeMapMethod<String, Object?>('read');
    return fields == null ? ParserSettings.defaults : _decode(fields);
  }

  Future<ParserConnection> readForRequest() async {
    final fields = await _channel.invokeMapMethod<String, Object?>(
      'readForRequest',
    );
    if (fields == null) return ParserConnection(ParserSettings.defaults);
    return ParserConnection(_decode(fields), key: fields['key'] as String?);
  }

  /// Omit the key to keep it for the same base URL. Pass an empty key to clear it.
  Future<void> save(String baseUrl, String model, {String? key}) async {
    final url = parserBaseUrl(baseUrl);
    final name = model.trim();
    final secret = key?.trim();
    if (name.isEmpty ||
        (secret != null && secret.isNotEmpty && url.scheme != 'https')) {
      throw const FormatException('invalid_parser_settings');
    }
    await _channel.invokeMethod<void>('save', {
      'baseUrl': url.toString(),
      'model': name,
      'key': secret,
    });
  }

  Future<void> clear() => _channel.invokeMethod<void>('clear');

  static ParserSettings _decode(Map<String, Object?> fields) => ParserSettings(
    baseUrl: parserBaseUrl(fields['baseUrl']! as String),
    model: fields['model']! as String,
    hasKey: fields['hasKey']! as bool,
  );
}
