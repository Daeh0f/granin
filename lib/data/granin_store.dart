import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'models.dart';
import 'statistics.dart';

part 'backup.dart';
part 'backup_json.dart';

final class ProjectUnavailable implements Exception {
  const ProjectUnavailable();
}

final class TimeConflict implements Exception {
  const TimeConflict(this.currentMinutes);

  final int currentMinutes;
}

final class StaleStoreOperation implements Exception {
  const StaleStoreOperation();
}

final class LegacyInboxOnDevice implements Exception {
  const LegacyInboxOnDevice();
}

final class UnsupportedBackupVersion extends FormatException {
  const UnsupportedBackupVersion()
    : super('Версия резервной копии не поддерживается.');
}

final class GraninStore {
  GraninStore._(this._db, this._factory, this._clock);

  static const schemaVersion = 1;

  final Database _db;
  final DatabaseFactory _factory;
  final DateTime Function() _clock;
  Future<void> _mutationTail = Future<void>.value();
  int _generation = 0;
  final _inbox = <String, InboxReport>{};
  final _inboxChanges = StreamController<void>.broadcast();
  final _automaticTimeChanges = StreamController<String>.broadcast();

  Stream<void> get inboxChanges => _inboxChanges.stream;
  Stream<String> get automaticTimeChanges => _automaticTimeChanges.stream;

  /// Runs after applying the staged data, before committing its transaction.
  Future<void> Function()? beforeBackupCommit;

