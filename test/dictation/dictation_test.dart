import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/dictation/auto_tracking_diagnostics.dart';
import 'package:granin/dictation/dictation.dart';
import 'package:granin/dictation/dictation_hotkey.dart';
import 'package:granin/dictation/text_parser.dart';
import 'package:granin/dictation/voice_capture.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _transcript = 'transcript-only-memory-63a2542e';
const _decision = TextDecision(
  matched: true,
  projectId: 'p',
  minutes: 12,
  date: 'yesterday',
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.granin.app/auto_tracking_diagnostics');
  setUpAll(sqfliteFfiInit);
  late Directory directory;
  late String path;
  late DateTime clock;
  late GraninStore store;
  late _Capture capture;
  late Dictation dictation;
  late _Parser parser;
  late _Diagnostics diagnostics;

  Future<GraninStore> open() => GraninStore.open(
    factory: databaseFactoryFfi,
    databasePath: path,
    clock: () => clock,
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('granin-dictation-test');
    path = '${directory.path}/data.sqlite';
    clock = DateTime(2026, 12, 18, 23, 55);
    store = await open();
    await store.saveProject(
      id: 'p',
      name: 'Амбиция',
      description: 'Контекст',
      create: true,
    );
    await store.saveProject(id: 'archived', name: 'Архив', create: true);
    await store.archiveProject('archived');
    capture = _Capture();
    parser = _Parser();
    diagnostics = _Diagnostics(store);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      diagnostics.handle,
    );
    dictation = Dictation(
      store: store,
      capture: capture,
      loadParser: () async => parser,
      clock: () => clock,
      diagnostics: const AutoTrackingDiagnostics(),
    );
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await store.close();
    await directory.delete(recursive: true);
  });

  test(
    'queues only in memory, then accounts once for yesterday at capture time',
    () async {
      await dictation.start();
      clock = clock.add(const Duration(minutes: 10));
      final stopping = dictation.stop();
      final (transcript, candidates) = await parser.nextRequest();
      expect(transcript, _transcript);
      expect(candidates.map((project) => project.id), ['p']);
      expect(candidates.single.description, 'Контекст');
      final report = (await store.inbox()).single;
      expect(report.localDate, WorkDate(2026, 12, 18));
      expect(
        report.timeZoneOffset,
        DateTime(2026, 12, 18, 23, 55).timeZoneOffset,
      );
      expect(await store.history('p'), isEmpty);
      await _assertNoTextOnDisk(store, directory);

      parser.answer(_decision);
      expect(await stopping, _transcript);
      expect(await store.inbox(), isEmpty);
      await dictation.retry(report.id, generation: store.generation);
      expect(diagnostics.records, isEmpty);
      expect(await store.dayTotal('p', WorkDate(2026, 12, 17)), 12);
      final raw = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      try {
        final rows = await raw.query('time_operations');
        expect(rows.single['id'], report.id);
        expect(rows.single['source'], 'dictation');
        expect(await raw.query('inbox'), isEmpty);
      } finally {
        await raw.close();
      }
      await _assertNoTextOnDisk(store, directory);
    },
  );

  test('diagnostics records the committed decision only once', () async {
    await dictation.setDiagnosticsEnabled(true);
    expect(await dictation.readDiagnosticsEnabled(), isTrue);
    await dictation.start();
    final stopping = dictation.stop();
    await parser.nextRequest();
    final report = (await store.inbox()).single;
    expect(diagnostics.records, isEmpty);
    parser.answer(_decision);
    await stopping;
    await store.saveProject(id: 'p', name: 'Переименованный', create: false);
    await dictation.retry(report.id, generation: store.generation);

    expect(diagnostics.records.single, {
      'generation': '1',
      'reportId': report.id,
      'transcript': _transcript,
      'projectId': 'p',
      'projectName': 'Амбиция',
      'minutes': 12,
      'date': '2026-12-17',
    });
    expect(diagnostics.dayTotalAtRecord, 12);
    await _assertNoTextOnDisk(store, directory);

    await dictation.setDiagnosticsEnabled(false);
    expect(diagnostics.records, isEmpty);
    expect(await dictation.readDiagnosticsEnabled(), isFalse);
  });

  test('enabling does not include pending text from before consent', () async {
    await dictation.start();
    final stopping = dictation.stop();
    await parser.nextRequest();
    parser.fail(ParseFailure.timeout);
    await stopping;

    await dictation.setDiagnosticsEnabled(true);
    final report = (await store.inbox()).single;
    final retry = dictation.retry(report.id, generation: store.generation);
    await parser.nextRequest();
    parser.answer(_decision);
    await retry;
    expect(diagnostics.records, isEmpty);
    expect(await store.dayTotal('p', WorkDate(2026, 12, 17)), 12);
  });

  test(
    'an enabled retry journals a matching report from the same consent',
    () async {
      await dictation.setDiagnosticsEnabled(true);
      await dictation.start();
      final stopping = dictation.stop();
      await parser.nextRequest();
      parser.fail(ParseFailure.timeout);
      await stopping;
      expect(diagnostics.records, isEmpty);

      final report = (await store.inbox()).single;
      final retry = dictation.retry(report.id, generation: store.generation);
      await parser.nextRequest();
      parser.answer(_decision);
      await retry;
      expect(diagnostics.records.single['reportId'], report.id);
    },
  );

  test(
    'disabling and enabling invalidates the consent of a late reply',
    () async {
      await dictation.setDiagnosticsEnabled(true);
      await dictation.start();
      final stopping = dictation.stop();
      await parser.nextRequest();
      await dictation.setDiagnosticsEnabled(false);
      expect(await dictation.readDiagnosticsEnabled(), isFalse);
      await dictation.setDiagnosticsEnabled(true);
      parser.answer(_decision);
      await stopping;

      expect(diagnostics.records, isEmpty);
      expect(await store.dayTotal('p', WorkDate(2026, 12, 17)), 12);
    },
  );

  test('journal write failure leaves the automatic entry committed', () async {
    await dictation.setDiagnosticsEnabled(true);
    diagnostics.failWrite = true;
    await dictation.start();
    final stopping = dictation.stop();
    await parser.nextRequest();
    parser.answer(_decision);
    await stopping;

    expect(diagnostics.recordCalls, 1);
    expect(diagnostics.records, isEmpty);
    expect(await store.inbox(), isEmpty);
    expect(await store.dayTotal('p', WorkDate(2026, 12, 17)), 12);
  });

  test('a rejected automatic entry leaves no diagnostic record', () async {
    await dictation.setDiagnosticsEnabled(true);
    await dictation.start();
    final stopping = dictation.stop();
    await parser.nextRequest();
    await store.archiveProject('p');
    parser.answer(_decision);
    await stopping;

    expect(diagnostics.recordCalls, 0);
    expect((await store.inbox()).single.reason, 'needs_review');
    expect(await store.history('p'), isEmpty);
  });

  test(
    'restoring clears prior diagnostics and preserves the setting',
    () async {
      await dictation.setDiagnosticsEnabled(true);
      await dictation.start();
      final stopping = dictation.stop();
      await parser.nextRequest();
      parser.answer(_decision);
      await stopping;
      expect(diagnostics.records, hasLength(1));

      final backup = File('${directory.path}/replacement.json');
      await store.exportBackupFile(backup);
      await store.restoreBackupFile(backup);

      expect(diagnostics.clearCalls, 1);
      expect(diagnostics.records, isEmpty);
      expect(await dictation.readDiagnosticsEnabled(), isTrue);
    },
  );

  test('diagnostics clear failure rolls back the prepared backup', () async {
    final backup = File('${directory.path}/replacement.json');
    await store.exportBackupFile(backup);
    await dictation.setDiagnosticsEnabled(true);
    await dictation.start();
    final stopping = dictation.stop();
    await parser.nextRequest();
    parser.answer(_decision);
    await stopping;
    await store.saveProject(id: 'p', name: 'Текущая версия', create: false);
    final generation = store.generation;
    diagnostics.failClear = true;

    await expectLater(
      store.withPreparedBackup(backup.openRead(), (restore) => restore()),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'diagnostics_failure',
        ),
      ),
    );

    expect(diagnostics.clearCalls, 1);
    expect(diagnostics.records, hasLength(1));
    expect((await store.project('p'))!.name, 'Текущая версия');
    expect(await store.dayTotal('p', WorkDate(2026, 12, 17)), 12);
    expect(store.generation, generation);
  });

  test('restoring invalidates a diagnostic write already in flight', () async {
    final backup = File('${directory.path}/replacement.json');
    await store.exportBackupFile(backup);
    await dictation.setDiagnosticsEnabled(true);
    final releaseRecord = diagnostics.releaseRecord = Completer<void>();
    await dictation.start();
    final stopping = dictation.stop();
    await parser.nextRequest();
    parser.answer(_decision);
    await diagnostics.recordStarted.future;

    try {
      await store.restoreBackupFile(backup);
    } finally {
      releaseRecord.complete();
      await stopping;
    }

    expect(diagnostics.recordCalls, 1);
    expect(diagnostics.clearCalls, 1);
    expect(diagnostics.records, isEmpty);
    expect(await store.history('p'), isEmpty);
  });

  test(
    'timeout keeps the text for an explicit retry and clarification',
    () async {
      await dictation.start();
      final stopping = dictation.stop();
      await parser.nextRequest();
      parser.fail(ParseFailure.timeout);
      await stopping;
      final report = (await store.inbox()).single;
      expect(report.reason, 'timeout');
      expect(report.transcript, _transcript);

      final retry = dictation.retry(report.id, generation: store.generation);
      expect((await parser.nextRequest()).$1, _transcript);
      parser.answer(
        const TextDecision(
          matched: true,
          projectId: 'invented',
          minutes: 12,
          date: '2026-12-19',
        ),
      );
      await retry;
      final partial = (await store.inbox()).single;
      expect(partial.id, report.id);
      expect(partial.minutes, 12);
      expect(partial.workDate, isNull);
      expect(partial.candidateIds, isEmpty);
      expect(await store.history('p'), isEmpty);

      final clarified = await dictation.clarify(
        report.id,
        projectId: 'p',
        date: report.localDate,
        minutes: 12,
        generation: store.generation,
      );
      expect(clarified, isTrue);
      expect(await store.dayTotal('p', report.localDate), 12);
      expect(await store.inbox(), isEmpty);
    },
  );

  test('manual clarification wins over a late cloud reply', () async {
    await dictation.setDiagnosticsEnabled(true);
    await dictation.start();
    final stopping = dictation.stop();
    await parser.nextRequest();
    final report = (await store.inbox()).single;
    expect(
      await dictation.clarify(
        report.id,
        projectId: 'p',
        date: report.localDate,
        minutes: 21,
        generation: store.generation,
      ),
      isTrue,
    );
    parser.answer(_decision);
    await stopping;
    expect(await store.dayTotal('p', report.localDate), 21);
    expect(await store.dayTotal('p', report.localDate.plusDays(-1)), 0);
    expect(await store.inbox(), isEmpty);
    expect(diagnostics.recordCalls, 0);
  });

  test(
    'discard and restore prevent late responses from recording time',
    () async {
      await dictation.setDiagnosticsEnabled(true);
      for (final restore in [false, true]) {
        await dictation.start();
        final stopping = dictation.stop();
        await parser.nextRequest();
        final report = (await store.inbox()).single;
        if (restore) {
          final backup = File('${directory.path}/replacement.json');
          await store.exportBackupFile(backup);
          await store.restoreBackupFile(backup);
        } else {
          await dictation.discard(report.id, generation: store.generation);
        }
        parser.answer(_decision);
        await stopping;
        expect(await store.history('p'), isEmpty);
        expect(await store.inbox(), isEmpty);
        expect(diagnostics.recordCalls, 0);
      }
    },
  );

  test(
    'reports without active projects never reach the parser or disk',
    () async {
      await store.archiveProject('p');
      await dictation.start();
      expect(await dictation.stop(), _transcript);
      expect((await store.inbox()).single.reason, 'no_active_projects');
      await _assertNoTextOnDisk(store, directory);
      await store.close();
      store = await open();
      expect(await store.inbox(), isEmpty);
      expect(await store.history('p'), isEmpty);
    },
  );

  test('empty and cancelled speech never creates records', () async {
    capture.transcript = ' \n ';
    await dictation.start();
    await expectLater(
      dictation.stop(),
      throwsA(DictationFailure.emptyTranscript),
    );
    await dictation.start();
    await dictation.cancel();
    expect(capture.cancelCount, 1);
    await expectLater(dictation.stop(), throwsA(DictationFailure.notRecording));
    expect(await store.inbox(), isEmpty);
  });

  group('hardware hotkey', () {
    const channel = MethodChannel('granin/dictation_hotkey');
    final messenger = binding.defaultBinaryMessenger;
    late DictationHotkey hotkey;
    late List<MethodCall> outbound;

    Future<void> gesture(String phase, {int id = 1}) =>
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('gesture', {'id': id, 'phase': phase}),
          ),
          (_) {},
        );

    List<Object?> feedback() => [
      for (final call in outbound)
        if (call.method == 'feedback') call.arguments,
    ];

    setUp(() {
      outbound = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        outbound.add(call);
        return null;
      });
      hotkey = DictationHotkey(dictation)..attach();
    });

    tearDown(() {
      hotkey.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('signals readiness after capture and success after SQLite', () async {
      final gate = capture.startGate = Completer<void>();
      final start = gesture('down');
      expect(outbound.map((call) => call.method), ['ready']);
      gate.complete();
      await start;
      expect(feedback(), [
        {'id': 1, 'kind': 'ready'},
      ]);

      final changes = store.automaticTimeChanges.first;
      final stop = gesture('up');
      await parser.nextRequest();
      expect((await store.inbox()).single.reason, 'unconfirmed');
      expect(feedback(), hasLength(1));
      parser.answer(_decision);
      await stop;
      expect(await changes, 'p');
      expect(await store.dayTotal('p', WorkDate(2026, 12, 17)), 12);
      expect(await store.inboxCount(), 0);
      expect(feedback().last, {'id': 1, 'kind': 'success'});
    });

    test(
      'release before microphone readiness cancels without parsing',
      () async {
        final gate = capture.startGate = Completer<void>();
        final start = gesture('down');
        await gesture('up');
        gate.complete();
        await start;
        expect(capture.cancelCount, 1);
        expect(capture.stopCount, 0);
        expect(await store.inboxCount(), 0);
        expect(feedback(), [
          {'id': 1, 'kind': 'cancelled'},
        ]);
      },
    );

    test(
      'endpoint failure signals review only after final RAM result',
      () async {
        await gesture('down');
        final stop = gesture('up');
        await parser.nextRequest();
        expect(feedback(), hasLength(1));
        parser.fail(ParseFailure.endpointUnavailable);
        await stop;
        expect((await store.inbox()).single.reason, 'endpoint_unavailable');
        expect(await store.history('p'), isEmpty);
        expect(feedback().last, {'id': 1, 'kind': 'review'});
      },
    );

    test('hiding the app cancels capture before the key is released', () async {
      final cancelled = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        outbound.add(call);
        if ((call.arguments as Map?)?['kind'] == 'cancelled') {
          cancelled.complete();
        }
        return null;
      });
      await gesture('down');
      hotkey.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await cancelled.future;
      await gesture('up');
      expect(capture.cancelCount, 1);
      expect(capture.stopCount, 0);
      expect(feedback(), [
        {'id': 1, 'kind': 'ready'},
        {'id': 1, 'kind': 'cancelled'},
      ]);
    });

    test('a discarded report suppresses the delayed result sound', () async {
      await gesture('down');
      final stop = gesture('up');
      await parser.nextRequest();
      final report = (await store.inbox()).single;
      await dictation.discard(report.id, generation: store.generation);
      parser.answer(_decision);
      await stop;
      expect(await store.history('p'), isEmpty);
      expect(feedback().last, {'id': 1, 'kind': 'cancelled'});
    });

    test(
      'processing watchdog retains text and rejects the late reply',
      () async {
        await gesture('down');
        final stop = gesture('up');
        await parser.nextRequest();
        final pending = (await store.inbox()).single;
        final timeout = gesture('timeout');
        parser.answer(_decision);
        await timeout;
        await stop;

        final report = (await store.inbox()).single;
        expect(report.id, pending.id);
        expect(report.transcript, _transcript);
        expect(report.requestId, isNull);
        expect(report.reason, 'timeout');
        expect(await store.history('p'), isEmpty);
        expect(feedback(), [
          {'id': 1, 'kind': 'ready'},
          {'id': 1, 'kind': 'review'},
        ]);
      },
    );

    test('watchdog cannot turn a committed entry into an error', () async {
      await dictation.setDiagnosticsEnabled(true);
      final releaseRecord = diagnostics.releaseRecord = Completer<void>();
      await gesture('down');
      final stop = gesture('up');
      await parser.nextRequest();
      parser.answer(_decision);
      await diagnostics.recordStarted.future;
      expect(await store.dayTotal('p', WorkDate(2026, 12, 17)), 12);

      await gesture('timeout');
      expect(feedback(), hasLength(1));
      releaseRecord.complete();
      await stop;
      expect(await store.inboxCount(), 0);
      expect(feedback().last, {'id': 1, 'kind': 'success'});
    });

    test(
      'watchdog before transcript reports an error without a draft',
      () async {
        capture.stopGate = Completer<String>();
        await gesture('down');
        final stop = gesture('up');
        await gesture('timeout');
        await stop;

        expect(capture.cancelCount, 1);
        expect(await store.inboxCount(), 0);
        expect(feedback().last, {
          'id': 1,
          'kind': 'error',
          'code': 'processing_timeout',
        });
      },
    );

    test('empty speech sends an error without a pending report', () async {
      capture.transcript = '  ';
      await gesture('down');
      await gesture('up');
      expect(await store.inboxCount(), 0);
      expect(feedback().last, {
        'id': 1,
        'kind': 'error',
        'code': 'empty_transcript',
      });
    });

    test('failed microphone startup never signals readiness', () async {
      final gate = capture.startGate = Completer<void>();
      final start = gesture('down');
      gate.completeError(PlatformException(code: 'permission_denied'));
      await start;
      expect(feedback(), [
        {'id': 1, 'kind': 'error', 'code': 'permission_denied'},
      ]);
    });
  });
}

