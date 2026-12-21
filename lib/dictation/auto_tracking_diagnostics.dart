import 'package:flutter/services.dart';

import '../data/models.dart';

final class AutoTrackingDiagnostics {
  const AutoTrackingDiagnostics();

  static const _channel = MethodChannel(
    'dev.granin.app/auto_tracking_diagnostics',
  );

  Future<bool> readEnabled() async => (await _readState()).enabled;

  Future<void> setEnabled(bool enabled) async {
    await _channel.invokeMapMethod<String, Object?>('setEnabled', enabled);
  }

  Future<String?> captureConsent() async {
    try {
      final state = await _readState();
      return state.enabled ? state.generation : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> record({
    required String generation,
    required String transcript,
    required String projectName,
    required TimeOperation operation,
  }) async {
    try {
      await _channel.invokeMethod<void>('record', {
        'generation': generation,
        'reportId': operation.id,
        'transcript': transcript,
        'projectId': operation.projectId,
        'projectName': projectName,
        'minutes': operation.minutes,
        'date': operation.date.toString(),
      });
    } catch (_) {
      // Diagnostic storage is independent of the committed time operation.
    }
  }

  Future<void> clear() async {
    await _channel.invokeMapMethod<String, Object?>('clear');
  }

  Future<({bool enabled, String? generation})> _readState() async {
    final fields = await _channel.invokeMapMethod<String, Object?>('getState');
    return (
      enabled: fields?['enabled'] == true,
      generation: fields?['generation'] as String?,
    );
  }
}
