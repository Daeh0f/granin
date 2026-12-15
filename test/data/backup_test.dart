import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/data/statistics.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _active = 'active-project';
const _archived = 'archived-project';
const _empty = 'empty-project';
const _reportId = 'report-id';
const _requestId = 'transient-request-id';

final _zeroDay = WorkDate(2026, 12, 7);
final _spentDay = WorkDate(2026, 12, 8);
final _recordingTime = DateTime.utc(2026, 12, 7, 23, 45);

void main() {
  setUpAll(sqfliteFfiInit);

  var fileNumber = 0;
  late Directory directory;

  File nextFile() => File('${directory.path}/backup-${fileNumber++}.json');

  Future<Uint8List> export(GraninStore store) async {
    final file = nextFile();
    await store.exportBackupFile(file);
    return file.readAsBytes();
  }

  Future<void> validate(GraninStore store, Uint8List bytes) async {
    final file = await nextFile().writeAsBytes(bytes);
    await store.validateBackupFile(file);
  }

  Future<void> restore(GraninStore store, Uint8List bytes) async {
    final file = await nextFile().writeAsBytes(bytes);
    await store.restoreBackupFile(file);
  }

  late GraninStore source;
  late GraninStore target;
  late String targetPath;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('granin-backup-');
    source = await GraninStore.open(
      databasePath: '${directory.path}/source.sqlite',
      factory: databaseFactoryFfi,
      clock: () => DateTime(2026, 12, 8, 12),
    );
    targetPath = '${directory.path}/target.sqlite';
    target = await GraninStore.open(
      databasePath: targetPath,
      factory: databaseFactoryFfi,
      clock: () => DateTime(2026, 12, 9, 12),
    );
  });

  tearDown(() async {
    await source.close();
    await target.close();
    await directory.delete(recursive: true);
  });

  test(
    'round trip keeps all user data across independent SQLite databases',
    () async {
      await _seed(source);
      final backup = await export(source);
      final document = _decode(backup);

      expect(
        document.keys,
        unorderedEquals([
          'format',
          'schemaVersion',
          'classes',
          'projects',
          'entries',
          'inbox',
        ]),
      );
      expect(document['format'], 'granin');
      expect(document['schemaVersion'], 1);
      expect(
        _rows(document, 'classes'),
        hasLength(ProjectClass.catalog.length),
      );
      expect(_rows(document, 'entries').map((row) => row['deltaMinutes']), [
        15,
        -15,
        45,
        25,
      ]);
      final report = _rows(document, 'inbox').single;
      expect(
        report.keys,
        unorderedEquals([
          'id',
          'startedAt',
          'localDate',
          'utcOffsetSeconds',
          'transcript',
          'workDate',
          'minutes',
          'reason',
          'candidateIds',
        ]),
      );
      expect(utf8.decode(backup), isNot(contains(_requestId)));

      await target.saveProject(
        id: 'target-only',
        name: 'Заменить',
        create: true,
      );
      await validate(target, backup);
      expect(await target.project('target-only'), isNotNull);
      expect(target.generation, 0);

      for (final generation in [1, 2]) {
        await restore(target, backup);
        expect(target.generation, generation);
        expect(await export(target), backup);
        expect(await target.project('target-only'), isNull);
        final projects = await target.projects();
        expect(projects.map((project) => project.id), [
          _active,
          _archived,
          _empty,
        ]);
        expect(projects.first.classId, 'week-60');
        expect(projects.first.description, 'Описание проекта');
        expect(projects.first.createdOn, _spentDay);
        expect(projects[1].archivedOn, _spentDay);
        expect(await target.history(_empty), isEmpty);
        expect(
          (await target.history(_active)).map((row) => (row.date, row.minutes)),
          [(_spentDay, 45), (_zeroDay, 0)],
        );
        expect(await target.dayTotal(_archived, _zeroDay), 25);
        final restored = (await target.inbox()).single;
        expect(restored.id, _reportId);
        expect(restored.startedAt, _recordingTime);
        expect(restored.localDate, _spentDay);
        expect(restored.timeZoneOffset, const Duration(hours: 1));
        expect(restored.workDate, _zeroDay);
        expect(restored.minutes, 30);
        expect(restored.reason, 'ambiguous');
        expect(restored.transcript, 'Вчера полчаса на проект');
        expect(restored.candidateIds, [_active, _archived]);
        expect(restored.requestId, isNull);
        final originalTotals = (await source.weeklySummary()).totals;
        final restoredTotals = (await target.weeklySummary()).totals;
        expect(restoredTotals.actualMinutes, originalTotals.actualMinutes);
        final statistics = await target.statistics(
          StatisticsScale.week,
          asOf: _spentDay,
        );
        expect(statistics.totals.actualMinutes, 70);
      }
    },
  );

  test(
    'empty collections replace data and restore the built-in class catalog',
    () async {
      final backup = _decode(await export(source));
      for (final collection in ['projects', 'entries', 'inbox']) {
        expect(backup[collection], isEmpty);
      }
      backup['classes'] = [];
      await _seed(target);
      await restore(target, _encode(backup));
      expect(await target.projects(), isEmpty);
      expect(await target.inboxCount(), 0);
      expect(
        _rows(_decode(await export(target)), 'classes'),
        hasLength(ProjectClass.catalog.length),
      );
    },
  );

  test(
    'known class IDs use current norms even if stored values differ',
    () async {
      await _seed(source);
      final backup = _decode(await export(source));
      final oldNorm = _rows(
        backup,
        'classes',
      ).singleWhere((row) => row['id'] == 'week-60');
      oldNorm['period'] = 'month';
      oldNorm['minutes'] = 999;
      await restore(target, _encode(backup));
      final project = (await target.project(_active))!;
      expect(project.classId, 'week-60');
      expect(project.projectClass?.period, ClassPeriod.week);
      expect(project.projectClass?.minutes, 60);
      final currentNorm = _rows(
        _decode(await export(target)),
        'classes',
      ).singleWhere((row) => row['id'] == 'week-60');
      expect(currentNorm['period'], 'week');
      expect(currentNorm['minutes'], 60);
    },
  );

  test(
    'an interrupted replacement rolls back each table and generation',
    () async {
      await _seed(source);
      await _seed(target);
      await target.saveProject(
        id: 'target-only',
        name: 'Сохранить',
        create: true,
      );
      final before = await export(target);
      final connection = await databaseFactoryFfi.openDatabase(
        targetPath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      try {
        await connection.execute("""
        CREATE TRIGGER interrupt_replacement BEFORE INSERT ON projects
        WHEN NEW.id = 'archived-project'
        BEGIN SELECT RAISE(ABORT, 'Injected write fault'); END
      """);
        final backup = await export(source);
        await expectLater(
          restore(target, backup),
          throwsA(isA<DatabaseException>()),
        );
        expect(target.generation, 0);
        expect(await export(target), before);
        expect((await target.inbox()).single.requestId, _requestId);

        await connection.execute('DROP TRIGGER interrupt_replacement');
        await restore(target, backup);
        expect(target.generation, 1);
        expect(await export(target), backup);
      } finally {
        await connection.close();
      }
    },
  );

  test(
    'stale requests and drafts cannot edit matching IDs after replacement',
    () async {
      await _seed(target);
      final backup = await export(target);
      final oldGeneration = target.generation;
      final file = await nextFile().writeAsBytes(backup);
      final restoring = target.restoreBackupFile(file);
      final queuedWrite = target.saveProject(
        id: 'queued',
        name: 'Старый',
        create: true,
      );
      final stale = throwsA(isA<StaleStoreOperation>());
      await expectLater(queuedWrite, stale);
      await restoring;
      expect(await target.project('queued'), isNull);

      final newEntry = _operation('new-entry', _active, _spentDay, 15);
      final review = _operation(
        _reportId,
        _active,
        _spentDay,
        30,
        TimeSource.review,
      );
      final dictated = _operation(
        _reportId,
        _active,
        _spentDay,
        30,
        TimeSource.dictation,
      );
      await expectLater(
        target.recordTime(newEntry, generation: oldGeneration),
        stale,
      );
      await expectLater(
        target.saveProject(
          id: _active,
          name: 'Старый черновик',
          create: false,
          generation: oldGeneration,
        ),
        stale,
      );
      await expectLater(
        target.archiveProject(_active, generation: oldGeneration),
        stale,
      );
      await expectLater(
        target.deleteProject(_active, generation: oldGeneration),
        stale,
      );
      await expectLater(
        target.discardReport(_reportId, generation: oldGeneration),
        stale,
      );
      await expectLater(
        target.completeReport(review, generation: oldGeneration),
        stale,
      );
      await expectLater(
        target.beginInboxRequest(_reportId, _requestId, [
          _active,
        ], generation: oldGeneration),
        stale,
      );
      await expectLater(
        target.updateInboxResult(
          reportId: _reportId,
          requestId: _requestId,
          reason: 'late',
          generation: oldGeneration,
        ),
        stale,
      );
      expect(
        await target.completeReport(dictated, requestId: _requestId),
        isFalse,
      );

      final current = target.generation;
      expect(
        await target.beginInboxRequest(_reportId, _requestId, [
          _active,
        ], generation: current),
        isTrue,
      );
      await expectLater(
        target.completeReport(
          dictated,
          requestId: _requestId,
          generation: oldGeneration,
        ),
        stale,
      );
      expect(
        await target.completeReport(
          dictated,
          requestId: _requestId,
          generation: current,
        ),
        isTrue,
      );
      expect(await target.inboxCount(), 0);
      expect(await target.dayTotal(_active, _spentDay), 75);
    },
  );

  test(
    'a full target filesystem aborts the replacement and preserves data',
    () async {
      await _seed(target);
      final before = await export(target);
      await source.saveProject(
        id: _active,
        name: 'Проект',
        description: 'Я'.padRight(128 * 1024, 'Я'),
        create: true,
      );
      final replacement = await export(source);
      final connection = await databaseFactoryFfi.openDatabase(targetPath);
      final pageCount =
          (await connection.rawQuery('PRAGMA page_count')).single['page_count']!
              as int;
      await connection.rawQuery('PRAGMA max_page_count = $pageCount');

      await expectLater(
        restore(target, replacement),
        throwsA(
          isA<FileSystemException>().having(
            (error) => error.osError?.errorCode,
            'storage I/O error code',
            28,
          ),
        ),
      );
      expect(await export(target), before);
      expect(target.generation, 0);
    },
  );

  test(
    'exports racing with writes and restores contain whole snapshots',
    () async {
      await _seed(source);
      await _seed(target);
      final old = await export(target);
      await source.deleteProject(_active);
      final replacement = await export(source);

      final snapshots = await Future.wait([
        export(target),
        (restore(target, replacement)).then((_) => export(target)),
        export(target),
      ]);
      for (final snapshot in snapshots) {
        expect(snapshot, anyOf(equals(old), equals(replacement)));
      }
      expect(await export(target), replacement);
    },
  );

  final invalidDocuments = <String, void Function(Map<String, Object?>)>{
    'format': (doc) => doc['format'] = 'other',
    'version': (doc) => doc['schemaVersion'] = 2,
    'fractional version': (doc) => doc['schemaVersion'] = 1.0,
    'missing collection': (doc) => doc.remove('inbox'),
    'non-object row': (doc) => doc['projects'] = [12],
    'duplicate ID': (doc) =>
        doc['projects'] = List.filled(2, _rows(doc, 'projects').first),
    'unknown class': (doc) => _rows(doc, 'classes').first['id'] = 'old-unknown',
    'invalid class period': (doc) =>
        _rows(doc, 'classes').first['period'] = 'year',
    'invalid class minutes': (doc) =>
        _rows(doc, 'classes').first['minutes'] = 0,
    'missing class declaration': (doc) => doc['classes'] = [],
    'wrong optional type': (doc) =>
        _rows(doc, 'projects').first['description'] = 1,
    'blank name': (doc) => _rows(doc, 'projects').first['name'] = '   ',
    'name preceded by a NUL': (doc) =>
        _rows(doc, 'projects').first['name'] = ' \x00Имя',
    'invalid date': (doc) =>
        _rows(doc, 'projects').first['createdOn'] = '2026-02-29',
    'noncanonical date': (doc) =>
        _rows(doc, 'entries').first['workDate'] = '2026-1-02',
    'invalid source': (doc) => _rows(doc, 'entries').first['source'] = 'other',
    'zero delta': (doc) => _rows(doc, 'entries').first['deltaMinutes'] = 0,
    'negative manual operation': (doc) =>
        _rows(doc, 'entries').first['deltaMinutes'] = -1,
    'negative daily sum': (doc) =>
        _rows(doc, 'entries')[1]['deltaMinutes'] = -16,
    'fractional minutes': (doc) =>
        _rows(doc, 'entries').first['deltaMinutes'] = 15.5,
    'daily overflow': (doc) {
      final entries = _rows(doc, 'entries');
      entries[0]['deltaMinutes'] = 0x7fffffffffffffff;
      entries[1]['deltaMinutes'] = 1;
    },
    'aggregate overflow': (doc) =>
        _rows(doc, 'entries')[2]['deltaMinutes'] = 0x7fffffffffffffff,
    'missing project': (doc) =>
        _rows(doc, 'entries').first['projectId'] = 'missing',
    'matching history and inbox IDs': (doc) =>
        _rows(doc, 'inbox').first['id'] = 'work',
    'invalid recording time': (doc) =>
        _rows(doc, 'inbox').first['startedAt'] = 8640000000000001,
    'invalid UTC offset': (doc) =>
        _rows(doc, 'inbox').first['utcOffsetSeconds'] = 86400,
    'invalid suggested minutes': (doc) =>
        _rows(doc, 'inbox').first['minutes'] = -1,
    'missing candidate': (doc) =>
        _rows(doc, 'inbox').first['candidateIds'] = ['missing'],
    'duplicate candidates': (doc) =>
        _rows(doc, 'inbox').first['candidateIds'] = [_active, _active],
  };

  for (final item in invalidDocuments.entries) {
    test('rejects ${item.key} and leaves all data in place', () async {
      await _seed(target);
      final before = await export(target);
      final document = _decode(before);
      item.value(document);
      final invalid = _encode(document);
      await expectLater(validate(target, invalid), _safeFormatError);
      await expectLater(restore(target, invalid), _safeFormatError);
      expect(target.generation, 0);
      expect(await export(target), before);
    });
  }

  test(
    'every exported v1 field is required and removal preserves data',
    () async {
      await _seed(target);
      final before = await export(target);
      final document = _decode(before);
      final selectors =
          <String, Map<String, Object?> Function(Map<String, Object?>)>{
            'root': (backup) => backup,
            for (final collection in [
              'classes',
              'projects',
              'entries',
              'inbox',
            ])
              collection: (backup) => _rows(backup, collection).first,
          };

      for (final section in selectors.entries) {
        for (final field in section.value(document).keys) {
          final incomplete = _decode(before);
          section.value(incomplete).remove(field);
          final bytes = _encode(incomplete);
          final reason = '${section.key}.$field';
          await expectLater(
            validate(target, bytes),
            _safeFormatError,
            reason: reason,
          );
          await expectLater(
            restore(target, bytes),
            _safeFormatError,
            reason: reason,
          );
        }
      }

      expect(await export(target), before);
      expect(target.generation, 0);
    },
  );

  test('restores a file with sections and fields in arbitrary order', () async {
    await _seed(source);
    final canonical = await export(source);
    final document = _decode(canonical);
    final reversed = <String, Object?>{
      for (final field in document.keys.toList().reversed)
        field: document[field] is List
            ? [
                for (final row in _rows(document, field))
                  Map.fromEntries(row.entries.toList().reversed),
              ]
            : document[field],
    };
    await validate(target, _encode(reversed));
    await restore(target, _encode(reversed));
    expect(await export(target), canonical);
  });

  test(
    'round trips 10 years at 30 entries per day and a large inbox',
    () async {
      await source.saveProject(
        id: _largeProjectId,
        name: 'Проект',
        create: true,
      );
      final path = '${directory.path}/source.sqlite';
      final raw = await databaseFactoryFfi.openDatabase(path);
      const entriesPerDay = 30;
      const reportCount = 1025;
      final start = DateTime.utc(2017);
      final end = DateTime.utc(2027);
      final days = end.difference(start).inDays;
      for (var block = 0; block < days; block += 40) {
        final batch = raw.batch();
        for (var day = block; day < days && day < block + 40; day++) {
          final date = WorkDate.local(start.add(Duration(days: day)))
              .toString();
          for (var entry = 0; entry < entriesPerDay; entry++) {
            batch.insert('time_operations', {
              'id': _uuidFor(day * entriesPerDay + entry + 1),
              'project_id': _largeProjectId,
              'work_date': date,
              'delta': 15,
              'source': 'manual',
            });
          }
        }
        await batch.commit(noResult: true);
      }
      final batch = raw.batch();
      for (var report = 0; report < reportCount; report++) {
        final id = _uuidFor(days * entriesPerDay + report + 1);
        batch.insert('inbox', {
          'id': id,
          'started_at': _recordingTime.millisecondsSinceEpoch,
          'local_date': _spentDay.toString(),
          'utc_offset_seconds': 3600,
          'transcript': 'Вчера полчаса на проект',
          'reason': 'ambiguous',
        });
        batch.insert('inbox_candidates', {
          'report_id': id,
          'project_id': _largeProjectId,
        });
      }
      await batch.commit(noResult: true);

      final file = nextFile();
      await source.exportBackupFile(file);
      expect(await file.length(), greaterThan(16 * 1024 * 1024));
      await target.validateBackupFile(file);
      await target.restoreBackupFile(file);
      expect(await target.inboxCount(), reportCount);
      expect((await target.inbox()).last.candidateIds, [_largeProjectId]);
      final history = await target.history(_largeProjectId);
      expect(history.length, days);
      expect(history.first.date, WorkDate(2026, 12, 31));
      expect(history.last.date, WorkDate(2017, 1, 1));
      expect(history.every((day) => day.minutes == entriesPerDay * 15), isTrue);
      final reexport = nextFile();
      await target.exportBackupFile(reexport);
      expect(await reexport.length(), await file.length());
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'explicit null values and brackets inside escaped JSON strings are valid',
    () async {
      await _seed(source);
      final document = _decode(await export(source));
      final report = _rows(document, 'inbox').single;
      final transcript = 'Текст: "${'[{'.padRight(256, '[')}" и \\';
      report['transcript'] = transcript;
      report['workDate'] = null;
      report['minutes'] = null;
      final bytes = _encode(document);

      await validate(target, bytes);
      await restore(target, bytes);

      final restored = (await target.inbox()).single;
      expect(restored.transcript, transcript);
      expect(restored.workDate, isNull);
      expect(restored.minutes, isNull);
      final project = (await target.project(_empty))!;
      expect(project.description, isNull);
      expect(project.classId, isNull);
      expect(project.archivedOn, isNull);
    },
  );

  test(
    'excessive array and object nesting fails before replacing data',
    () async {
      await _seed(target);
      final before = await export(target);
      final json = utf8.decode(before);
      for (final (open, close) in [('[', ']'), ('{"ignored":', '}')]) {
        const depth = 10000;
        final nested = '${open * depth}0${close * depth}';
        final bytes = Uint8List.fromList(
          utf8.encode(
            '${json.substring(0, json.length - 1)},"ignored":$nested}',
          ),
        );
        final error = throwsA(
          isA<FormatException>()
              .having((error) => error.source, 'source', isNull)
              .having(
                (error) => error.message,
                'message',
                contains('вложенность'),
              ),
        );
        await expectLater(validate(target, bytes), error);
        await expectLater(restore(target, bytes), error);
      }
      expect(await export(target), before);
      expect(target.generation, 0);
    },
  );

  test(
    'only an unsupported integer version has a distinct error type',
    () async {
      final document = _decode(await export(source));
      document['schemaVersion'] = 2;
      await expectLater(
        validate(target, _encode(document)),
        throwsA(isA<UnsupportedBackupVersion>()),
      );
      document['schemaVersion'] = '2';
      await expectLater(
        validate(target, _encode(document)),
        throwsA(
          isA<FormatException>().having(
            (error) => error is UnsupportedBackupVersion,
            'unsupported version',
            isFalse,
          ),
        ),
      );
    },
  );

  test(
    'malformed JSON, invalid UTF-8, and nonobjects preserve existing data',
    () async {
      await _seed(target);
      final before = await export(target);
      for (final invalid in [
        Uint8List.fromList([0xff]),
        Uint8List.fromList(utf8.encode('{"transcript": "private text"')),
        Uint8List.fromList(utf8.encode('[]')),
      ]) {
        await expectLater(restore(target, invalid), _safeFormatError);
      }
      expect(target.generation, 0);
      expect(await export(target), before);
    },
  );
}

final _safeFormatError = throwsA(
  isA<FormatException>()
      .having((error) => error.source, 'source', isNull)
      .having((error) => error.message, 'message', matches(RegExp(r'[А-Яа-я]')))
      .having(
        (error) => error.message,
        'message',
        isNot(contains('private text')),
      ),
);

final _largeProjectId = _uuidFor(0);

String _uuidFor(int counter) =>
    '82acbda2-1986-4dcb-a308-${counter.toRadixString(16).padLeft(12, '0')}';

Future<void> _seed(GraninStore store) async {
  await store.saveProject(
    id: _active,
    name: 'Активный проект',
    description: 'Описание проекта',
    classId: 'week-60',
    create: true,
  );
  await store.saveProject(
    id: _archived,
    name: 'В архиве',
    classId: 'month-120',
    create: true,
  );
  await store.saveProject(id: _empty, name: 'Без истории', create: true);
  await store.recordTime(_operation('work-before-zero', _active, _zeroDay, 15));
  await store.recordTime(
    _operation('zero', _active, _zeroDay, -15, TimeSource.adjustment),
    expectedMinutes: 15,
  );
  await store.recordTime(_operation('work', _active, _spentDay, 45));
  await store.recordTime(_operation('archived-work', _archived, _zeroDay, 25));
  await store.enqueue(
    InboxReport(
      id: _reportId,
      startedAt: _recordingTime,
      localDate: _spentDay,
      timeZoneOffset: const Duration(hours: 1),
      transcript: 'Вчера полчаса на проект',
      workDate: _zeroDay,
      minutes: 30,
      reason: 'ambiguous',
    ),
  );
  await store.beginInboxRequest(_reportId, _requestId, [_active, _archived]);
  await store.archiveProject(_archived);
}

TimeOperation _operation(
  String id,
  String projectId,
  WorkDate date,
  int minutes, [
  TimeSource source = TimeSource.manual,
]) => TimeOperation(
  id: id,
  projectId: projectId,
  date: date,
  minutes: minutes,
  source: source,
);

Map<String, Object?> _decode(Uint8List bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;

List<Map<String, Object?>> _rows(
  Map<String, Object?> document,
  String collection,
) => (document[collection]! as List).cast<Map<String, Object?>>();

Uint8List _encode(Map<String, Object?> document) =>
    Uint8List.fromList(utf8.encode(jsonEncode(document)));