class _Diagnostics {
  _Diagnostics(this.store);

  final GraninStore store;
  final records = <Map<Object?, Object?>>[];
  bool enabled = false;
  bool failWrite = false;
  bool failClear = false;
  final recordStarted = Completer<void>();
  Completer<void>? releaseRecord;
  int _generation = 0;
  int clearCalls = 0;
  int recordCalls = 0;
  int? dayTotalAtRecord;

  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'setEnabled':
        enabled = call.arguments as bool;
        _generation++;
        if (!enabled) records.clear();
      case 'clear':
        clearCalls++;
        if (failClear) throw PlatformException(code: 'diagnostics_failure');
        records.clear();
        _generation++;
      case 'getState':
        break;
      case 'record':
        recordCalls++;
        if (failWrite) throw PlatformException(code: 'diagnostics_failure');
        if (releaseRecord case final gate?) {
          recordStarted.complete();
          await gate.future;
        }
        final arguments = call.arguments as Map<Object?, Object?>;
        if (enabled && arguments['generation'] == '$_generation') {
          dayTotalAtRecord = await store.dayTotal(
            arguments['projectId']! as String,
            WorkDate.parse(arguments['date']! as String),
          );
          records.add(arguments);
        }
        return null;
      default:
        fail('Unexpected diagnostics call ${call.method}');
    }
    return {'enabled': enabled, 'generation': '$_generation'};
  }
}

