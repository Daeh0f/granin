import 'package:sqflite/sqflite.dart';

import 'models.dart';

final class ProjectUnavailable implements Exception {
  const ProjectUnavailable();
}

final class TimeConflict implements Exception {
  const TimeConflict(this.currentMinutes);

  final int currentMinutes;
}

final class GraninStore {
  GraninStore._(this._db, this._clock);

  static const schemaVersion = 1;

  final Database _db;
  final DateTime Function() _clock;

  WorkDate get today => WorkDate.local(_clock());

  static Future<GraninStore> open({
    String? databasePath,
    DatabaseFactory? factory,
    DateTime Function()? clock,
  }) async {
    final sqlite = factory ?? databaseFactory;
    final path =
        databasePath ?? '${await sqlite.getDatabasesPath()}/granin.sqlite';
    final db = await sqlite.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: _createSchema,
      ),
    );
    return GraninStore._(db, clock ?? DateTime.now);
  }

  static Future<void> _createSchema(Database db, int version) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE classes (
        id TEXT PRIMARY KEY NOT NULL,
        period TEXT NOT NULL CHECK (period IN ('day', 'week', 'month', 'quarter')),
        minutes INTEGER NOT NULL CHECK (minutes > 0)
      )
    ''');
    batch.execute('''
      CREATE TABLE projects (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL CHECK (length(trim(name)) > 0),
        description TEXT,
        class_id TEXT REFERENCES classes(id),
        created_on TEXT NOT NULL,
        archived_on TEXT
      )
    ''');
    batch.execute('''
      CREATE TABLE time_operations (
        id TEXT PRIMARY KEY NOT NULL,
        project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
        work_date TEXT NOT NULL,
        delta INTEGER NOT NULL,
        source TEXT NOT NULL CHECK (source IN ('manual', 'adjustment', 'dictation', 'review')),
        CHECK (delta > 0 OR (delta < 0 AND source = 'adjustment'))
      )
    ''');
    batch.execute(
      'CREATE INDEX time_by_project_date ON time_operations(project_id, work_date)',
    );
    batch.execute('''
      CREATE TABLE inbox (
        id TEXT PRIMARY KEY NOT NULL,
        started_at INTEGER NOT NULL,
        local_date TEXT NOT NULL,
        utc_offset_seconds INTEGER NOT NULL,
        transcript TEXT NOT NULL CHECK (length(trim(transcript)) > 0),
        work_date TEXT,
        minutes INTEGER CHECK (minutes > 0),
        reason TEXT NOT NULL,
        request_id TEXT
      )
    ''');
    batch.execute('''
      CREATE TABLE inbox_candidates (
        report_id TEXT NOT NULL REFERENCES inbox(id) ON DELETE CASCADE,
        project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
        PRIMARY KEY (report_id, project_id)
      )
    ''');
    for (final option in ProjectClass.catalog) {
      batch.insert('classes', {
        'id': option.id,
        'period': option.period.name,
        'minutes': option.minutes,
      });
    }
    await batch.commit(noResult: true);
  }

  Future<void> close() => _db.close();

  Future<List<Project>> projects() async {
    final rows = await _db.query('projects', orderBy: 'created_on, rowid');
    return rows.map(_readProject).toList();
  }

  Future<Project?> project(String id) async {
    final row = await _find(_db, 'projects', id);
    return row == null ? null : _readProject(row);
  }

  Future<void> saveProject({
    required String id,
    required String name,
    String? description,
    String? classId,
    required bool create,
  }) {
    final title = name.trim();
    final details = description?.trim();
    if (id.isEmpty ||
        title.isEmpty ||
        (classId != null && ProjectClass.byId(classId) == null)) {
      throw ArgumentError('Invalid project');
    }
    final fields = <String, Object?>{
      'name': title,
      'description': details == '' ? null : details,
      'class_id': classId,
    };
    return _db.transaction((txn) async {
      final existing = await _find(txn, 'projects', id);
      if (create) {
        if (existing != null) {
          if (fields.entries.every(
            (field) => existing[field.key] == field.value,
          )) {
            return;
          }
          throw StateError('Project ID is already in use');
        }
        await txn.insert('projects', {
          'id': id,
          ...fields,
          'created_on': today.toString(),
        });
        return;
      }
      _requireActive(existing);
      await txn.update('projects', fields, where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> archiveProject(String id) => _db.transaction((txn) async {
    final row = await _find(txn, 'projects', id);
    if (row == null) throw const ProjectUnavailable();
    if (row['archived_on'] != null) return;
    await txn.update(
      'projects',
      {'archived_on': today.toString()},
      where: 'id = ?',
      whereArgs: [id],
    );
  });

  Future<void> deleteProject(String id) async {
    await _db.delete('projects', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<DayTotal>> history(String projectId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT work_date, SUM(delta) AS minutes FROM time_operations
      WHERE project_id = ? GROUP BY work_date ORDER BY work_date DESC
    ''',
      [projectId],
    );
    return rows
        .map(
          (row) => DayTotal(
            WorkDate.parse(row['work_date']! as String),
            row['minutes']! as int,
          ),
        )
        .toList();
  }

  Future<int> dayTotal(String projectId, WorkDate date) =>
      _total(_db, projectId, date);

  Future<void> recordTime(TimeOperation operation, {int? expectedMinutes}) {
    if (operation.source != TimeSource.manual &&
        operation.source != TimeSource.adjustment) {
      throw ArgumentError('Voice operations must be completed from the inbox');
    }
    if (operation.source == TimeSource.adjustment &&
        (expectedMinutes == null || expectedMinutes < 0)) {
      throw ArgumentError('An adjustment requires the original day total');
    }
    return _db.transaction((txn) async {
      if (await _find(txn, 'inbox', operation.id) != null) {
        throw StateError('Time operation ID is already in use');
      }
      await _writeTime(txn, operation, expectedMinutes: expectedMinutes);
    });
  }

  Future<bool> _writeTime(
    DatabaseExecutor txn,
    TimeOperation operation, {
    int? expectedMinutes,
  }) async {
    if (operation.id.isEmpty ||
        operation.minutes == 0 ||
        (operation.minutes < 0 && operation.source != TimeSource.adjustment)) {
      throw ArgumentError('Invalid time operation');
    }
    final fields = {
      'id': operation.id,
      'project_id': operation.projectId,
      'work_date': operation.date.toString(),
      'delta': operation.minutes,
      'source': operation.source.name,
    };
    final existing = await _find(txn, 'time_operations', operation.id);
    if (existing != null) {
      if (fields.entries.every((field) => existing[field.key] == field.value)) {
        return false;
      }
      throw StateError('Time operation ID is already in use');
    }
    if (operation.date.isAfter(today)) {
      throw ArgumentError('Work date cannot be in the future');
    }
    _requireActive(await _find(txn, 'projects', operation.projectId));
    final current = await _total(txn, operation.projectId, operation.date);
    if (expectedMinutes != null && current != expectedMinutes ||
        current + operation.minutes < 0) {
      throw TimeConflict(current);
    }
    await txn.insert('time_operations', fields);
    return true;
  }

  Future<int> inboxCount() async =>
      Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM inbox'))!;

  Future<List<InboxReport>> inbox() => _db.transaction((txn) async {
    final rows = await txn.query('inbox', orderBy: 'started_at DESC, id');
    final candidates = await txn.query(
      'inbox_candidates',
      orderBy: 'project_id',
    );
    final candidatesByReport = <String, List<String>>{};
    for (final row in candidates) {
      candidatesByReport
          .putIfAbsent(row['report_id']! as String, () => [])
          .add(row['project_id']! as String);
    }
    return rows.map((row) {
      final id = row['id']! as String;
      return InboxReport(
        id: id,
        startedAt: DateTime.fromMillisecondsSinceEpoch(
          row['started_at']! as int,
          isUtc: true,
        ),
        localDate: WorkDate.parse(row['local_date']! as String),
        timeZoneOffset: Duration(seconds: row['utc_offset_seconds']! as int),
        transcript: row['transcript']! as String,
        workDate: _dateOrNull(row['work_date']),
        minutes: row['minutes'] as int?,
        reason: row['reason']! as String,
        requestId: row['request_id'] as String?,
        candidateIds: List.unmodifiable(candidatesByReport[id] ?? []),
      );
    }).toList();
  });

  /// Called before contacting the text endpoint. Repeated delivery preserves
  /// any processing progress already written for the same report.
  Future<bool> enqueue(InboxReport report) => _db.transaction((txn) async {
    if (report.id.isEmpty ||
        report.transcript.trim().isEmpty ||
        (report.minutes != null && report.minutes! <= 0)) {
      throw ArgumentError('Invalid inbox report');
    }
    if (await _find(txn, 'time_operations', report.id) != null) return false;
    final existing = await _find(txn, 'inbox', report.id);
    final original = {
      'started_at': report.startedAt.millisecondsSinceEpoch,
      'local_date': report.localDate.toString(),
      'utc_offset_seconds': report.timeZoneOffset.inSeconds,
      'transcript': report.transcript,
    };
    if (existing != null) {
      if (!original.entries.every(
        (field) => existing[field.key] == field.value,
      )) {
        throw StateError('Report ID is already in use');
      }
      return false;
    }
    await txn.insert('inbox', {
      'id': report.id,
      ...original,
      'work_date': report.workDate?.toString(),
      'minutes': report.minutes,
      'reason': report.reason,
      'request_id': report.requestId,
    });
    await _setCandidates(txn, report.id, report.candidateIds);
    return true;
  });

  Future<bool> beginInboxRequest(
    String reportId,
    String requestId,
    List<String> candidateIds,
  ) => _db.transaction((txn) async {
    final updated = await txn.update(
      'inbox',
      {'request_id': requestId},
      where: 'id = ?',
      whereArgs: [reportId],
    );
    if (updated != 1) return false;
    await _setCandidates(txn, reportId, candidateIds);
    return true;
  });

  Future<bool> updateInboxResult({
    required String reportId,
    required String requestId,
    required String reason,
    WorkDate? workDate,
    int? minutes,
    List<String> candidateIds = const [],
  }) => _db.transaction((txn) async {
    final updated = await txn.update(
      'inbox',
      {
        'request_id': null,
        'work_date': workDate?.toString(),
        'minutes': minutes,
        'reason': reason,
      },
      where: 'id = ? AND request_id = ?',
      whereArgs: [reportId, requestId],
    );
    if (updated != 1) return false;
    await _setCandidates(txn, reportId, candidateIds);
    return true;
  });

  Future<void> discardReport(String reportId) async {
    await _db.delete('inbox', where: 'id = ?', whereArgs: [reportId]);
  }

  Future<bool> completeReport(TimeOperation operation, {String? requestId}) =>
      _db.transaction((txn) async {
        if (operation.source != TimeSource.review &&
                operation.source != TimeSource.dictation ||
            (operation.source == TimeSource.dictation && requestId == null)) {
          throw ArgumentError('Invalid inbox completion');
        }
        final report = await _find(txn, 'inbox', operation.id);
        if (report == null) {
          // A late network reply may describe a different operation than the
          // manual review that already completed it.
          return false;
        }
        if (requestId != null && report['request_id'] != requestId) {
          return false;
        }
        if (operation.source == TimeSource.dictation) {
          final matches = await txn.query(
            'inbox_candidates',
            where: 'report_id = ? AND project_id = ?',
            whereArgs: [operation.id, operation.projectId],
            limit: 1,
          );
          if (matches.isEmpty) return false;
        }
        await _writeTime(txn, operation);
        await txn.delete('inbox', where: 'id = ?', whereArgs: [operation.id]);
        return true;
      });

  static Future<int> _total(
    DatabaseExecutor txn,
    String id,
    WorkDate date,
  ) async => Sqflite.firstIntValue(
    await txn.rawQuery(
      '''
        SELECT COALESCE(SUM(delta), 0) FROM time_operations
        WHERE project_id = ? AND work_date = ?
      ''',
      [id, date.toString()],
    ),
  )!;

  static void _requireActive(Map<String, Object?>? row) {
    if (row == null || row['archived_on'] != null) {
      throw const ProjectUnavailable();
    }
  }

  static Future<Map<String, Object?>?> _find(
    DatabaseExecutor txn,
    String table,
    String id,
  ) async {
    final rows = await txn.query(
      table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.firstOrNull;
  }

  static Project _readProject(Map<String, Object?> row) => Project(
    id: row['id']! as String,
    name: row['name']! as String,
    description: row['description'] as String?,
    classId: row['class_id'] as String?,
    createdOn: WorkDate.parse(row['created_on']! as String),
    archivedOn: _dateOrNull(row['archived_on']),
  );

  static WorkDate? _dateOrNull(Object? value) =>
      value == null ? null : WorkDate.parse(value as String);

  static Future<void> _setCandidates(
    DatabaseExecutor txn,
    String reportId,
    List<String> candidateIds,
  ) async {
    await txn.delete(
      'inbox_candidates',
      where: 'report_id = ?',
      whereArgs: [reportId],
    );
    for (final id in candidateIds.toSet()) {
      await txn.rawInsert(
        '''
        INSERT INTO inbox_candidates (report_id, project_id)
        SELECT ?, id FROM projects WHERE id = ? AND archived_on IS NULL
      ''',
        [reportId, id],
      );
    }
  }
}
