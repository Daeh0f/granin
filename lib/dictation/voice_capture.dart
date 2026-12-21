import 'package:flutter/services.dart';

abstract interface class VoiceCapture {
  Future<void> start();
  Future<String> stop();
  Future<void> cancel();
}

final class AndroidVoiceCapture implements VoiceCapture {
  const AndroidVoiceCapture();

  static const _channel = MethodChannel('granin/dictation');

  Future<void> protectScreen() =>
      _channel.invokeMethod<void>('setSecure', true);

  @override
  Future<void> start() => _channel.invokeMethod<void>('start');

  @override
  Future<String> stop() async =>
      await _channel.invokeMethod<String>('stop') ?? '';

  @override
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}