Future<void> _assertNoTextOnDisk(GraninStore store, Directory directory) async {
  final backup = File('${directory.path}/export.json');
  await store.exportBackupFile(backup);
  expect(await backup.readAsString(), contains('"inbox":[]'));
  await for (final item in directory.list()) {
    if (item is File) {
      expect(
        String.fromCharCodes(await item.readAsBytes()),
        isNot(contains(_transcript)),
        reason: item.path,
      );
    }
  }
}

class _Capture implements VoiceCapture {
  String transcript = _transcript;
  Completer<void>? startGate;
  Completer<String>? stopGate;
  int cancelCount = 0;
  int stopCount = 0;

  @override
  Future<void> start() async {
    await startGate?.future;
  }

  @override
  Future<String> stop() async {
    stopCount++;
    return await stopGate?.future ?? transcript;
  }

  @override
  Future<void> cancel() async {
    cancelCount++;
    stopGate?.completeError(PlatformException(code: 'cancelled'));
  }
}

class _Parser implements TextParser {
  Completer<(String, List<Project>)> _request = Completer();
  late Completer<TextDecision> _reply;

  Future<(String, List<Project>)> nextRequest() async {
    final request = await _request.future;
    _request = Completer();
    return request;
  }

  void answer(TextDecision decision) => _reply.complete(decision);

  void fail(ParseFailure failure) => _reply.completeError(failure);

  @override
  Future<TextDecision> parse(String transcript, List<Project> candidates) {
    _reply = Completer();
    _request.complete((transcript, candidates));
    return _reply.future;
  }
}