  /// Capture this value when beginning a draft or an asynchronous request and
  /// pass it back with every mutation that results from that work.
  int get generation => _generation;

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
    return GraninStore._(db, sqlite, clock ?? DateTime.now);
  }

  static Future<void> _createSchema(
    Database db,
    int version, {
    bool seedCatalog = true,
  }) async {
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
    if (seedCatalog) _insertClassCatalog(batch);
    await batch.commit(noResult: true);
  }

  Future<void> exportBackupFile(File file) async {
    final output = await file.open(mode: FileMode.writeOnly);
    try {
      await _db.transaction((txn) => _writeBackup(txn, output));
    } finally {
      await output.close();
    }
  }

  Future<void> validateBackupFile(File file) =>
      _withStagedBackup(_factory, file.openRead(), (_) async {});

  Future<void> restoreBackupFile(File file) => _scheduleMutation(
    () => _withStagedBackup(_factory, file.openRead(), _restoreStaged),
  );

  /// Validates a source once and keeps only the staged data across confirmation.
  /// The callback must await any invocation of the provided restore operation.
  Future<T> withPreparedBackup<T>(
    Stream<List<int>> bytes,
    Future<T> Function(Future<void> Function() restore) use,
  ) => _withStagedBackup(
    _factory,
    bytes,
    (staged) => use(() => _scheduleMutation(() => _restoreStaged(staged))),
  );

  Future<void> _restoreStaged(Database staged) async {
    await _db.transaction((txn) async {
      await _replaceBackup(txn, staged);
      await beforeBackupCommit?.call();
    });
    _generation++;
    _inbox.clear();
    _inboxChanges.add(null);
  }

  Future<T> _mutate<T>(
    Future<T> Function(Transaction) action,
    int? generation,
  ) => _mutateForGeneration(generation, () => _db.transaction(action));

  // Keep the commit and the generation change ahead of the next mutation.
  Future<T> _scheduleMutation<T>(Future<T> Function() action) {
    final result = _mutationTail.then((_) => action());
    _mutationTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> close() => _scheduleMutation(() async {
    _inbox.clear();
    await _inboxChanges.close();
    await _automaticTimeChanges.close();
    await _db.close();
  });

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
    int? generation,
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
    return _mutate((txn) async {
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
    }, generation);
  }

  Future<void> archiveProject(String id, {int? generation}) =>
      _mutate((txn) async {
        final row = await _find(txn, 'projects', id);
        if (row == null) throw const ProjectUnavailable();
        if (row['archived_on'] != null) return;
        await txn.update(
          'projects',
          {'archived_on': today.toString()},
          where: 'id = ?',
          whereArgs: [id],
        );
      }, generation);

  Future<void> deleteProject(String id, {int? generation}) =>
      _mutate((txn) async {
        await txn.delete('projects', where: 'id = ?', whereArgs: [id]);
      }, generation);

  Future<List<DayTotal>> history(
    String projectId, {
    WorkDateRange? range,
  }) async {
    final grouped = await _historyByProject(
      _db,
      projectId: projectId,
      range: range,
    );
    return grouped[projectId] ?? [];
  }

  Future<bool> hasHistoryOutside(String projectId, WorkDateRange range) async {
    final rows = await _db.rawQuery(
      '''
      SELECT 1 FROM time_operations
      WHERE project_id = ? AND (work_date < ? OR work_date > ?) LIMIT 1
      ''',
      [projectId, range.start.toString(), range.end.toString()],
    );
    return rows.isNotEmpty;
  }

  Future<WeeklySummary> weeklySummary() async {
    final date = today;
    final week = StatisticsScale.week.rangeContaining(date);
    final quarterStart = StatisticsScale.quarter.rangeContaining(date).start;
    // Cover both the full display week and the longest current goal period.
    final historyRange = WorkDateRange(
      quarterStart.isBefore(week.start) ? quarterStart : week.start,
      week.end,
    );
    final (projects, history) = await _statisticsData(
      historyRange,
      activeOnly: true,
    );
    return calculateWeeklySummary(date, projects, history);
  }

  Future<StatisticsReport> statistics(
    StatisticsScale scale, {
    String? projectId,
    WorkDate? asOf,
  }) async {
    final date = asOf ?? today;
    final range = WorkDateRange(scale.rangeContaining(date).start.monday, date);
    final (projects, history) = await _statisticsData(
      range,
      projectId: projectId,
      goalAsOf: projectId == null ? null : date,
    );
    return calculateStatistics(
      scale,
      date,
      projects,
      history,
      goalProject: projectId == null ? null : projects.single,
    );
  }

  Future<StatisticsTotals> projectStatistics(
    String projectId,
    WorkDateRange range, {
    WorkDate? asOf,
  }) async {
    final date = asOf ?? today;
    final end = range.end.isBefore(date) ? range.end : date;
    final start = range.start.monday;
    final (projects, history) = await _statisticsData(
      WorkDateRange(start.isBefore(end) ? start : end, end),
      projectId: projectId,
    );
    return calculateHistoricalTotals(range, projects, history, asOf: date);
  }

  Future<(List<Project>, Map<String, List<DayTotal>>)> _statisticsData(
    WorkDateRange range, {
    String? projectId,
    bool activeOnly = false,
    WorkDate? goalAsOf,
  }) => _db.transaction((txn) async {
    final rows = await txn.query(
      'projects',
      where: projectId == null ? null : 'id = ?',
      whereArgs: projectId == null ? null : [projectId],
      orderBy: 'created_on, rowid',
    );
    final projects = rows.map(_readProject).toList();
    if (projectId != null && projects.isEmpty) throw const ProjectUnavailable();
    WorkDateRange? goalRange;
    if (goalAsOf != null) {
      final goal = projectGoalPeriod(projects.single, goalAsOf);
      if (goal != null) {
        final goalEnd = goal.end.isBefore(goalAsOf) ? goal.end : goalAsOf;
        if (goal.start.isBefore(range.start) || goalEnd.isAfter(range.end)) {
          goalRange = WorkDateRange(goal.start, goalEnd);
        }
      }
    }
    final history = await _historyByProject(
      txn,
      projectId: projectId,
      range: range,
      additionalRange: goalRange,
      activeOnly: activeOnly,
    );
    return (projects, history);
  });

  static Future<Map<String, List<DayTotal>>> _historyByProject(
    DatabaseExecutor db, {
    String? projectId,
    WorkDateRange? range,
    WorkDateRange? additionalRange,
    bool activeOnly = false,
  }) async {
    final conditions = [
      if (projectId != null) 'project_id = ?',
      if (additionalRange != null)
        '(work_date BETWEEN ? AND ? OR work_date BETWEEN ? AND ?)'
      else if (range != null)
        'work_date BETWEEN ? AND ?',
      if (activeOnly)
        'project_id IN (SELECT id FROM projects WHERE archived_on IS NULL)',
    ];
    final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
    final rows = await db.rawQuery(
      '''
      SELECT project_id, work_date, SUM(delta) AS minutes FROM time_operations
      $where GROUP BY project_id, work_date ORDER BY work_date DESC
      ''',
      [
        ?projectId,
        if (range != null) ...[range.start.toString(), range.end.toString()],
        if (additionalRange != null) ...[
          additionalRange.start.toString(),
          additionalRange.end.toString(),
        ],
      ],
    );
    final history = <String, List<DayTotal>>{};
    for (final row in rows) {
      final days = history.putIfAbsent(row['project_id']! as String, () => []);
      days.add(
        DayTotal(
          WorkDate.parse(row['work_date']! as String),
          row['minutes']! as int,
        ),
      );
    }
    return history;
  }

  Future<int> dayTotal(String projectId, WorkDate date) =>
      _total(_db, projectId, date);

  Future<void> recordTime(
    TimeOperation operation, {
    int? expectedMinutes,
    int? generation,
  }) {
    if (operation.source != TimeSource.manual &&
        operation.source != TimeSource.adjustment) {
      throw ArgumentError('Voice operations must be completed from the inbox');
    }
    if (operation.source == TimeSource.adjustment &&
        (expectedMinutes == null || expectedMinutes < 0)) {
      throw ArgumentError('An adjustment requires the original day total');
    }
    return _mutate((txn) async {
      if (_inbox.containsKey(operation.id)) {
        throw StateError('Time operation ID is already in use');
      }
      await _writeTime(txn, operation, expectedMinutes: expectedMinutes);
    }, generation);
  }

  // Returns the project name at commit time, or null for an identical retry.
  Future<String?> _writeTime(
    DatabaseExecutor txn,
    TimeOperation operation, {
    int? expectedMinutes,
    WorkDate? lastWorkDate,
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
        return null;
      }
      throw StateError('Time operation ID is already in use');
    }
    if (operation.date.isAfter(lastWorkDate ?? today)) {
      throw ArgumentError('Work date cannot be in the future');
    }
    final project = await _find(txn, 'projects', operation.projectId);
    _requireActive(project);
    final current = await _total(txn, operation.projectId, operation.date);
    if (expectedMinutes != null && current != expectedMinutes ||
        current + operation.minutes < 0) {
      throw TimeConflict(current);
    }
    await txn.insert('time_operations', fields);
    return project!['name']! as String;
  }

  Future<int> inboxCount() async => _inbox.length;

  Future<List<InboxReport>> inbox() async {
    if (_inbox.isEmpty) return [];
    final activeIds = (await activeProjects())
        .map((project) => project.id)
        .toSet();
    return [
      for (final report in _inbox.values)
        _withInboxResult(
          report,
          requestId: report.requestId,
          reason: report.reason,
          workDate: report.workDate,
          minutes: report.minutes,
          candidateIds: report.candidateIds.where(activeIds.contains),
        ),
    ]..sort((a, b) {
      final order = b.startedAt.compareTo(a.startedAt);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
  }

  Future<List<Project>> activeProjects() async {
    final rows = await _db.query(
      'projects',
      where: 'archived_on IS NULL',
      orderBy: 'created_on, rowid',
    );
    return rows.map(_readProject).toList();
  }

  InboxReport? inboxReport(String id) => _inbox[id];

  /// Keeps pending voice reports only for this process.
  Future<bool> enqueue(InboxReport report, {int? generation}) =>
      _mutateForGeneration(generation, () async {
        if (report.id.isEmpty ||
            report.transcript.trim().isEmpty ||
            (report.minutes != null && report.minutes! <= 0)) {
          throw ArgumentError('Invalid inbox report');
        }
        if (await _find(_db, 'time_operations', report.id) != null) {
          return false;
        }
        final existing = _inbox[report.id];
        if (existing != null) {
          if (existing.startedAt != report.startedAt ||
              existing.localDate != report.localDate ||
              existing.timeZoneOffset != report.timeZoneOffset ||
              existing.transcript != report.transcript) {
            throw StateError('Report ID is already in use');
          }
          return false;
        }
        _inbox[report.id] = _withInboxResult(
          report,
          requestId: report.requestId,
          reason: report.reason,
          workDate: report.workDate,
          minutes: report.minutes,
          candidateIds: await _eligibleCandidateIds(report.candidateIds),
        );
        _inboxChanges.add(null);
        return true;
      });

  Future<bool> beginInboxRequest(
    String reportId,
    String requestId,
    List<String> candidateIds, {
    int? generation,
  }) => _mutateForGeneration(generation, () async {
    final report = _inbox[reportId];
    if (report == null) return false;
    _inbox[reportId] = _withInboxResult(
      report,
      requestId: requestId,
      reason: report.reason,
      workDate: report.workDate,
      minutes: report.minutes,
      candidateIds: await _eligibleCandidateIds(candidateIds),
    );
    _inboxChanges.add(null);
    return true;
  });

  Future<bool> updateInboxResult({
    required String reportId,
    required String? requestId,
    required String reason,
    WorkDate? workDate,
    int? minutes,
    List<String> candidateIds = const [],
    int? generation,
  }) => _mutateForGeneration(generation, () async {
    final report = _inbox[reportId];
    if (report == null ||
        report.requestId != requestId ||
        (requestId == null && report.reason != 'unconfirmed')) {
      return false;
    }
    if (minutes != null && minutes <= 0) throw ArgumentError('Invalid minutes');
    _inbox[reportId] = _withInboxResult(
      report,
      reason: reason,
      workDate: workDate,
      minutes: minutes,
      candidateIds: await _eligibleCandidateIds(candidateIds),
    );
    _inboxChanges.add(null);
    return true;
  });

  Future<void> discardReport(String reportId, {int? generation}) =>
      _mutateForGeneration(generation, () async {
        if (_inbox.remove(reportId) != null) _inboxChanges.add(null);
      });

  Future<bool> completeReport(
    TimeOperation operation, {
    String? requestId,
    int? generation,
    bool Function()? canCommit,
    void Function(String projectName)? onInserted,
  }) => _mutateForGeneration(generation, () async {
    final automatic = operation.source == TimeSource.dictation;
    if ((!automatic && operation.source != TimeSource.review) ||
        (automatic && requestId == null)) {
      throw ArgumentError('Invalid inbox completion');
    }
    final report = _inbox[operation.id];
    if (report == null ||
        (requestId != null && report.requestId != requestId) ||
        (automatic && !report.candidateIds.contains(operation.projectId)) ||
        canCommit?.call() == false) {
      return false;
    }
    final projectName = await _db.transaction((txn) async {
      final name = await _writeTime(
        txn,
        operation,
        lastWorkDate: automatic ? report.localDate : null,
      );
      if (canCommit?.call() == false) throw const StaleStoreOperation();
      return name;
    });
    _inbox.remove(operation.id);
    _inboxChanges.add(null);
    if (automatic && projectName != null) {
      _automaticTimeChanges.add(operation.projectId);
    }
    if (projectName != null) onInserted?.call(projectName);
    return true;
  });

  Future<T> _mutateForGeneration<T>(
    int? generation,
    Future<T> Function() action,
  ) {
    final expectedGeneration = generation ?? _generation;
    return _scheduleMutation(() {
      if (expectedGeneration != _generation) throw const StaleStoreOperation();
      return action();
    });
  }

  Future<List<String>> _eligibleCandidateIds(List<String> candidateIds) async {
    if (candidateIds.isEmpty) return [];
    final activeIds = (await activeProjects())
        .map((project) => project.id)
        .toSet();
    return candidateIds.toSet().where(activeIds.contains).toList()..sort();
  }

  static InboxReport _withInboxResult(
    InboxReport report, {
    String? requestId,
    required String reason,
    WorkDate? workDate,
    int? minutes,
    required Iterable<String> candidateIds,
  }) => InboxReport(
    id: report.id,
    startedAt: report.startedAt,
    localDate: report.localDate,
    timeZoneOffset: report.timeZoneOffset,
    transcript: report.transcript,
    workDate: workDate,
    minutes: minutes,
    candidateIds: List.unmodifiable(candidateIds),
    reason: reason,
    requestId: requestId,
    diagnosticsGeneration: report.diagnosticsGeneration,
  );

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
}

void _insertClassCatalog(Batch batch) {
  for (final option in ProjectClass.catalog) {
    batch.insert('classes', {
      'id': option.id,
      'period': option.period.name,
      'minutes': option.minutes,
    });
  }
}
