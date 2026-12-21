import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import '../data/granin_store.dart';
import '../dictation/dictation.dart';
import '../dictation/text_parser.dart';
import '../dictation/voice_capture.dart';

Future<void> main() async {
  if (!kDebugMode) return;
  WidgetsFlutterBinding.ensureInitialized();
  // Hold the secure flag for the life of this technical entry point.
  await const AndroidVoiceCapture().protectScreen();
  final store = await GraninStore.open(databasePath: inMemoryDatabasePath);
  await store.saveProject(id: 'probe', name: 'Пробная амбиция', create: true);
  runApp(
    MaterialApp(
      home: _Probe(
        dictation: Dictation(
          store: store,
          capture: const AndroidVoiceCapture(),
          loadParser: () async => throw ParseFailure.localOnly,
        ),
      ),
    ),
  );
}

enum _ProbeState { idle, starting, recording, transcribing, cancelling }

class _Probe extends StatefulWidget {
  const _Probe({required this.dictation});

  final Dictation dictation;

  @override
  State<_Probe> createState() => _ProbeView();
}

class _ProbeView extends State<_Probe> {
  _ProbeState _state = _ProbeState.idle;
  String? _transcript;
  String? _error;
  int _operation = 0;

  Future<void> _run(
    _ProbeState pending,
    _ProbeState done,
    Future<void> Function(int) action,
  ) async {
    final operation = ++_operation;
    setState(() {
      _state = pending;
      _transcript = null;
      _error = null;
    });
    try {
      await action(operation);
      if (mounted && operation == _operation) setState(() => _state = done);
    } catch (error) {
      if (!mounted || operation != _operation) return;
      setState(() {
        _state = _ProbeState.idle;
        _error = switch (error) {
          PlatformException(code: 'model_setup') => null,
          PlatformException(code: final code)
              when _nativeCodes.contains(code) =>
            code,
          DictationFailure() => error.name,
          _ => 'operation_failed',
        };
      });
    }
  }

  Future<void> _start() => _run(
    _ProbeState.starting,
    _ProbeState.recording,
    (_) => widget.dictation.start(),
  );

  Future<void> _stop() =>
      _run(_ProbeState.transcribing, _ProbeState.idle, (operation) async {
        final transcript = await widget.dictation.stop();
        if (mounted && operation == _operation) _transcript = transcript;
      });

  Future<void> _cancel() => _run(
    _ProbeState.cancelling,
    _ProbeState.idle,
    (_) => widget.dictation.cancel(),
  );

  static const _nativeCodes = {
    'permission_denied',
    'model_missing',
    'busy',
    'not_recording',
    'recording_failed',
    'recording_too_long',
    'recognition_failed',
    'empty_transcript',
    'cancelled',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Проверка диктовки')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: _state == _ProbeState.idle ? _start : null,
              child: const Text('Start'),
            ),
            FilledButton(
              onPressed: _state == _ProbeState.recording ? _stop : null,
              child: const Text('Stop'),
            ),
            OutlinedButton(
              onPressed: switch (_state) {
                _ProbeState.idle || _ProbeState.cancelling => null,
                _ => _cancel,
              },
              child: const Text('Cancel'),
            ),
          ],
        ),
        Text(switch (_state) {
          _ProbeState.idle => 'Микрофон выключен',
          _ProbeState.starting => 'Подготовка записи',
          _ProbeState.recording => 'Микрофон включён',
          _ProbeState.transcribing => 'Распознавание',
          _ProbeState.cancelling => 'Отмена',
        }),
        if (_error case final code?) Text(code),
        if (_transcript case final transcript?) Text(transcript),
      ],
    ),
  );

  @override
  void dispose() {
    unawaited(
      widget.dictation.cancel().whenComplete(widget.dictation.store.close),
    );
    super.dispose();
  }
}
