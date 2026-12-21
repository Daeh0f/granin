import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'dictation.dart';

final class DictationHotkey with WidgetsBindingObserver {
  DictationHotkey(this._dictation);

  static const _channel = MethodChannel('granin/dictation_hotkey');
  final Dictation _dictation;
  _Gesture? _active;
  bool _disposed = false;

  void attach() {
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler(_handle);
    unawaited(_send('ready'));
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    final active = _active;
    if (active != null) unawaited(_cancel(active));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = _active;
    if (active != null &&
        !active.finishing &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      unawaited(_cancel(active));
    }
  }

  Future<void> _handle(MethodCall call) async {
    if (call.method != 'gesture' || _disposed) return;
    final arguments = call.arguments;
    if (arguments is! Map || arguments['id'] is! int) return;
    final id = arguments['id'] as int;
    final active = _active;
    switch (arguments['phase']) {
      case 'down':
        if (active?.id == id) return;
        if (active != null) {
          await _feedback(id, 'error', code: 'busy');
        } else {
          await _start(id);
        }
      case 'up':
        if (active == null ||
            active.id != id ||
            active.finishing ||
            active.cancelling) {
          return;
        }
        if (active.recording) {
          await _stop(active);
        } else {
          await _cancel(active);
        }
      case 'cancel':
        if (active != null && active.id == id) await _cancel(active);
      case 'timeout':
        if (active == null || active.id != id || !active.finishing) return;
        active.timedOut = true;
        try {
          await _dictation.timeoutHardwareProcessing();
        } catch (error) {
          await _fail(active, error);
        }
    }
  }

  Future<void> _start(int id) async {
    final gesture = _Gesture(id);
    _active = gesture;
    try {
      await _dictation.start();
      if (_active != gesture || gesture.cancelling) return;
      gesture.recording = true;
      await _feedback(id, 'ready');
    } catch (error) {
      await _fail(gesture, error);
    }
  }

  Future<void> _stop(_Gesture gesture) async {
    gesture.finishing = true;
    try {
      final outcome = await _dictation.stopWithOutcome();
      if (_active != gesture || gesture.cancelling) return;
      _active = null;
      await _feedback(gesture.id, outcome.name);
    } catch (error) {
      await _fail(gesture, error);
    }
  }

  Future<void> _cancel(_Gesture gesture) async {
    if (gesture.cancelling) return;
    gesture.cancelling = true;
    try {
      await _dictation.cancel();
    } catch (_) {
      // The gesture remains cancelled even if platform cleanup failed.
    } finally {
      if (_active == gesture) _active = null;
      await _feedback(gesture.id, 'cancelled');
    }
  }

  Future<void> _fail(_Gesture gesture, Object error) async {
    if (_active != gesture || gesture.cancelling) return;
    _active = null;
    final code = switch (error) {
      PlatformException(:final code) => code,
      DictationFailure.cancelled => 'cancelled',
      DictationFailure.emptyTranscript => 'empty_transcript',
      DictationFailure.busy => 'busy',
      _ => 'dictation_failed',
    };
    if (code == 'cancelled' && gesture.timedOut) {
      await _feedback(gesture.id, 'error', code: 'processing_timeout');
    } else if (code == 'cancelled') {
      await _feedback(gesture.id, 'cancelled');
    } else {
      await _feedback(gesture.id, 'error', code: code);
    }
  }

  Future<void> _feedback(int id, String kind, {String? code}) =>
      _send('feedback', {'id': id, 'kind': kind, 'code': ?code});

  Future<void> _send(String method, [Map<String, Object>? arguments]) async {
    if (_disposed) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // The host can run without the hardware entry point.
    } on PlatformException {
      // Feedback delivery does not change the result of dictation.
    }
  }
}

final class _Gesture {
  _Gesture(this.id);

  final int id;
  bool recording = false;
  bool finishing = false;
  bool cancelling = false;
  bool timedOut = false;
}
