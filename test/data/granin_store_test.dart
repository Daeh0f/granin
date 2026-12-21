import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('calendar dates reject rollover and noncanonical strings', () {
    for (final invalid in [
      '2026-02-29',
      '2026-04-31',
      '2026-13-01',
      '2026-1-01',
    ]) {
      expect(
        () => WorkDate.parse(invalid),
        throwsFormatException,
        reason: invalid,
      );
    }
    expect(() => WorkDate(2026, 4, 31), throwsArgumentError);
  });

  group('GraninStore', _storeTests);
}

void _storeTests() {
  const projectId = 'project-granin';
  const otherProjectId = 'project-english';
  final today = WorkDate(2026, 12, 8);
  final yesterday = WorkDate(2026, 12, 7);
  final factory = databaseFactoryFfi;
  late Directory directory;
  late String path;
  late DateTime clock;
  GraninStore? openedStore;

  GraninStore getStore() => openedStore!;

  Future<void> openStore() async {
    openedStore = await GraninStore.open(
      databasePath: path,
      factory: factory,
      clock: () => clock,
    );
  }

  Future<void> closeStore() async {
    await openedStore?.close();
    openedStore = null;
  }

  Future<void> reopenStore() async {
    await closeStore();
    await openStore();
  }

  Future<void> addProject(
    String id, {
    String name = 'Granin',
    String? description,
    String? classId,
  }) => getStore().saveProject(
    id: id,
    name: name,
    description: description,
    classId: classId,
    create: true,
  );

  TimeOperation operation(
    String id,
    int minutes, {
    String project = projectId,
    WorkDate? date,
    TimeSource source = TimeSource.manual,
  }) => TimeOperation(
    id: id,
    projectId: project,
    date: date ?? today,
    minutes: minutes,
    source: source,
  );

  Future<List<(WorkDate, int)>> history([String id = projectId]) async =>
      (await getStore().history(id))
          .map((day) => (day.date, day.minutes))
          .toList();

  InboxReport report(List<String> candidateIds) => InboxReport(
    id: 'report',
    startedAt: DateTime.utc(2026, 12, 7, 23, 30),
    localDate: today,
    timeZoneOffset: const Duration(hours: 1),
    transcript: 'Вчера полчаса работал над проектом',
    workDate: yesterday,
    minutes: 30,
    candidateIds: candidateIds,
    reason: 'ambiguous',
  );

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('granin-store-test-');
    path = '${directory.path}/granin.sqlite';
    clock = DateTime(2026, 12, 8, 12);
    await openStore();
  });

  tearDown(() async {
    try {
      await closeStore();
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test(
    'opens a versioned database with only the fixed class catalog',
    () async {
      const expectedClasses = <(String, String, int)>[
        ('day-10', 'day', 10),
        ('day-30', 'day', 30),
        ('day-60', 'day', 60),
        ('day-90', 'day', 90),
        ('day-120', 'day', 120),
        ('week-15', 'week', 15),
        ('week-30', 'week', 30),
        ('week-60', 'week', 60),
        ('week-120', 'week', 120),
        ('week-270', 'week', 270),
        ('month-60', 'month', 60),
        ('month-120', 'month', 120),
        ('month-180', 'month', 180),
        ('quarter-60', 'quarter', 60),
        ('quarter-120', 'quarter', 120),
      ];
      expect(
        ProjectClass.catalog.map(
          (item) => (item.id, item.period.name, item.minutes),
        ),
        orderedEquals(expectedClasses),
      );

      await reopenStore();
      expect(await getStore().projects(), isEmpty);
      expect(await history(), isEmpty);
      expect(await getStore().inboxCount(), 0);

      await closeStore();
      final db = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true),
      );
      try {
        expect(await db.getVersion(), 1);
        final rows = await db.query('classes');
        expect(
          rows.map((row) => (row['id'], row['period'], row['minutes'])),
          unorderedEquals(expectedClasses),
        );
      } finally {
        await db.close();
      }
    },
  );

  test(
    'renaming a project and changing its class preserve identity and time',
    () async {
      await addProject(
        projectId,
        name: ' Granin ',
        description: ' Личный учёт ',
        classId: 'week-15',
      );
      await addProject(
        projectId,
        description: 'Личный учёт',
        classId: 'week-15',
      );
      expect(await getStore().projects(), hasLength(1));
      await expectLater(
        addProject(projectId, name: 'Другое название'),
        throwsStateError,
      );
      final created = (await getStore().project(projectId))!;
      expect(created.name, 'Granin');
      expect(created.description, 'Личный учёт');
      expect(created.projectClass?.minutes, 15);

      await getStore().recordTime(operation('work', 15));
      clock = DateTime(2026, 12, 9, 12);
      await getStore().saveProject(
        id: projectId,
        name: 'Учёт времени',
        classId: 'month-60',
        create: false,
      );

      await reopenStore();
      final renamed = (await getStore().projects()).single;
      expect(renamed.id, projectId);
      expect(renamed.name, 'Учёт времени');
      expect(renamed.description, isNull);
      expect(renamed.projectClass?.period, ClassPeriod.month);
      expect(renamed.createdOn, today);
      expect(await history(), [(today, 15)]);
    },
  );

  test(
    'distinct operations add minutes and retried IDs have one effect',
    () async {
      await addProject(projectId);
      await addProject(otherProjectId, name: 'English');
      await getStore().recordTime(operation('first-15', 15));
      await getStore().recordTime(operation('second-15', 15));
      await getStore().recordTime(operation('first-40', 40, date: yesterday));
      await getStore().recordTime(operation('another-15', 15, date: yesterday));

      await reopenStore();
      await getStore().recordTime(operation('first-15', 15));
      await expectLater(
        getStore().recordTime(operation('first-15', 16)),
        throwsStateError,
      );
      await expectLater(
        getStore().recordTime(
          operation('first-15', 15, project: otherProjectId),
        ),
        throwsStateError,
      );
      expect(await history(), [(today, 30), (yesterday, 55)]);
      expect(await history(otherProjectId), isEmpty);
    },
  );

  test(
    'accepts time before project creation and rejects future dates',
    () async {
      await addProject(projectId);
      final priorLeapDay = WorkDate.parse('2024-02-29');
      await getStore().recordTime(operation('past', 15, date: priorLeapDay));
      await expectLater(
        getStore().recordTime(operation('future', 15, date: today.plusDays(1))),
        throwsArgumentError,
      );
      await reopenStore();
      expect(await history(), [(priorLeapDay, 15)]);
    },
  );

  test(
    'decreasing a day total to zero preserves its history after reopen',
    () async {
      await addProject(projectId);
      await getStore().recordTime(operation('initial', 12));
      expect(await history(), [(today, 12)]);

      const adjustments = [(12, -5, 7), (7, -5, 2), (2, -2, 0)];
      for (final (before, delta, after) in adjustments) {
        final change = operation(
          'adjust-from-$before',
          delta,
          source: TimeSource.adjustment,
        );
        await getStore().recordTime(change, expectedMinutes: before);
        await getStore().recordTime(change, expectedMinutes: before);
        expect(await history(), [(today, after)]);
      }

      await reopenStore();
      expect(await history(), [(today, 0)]);
      expect(await getStore().dayTotal(projectId, yesterday), 0);
    },
  );

  test(
    'conflicting adjustments are atomic and report the current total',
    () async {
      await addProject(projectId);
      await getStore().recordTime(operation('initial', 12));
      final first = operation(
        'first-adjustment',
        -5,
        source: TimeSource.adjustment,
      );
      final second = operation(
        'second-adjustment',
        -5,
        source: TimeSource.adjustment,
      );

      final firstWrite = getStore().recordTime(first, expectedMinutes: 12);
      final staleWrite = expectLater(
        getStore().recordTime(second, expectedMinutes: 12),
        throwsA(
          isA<TimeConflict>().having(
            (error) => error.currentMinutes,
            'minutes',
            7,
          ),
        ),
      );
      await Future.wait([firstWrite, staleWrite]);
      expect(await history(), [(today, 7)]);

      await expectLater(
        getStore().recordTime(
          operation('invalid-adjustment', -8, source: TimeSource.adjustment),
          expectedMinutes: 7,
        ),
        throwsA(
          isA<TimeConflict>().having(
            (error) => error.currentMinutes,
            'minutes',
            7,
          ),
        ),
      );
      expect(await history(), [(today, 7)]);
      await getStore().recordTime(second, expectedMinutes: 7);
      expect(await history(), [(today, 2)]);
    },
  );

  test(
    'an archive queued before a submit rejects the new time write',
    () async {
      await addProject(projectId);
      await getStore().recordTime(operation('initial', 12));
      clock = DateTime(2026, 12, 9, 12);

      final archive = getStore().archiveProject(projectId);
      final submit = expectLater(
        getStore().recordTime(operation('manual-after-archive', 5)),
        throwsA(isA<ProjectUnavailable>()),
      );
      await Future.wait([archive, submit]);
      await expectLater(
        getStore().recordTime(
          operation('adjust-after-archive', -5, source: TimeSource.adjustment),
          expectedMinutes: 12,
        ),
        throwsA(isA<ProjectUnavailable>()),
      );

      await reopenStore();
      expect(
        (await getStore().project(projectId))?.archivedOn,
        WorkDate(2026, 12, 9),
      );
      expect(await history(), [(today, 12)]);
    },
  );

  test('deleting a project cascades time and candidate references', () async {
    await addProject(projectId);
    await addProject(otherProjectId);
    await getStore().recordTime(operation('removed-work', 15));
    await getStore().recordTime(
      operation('other-work', 25, project: otherProjectId),
    );
    final pending = report([projectId, otherProjectId]);
    expect(await getStore().enqueue(pending), isTrue);
    expect(
      (await getStore().inbox()).single.candidateIds,
      unorderedEquals(pending.candidateIds),
    );

    await getStore().deleteProject(projectId);
    expect(await getStore().project(projectId), isNull);
    expect(await history(), isEmpty);
    expect(await history(otherProjectId), [(today, 25)]);
    expect(await getStore().inboxCount(), 1);
    final retained = (await getStore().inbox()).single;
    expect(retained.id, pending.id);
    expect(retained.transcript, pending.transcript);
    expect(retained.startedAt, pending.startedAt);
    expect(retained.localDate, pending.localDate);
    expect(retained.timeZoneOffset, pending.timeZoneOffset);
    expect(retained.workDate, pending.workDate);
    expect(retained.minutes, 30);
    expect(retained.candidateIds, [otherProjectId]);

    await reopenStore();
    expect(await getStore().inboxCount(), 0);
    expect(await history(otherProjectId), [(today, 25)]);
  });

  test('inbox rejects stale requests and ineligible candidates without losing text', () async {
    await addProject(projectId);
    await addProject(otherProjectId);
    final pending = report([]);
    expect(await getStore().enqueue(pending), isTrue);
    expect(
      await getStore().beginInboxRequest(pending.id, 'request-1', [projectId]),
      isTrue,
    );
    expect(
      await getStore().beginInboxRequest(pending.id, 'request-2', [
        projectId,
        projectId,
        'missing-project',
      ]),
      isTrue,
    );
    expect(await getStore().enqueue(pending), isFalse);
    expect((await getStore().inbox()).single.candidateIds, [projectId]);

    final dictation = operation(
      pending.id,
      30,
      date: yesterday,
      source: TimeSource.dictation,
    );
    final unlisted = operation(
      pending.id,
      30,
      project: otherProjectId,
      date: yesterday,
      source: TimeSource.dictation,
    );
    expect(
      await getStore().completeReport(dictation, requestId: 'request-1'),
      isFalse,
    );
    expect(
      await getStore().completeReport(unlisted, requestId: 'request-2'),
      isFalse,
    );

    await getStore().archiveProject(projectId);
    await expectLater(
      getStore().completeReport(dictation, requestId: 'request-2'),
      throwsA(isA<ProjectUnavailable>()),
    );
    expect(await history(), isEmpty);
    expect(await history(otherProjectId), isEmpty);
    expect((await getStore().inbox()).single.transcript, pending.transcript);

    final review = operation(
      pending.id,
      30,
      project: otherProjectId,
      date: yesterday,
      source: TimeSource.review,
    );
    expect(await getStore().completeReport(review), isTrue);
    expect(
      await getStore().completeReport(dictation, requestId: 'request-2'),
      isFalse,
    );
    expect(await getStore().completeReport(review), isFalse);
    expect(await getStore().enqueue(pending), isFalse);
    expect(await getStore().inboxCount(), 0);
    expect(await history(otherProjectId), [(yesterday, 30)]);
  });
}
