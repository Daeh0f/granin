part of 'granin_store.dart';

const _backupFormat = 'granin';
const _backupVersion = 1;

typedef _Row = Map<String, Object?>;

const _backupColumns = <String, Map<String, String>>{
  'classes': {'id': 'id', 'period': 'period', 'minutes': 'minutes'},
  'projects': {
    'id': 'id',
    'name': 'name',
    'description': 'description',
    'classId': 'class_id',
    'createdOn': 'created_on',
    'archivedOn': 'archived_on',
  },
  'entries': {
    'id': 'id',
    'projectId': 'project_id',
    'workDate': 'work_date',
    'deltaMinutes': 'delta',
    'source': 'source',
  },
  'inbox': {
    'id': 'id',
    'startedAt': 'started_at',
    'localDate': 'local_date',
    'utcOffsetSeconds': 'utc_offset_seconds',
    'transcript': 'transcript',
    'workDate': 'work_date',
    'minutes': 'minutes',
    'reason': 'reason',
  },
};

const _backupTables = {
  'classes': 'classes',
  'projects': 'projects',
  'entries': 'time_operations',
  'inbox': 'inbox',
};
const _candidateTable = 'inbox_candidates';
const _pendingCandidateTable = 'backup_candidate_ids';

const _rowBatchSize = 128;
const _inboxBatchSize = 16;
const _bufferCodeUnits = 64 * 1024;

Future<void> _writeBackup(DatabaseExecutor db, RandomAccessFile output) async {
  final writer = _BackupWriter(output);
  await writer.write(
    '{"format":"$_backupFormat","schemaVersion":$_backupVersion',
  );
  for (final section in _backupColumns.entries) {
    await writer.write(',"${section.key}":[');
    if (section.key == 'inbox') {
      await _writeInbox(db, writer);
    } else {
      var separator = '';
      await for (final row in _backupRows(db, _backupTables[section.key]!)) {
        await writer.write(
          '$separator${jsonEncode(_toJson(row, section.value))}',
        );
        separator = ',';
      }
    }
    await writer.write(']');
  }
  await writer.write('}');
  await writer.flush();
}

_Row _toJson(_Row row, Map<String, String> columns) => {
  for (final column in columns.entries) column.key: row[column.value],
};

Future<void> _writeInbox(DatabaseExecutor db, _BackupWriter writer) async {
  final candidates = StreamIterator(_backupCandidates(db));
  try {
    var hasCandidate = await candidates.moveNext();
    var reportSeparator = '';
    await for (final row in _backupRows(
      db,
      'inbox',
      key: 'id',
      limit: _inboxBatchSize,
    )) {
      final reportId = row['id'];
      final fields = jsonEncode(_toJson(row, _backupColumns['inbox']!));
      await writer.write(
        '$reportSeparator${fields.substring(0, fields.length - 1)},"candidateIds":[',
      );
      var candidateSeparator = '';
      while (hasCandidate && candidates.current['report_id'] == reportId) {
        final field = jsonEncode(candidates.current['project_id']);
        await writer.write('$candidateSeparator$field');
        candidateSeparator = ',';
        hasCandidate = await candidates.moveNext();
      }
      await writer.write(']}');
      reportSeparator = ',';
    }
  } finally {
    await candidates.cancel();
  }
}

Stream<_Row> _backupRows(
  DatabaseExecutor db,
  String table, {
  String key = 'rowid',
  int limit = _rowBatchSize,
}) async* {
  Object? cursor;
  while (true) {
    final rows = await db.query(
      table,
      columns: key == 'rowid' ? ['rowid AS backup_rowid', '*'] : null,
      where: cursor == null ? null : '$key > ?',
      whereArgs: cursor == null ? null : [cursor],
      orderBy: key,
      limit: limit,
    );
    for (final row in rows) {
      yield row;
    }
    if (rows.length < limit) return;
    cursor = rows.last[key == 'rowid' ? 'backup_rowid' : key]!;
  }
}

Stream<_Row> _backupCandidates(DatabaseExecutor db) async* {
  _Row? cursor;
  while (true) {
    final rows = <_Row>[
      if (cursor != null)
        ...await db.query(
          _candidateTable,
          where: 'report_id = ? AND project_id > ?',
          whereArgs: [cursor['report_id'], cursor['project_id']],
          orderBy: 'project_id',
          limit: _rowBatchSize,
        ),
    ];
    if (rows.length < _rowBatchSize) {
      rows.addAll(
        await db.query(
          _candidateTable,
          where: cursor == null ? null : 'report_id > ?',
          whereArgs: cursor == null ? null : [cursor['report_id']],
          orderBy: 'report_id, project_id',
          limit: _rowBatchSize - rows.length,
        ),
      );
    }
    for (final row in rows) {
      yield row;
    }
    if (rows.length < _rowBatchSize) return;
    cursor = rows.last;
  }
}

final class _BackupWriter {
  _BackupWriter(this._file);

  final RandomAccessFile _file;
  final _buffer = StringBuffer();

  Future<void> write(String chunk) async {
    _buffer.write(chunk);
    if (_buffer.length >= _bufferCodeUnits) await flush();
  }

  Future<void> flush() async {
    if (_buffer.isEmpty) return;
    final value = _buffer.toString();
    _buffer.clear();
    await _file.writeString(value);
  }
}

Future<T> _withStagedBackup<T>(
  DatabaseFactory factory,
  File file,
  Future<T> Function(Database) use,
) async {
  final directory = await Directory.systemTemp.createTemp('granin-import-');
  try {
    final staged = await factory.openDatabase(
      '${directory.path}/staging.sqlite',
      options: OpenDatabaseOptions(
        version: GraninStore.schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = OFF'),
        onCreate: (db, version) =>
            GraninStore._createSchema(db, version, seedCatalog: false),
      ),
    );
    try {
      await staged.transaction((txn) => _stageBackup(txn, file));
      return await use(staged);
    } finally {
      await staged.close();
    }
  } on DatabaseException catch (error) {
    const sqliteFull = 13;
    if (error.getResultCode() != sqliteFull) rethrow;
    throw const FileSystemException(
      'Недостаточно места в хранилище.',
      null,
      OSError('No space left on device', 28),
    );
  } finally {
    await directory.delete(recursive: true);
  }
}

Future<void> _stageBackup(Transaction txn, File file) async {
  await txn.execute('''
    CREATE TABLE $_pendingCandidateTable (
      report_rowid INTEGER NOT NULL,
      project_id TEXT NOT NULL,
      PRIMARY KEY (report_rowid, project_id)
    )
  ''');
  final batch = _BackupBatch(txn, fromFile: true);
  final fields = <String>{};
  FormatException? invalidRow;
  // Candidate IDs can arrive before their report ID in the JSON object.
  var reportRowId = 1;
  await _readBackupJson(
    file,
    onScalar: (key, value) {
      fields.add(key);
      if (key == 'format' && value != _backupFormat) {
        throw const FormatException(
          'Файл не является резервной копией Granin.',
        );
      }
      if (key == 'schemaVersion') {
        if (value is! int) {
          throw const FormatException('В файле указана недопустимая версия.');
        }
        if (value != _backupVersion) throw const UnsupportedBackupVersion();
      }
    },
    onCollection: fields.add,
    onCandidate: (value) async {
      if (invalidRow != null) return;
      try {
        if (value is! String) {
          throw const FormatException(
            'В файле указан недопустимый проект для разбора.',
          );
        }
        await batch.insert(_pendingCandidateTable, {
          'report_rowid': reportRowId,
          'project_id': value,
        });
      } on FormatException catch (error) {
        invalidRow = error;
      }
    },
    onRow: (key, row) async {
      if (invalidRow != null) return;
      try {
        final columns = _backupColumns[key]!;
        final values = <String, Object?>{
          for (final column in columns.entries)
            column.value: _field(row, column.key),
        };
        _validateRow(key, row);
        if (key == 'inbox') {
          if (_field(row, 'candidateIds') is! List<Object?>) {
            throw const FormatException(
              'В файле повреждён список предложенных проектов.',
            );
          }
          values['rowid'] = reportRowId++;
        }
        await batch.insert(_backupTables[key]!, values);
      } on FormatException catch (error) {
        invalidRow = error;
      }
    },
  );
  for (final field in ['format', 'schemaVersion', ..._backupColumns.keys]) {
    if (!fields.contains(field)) _missingField(field);
  }
  if (invalidRow case final error?) throw error;
  await batch.flush();
  await _validateReferencesAndTotals(txn);
}

void _validateRow(String section, _Row row) {
  final id = _text(row, 'id', nonBlank: true);
  switch (section) {
    case 'classes':
      final period = _text(row, 'period');
      if (!ClassPeriod.values.any((option) => option.name == period)) {
        throw const FormatException(
          'В файле указан недопустимый период класса.',
        );
      }
      _number(row, 'minutes', min: 1);
      if (ProjectClass.byId(id) == null) {
        throw const FormatException('В файле указан неизвестный класс.');
      }
    case 'projects':
      _text(row, 'name', nonBlank: true);
      _nullableText(row, 'description');
      _nullableText(row, 'classId');
      _date(row, 'createdOn');
      _nullableDate(row, 'archivedOn');
    case 'entries':
      _text(row, 'projectId');
      _date(row, 'workDate');
      final delta = _number(row, 'deltaMinutes');
      final source = _text(row, 'source');
      if (!TimeSource.values.any((option) => option.name == source)) {
        throw const FormatException(
          'В файле указан неизвестный источник записи.',
        );
      }
      if (delta == 0 || (delta < 0 && source != TimeSource.adjustment.name)) {
        throw const FormatException(
          'В файле указано недопустимое изменение времени.',
        );
      }
    case 'inbox':
      _number(row, 'startedAt', min: -8640000000000000, max: 8640000000000000);
      _date(row, 'localDate');
      _number(row, 'utcOffsetSeconds', min: -86399, max: 86399);
      _text(row, 'transcript', nonBlank: true);
      _nullableDate(row, 'workDate');
      if (row['minutes'] != null) _number(row, 'minutes', min: 1);
      _text(row, 'reason');
  }
}

Future<void> _validateReferencesAndTotals(DatabaseExecutor db) async {
  if ((await db.rawQuery('''
    SELECT 1 FROM projects p LEFT JOIN classes c ON c.id = p.class_id
    WHERE p.class_id IS NOT NULL AND c.id IS NULL LIMIT 1
  ''')).isNotEmpty) {
    throw const FormatException('В файле отсутствует класс проекта.');
  }
  if ((await db.rawQuery('''
    SELECT 1 FROM time_operations t LEFT JOIN projects p ON p.id = t.project_id
    WHERE p.id IS NULL
    UNION ALL
    SELECT 1 FROM $_pendingCandidateTable c LEFT JOIN projects p ON p.id = c.project_id
    WHERE p.id IS NULL LIMIT 1
  ''')).isNotEmpty) {
    throw const FormatException('В файле есть ссылка на отсутствующий проект.');
  }
  if ((await db.rawQuery('''
    SELECT 1 FROM inbox i INNER JOIN time_operations t ON t.id = i.id LIMIT 1
  ''')).isNotEmpty) {
    throw const FormatException('Запись из разбора уже есть в истории.');
  }
  try {
    final rows = await db.rawQuery('''
      SELECT MIN(day_minutes) AS smallest_day, SUM(day_minutes) AS total_minutes
      FROM (
        SELECT SUM(delta) AS day_minutes FROM time_operations
        GROUP BY project_id, work_date
      )
    ''');
    final smallestDay = rows.single['smallest_day'] as int?;
    if (smallestDay != null && smallestDay < 0) {
      throw const FormatException('В файле есть отрицательный итог за день.');
    }
  } on DatabaseException catch (error) {
    if (!error.toString().contains('integer overflow')) rethrow;
    throw const FormatException('Итог времени в файле слишком велик.');
  }
}

Future<void> _replaceBackup(Transaction txn, Database staged) async {
  final reset = txn.batch();
  reset.delete(_candidateTable);
  reset.delete('inbox');
  reset.delete('time_operations');
  reset.delete('projects');
  reset.delete('classes');
  // The bundled catalog supersedes older norms for every supported ID.
  _insertClassCatalog(reset);
  await reset.commit(noResult: true);

  final batch = _BackupBatch(txn);
  for (final table in ['projects', 'time_operations', 'inbox']) {
    await for (final stagedRow in _backupRows(
      staged,
      table,
      limit: table == 'inbox' ? _inboxBatchSize : _rowBatchSize,
    )) {
      final row = _Row.of(stagedRow)..remove('backup_rowid');
      await batch.insert(table, row);
    }
  }
  await _copyStagedCandidates(staged, batch);
  await batch.flush();
}

Future<void> _copyStagedCandidates(Database staged, _BackupBatch batch) async {
  var previousRowId = 0;
  while (true) {
    final candidates = await staged.rawQuery(
      '''
      SELECT c.rowid AS backup_rowid, i.id AS report_id, c.project_id
      FROM $_pendingCandidateTable c JOIN inbox i ON i.rowid = c.report_rowid
      WHERE c.rowid > ? ORDER BY c.rowid LIMIT $_rowBatchSize
    ''',
      [previousRowId],
    );
    for (final candidate in candidates) {
      await batch.insert(_candidateTable, {
        'report_id': candidate['report_id'],
        'project_id': candidate['project_id'],
      });
    }
    if (candidates.length < _rowBatchSize) return;
    previousRowId = candidates.last['backup_rowid']! as int;
  }
}

final class _BackupBatch {
  _BackupBatch(this._db, {this.fromFile = false}) : _pending = _db.batch();

  final DatabaseExecutor _db;
  final bool fromFile;
  Batch _pending;
  var _codeUnits = 0;
  var _count = 0;

  Future<void> insert(String table, _Row values) async {
    _pending.insert(table, values);
    _count++;
    for (final value in values.values) {
      if (value is String) _codeUnits += value.length;
    }
    if (_count >= _rowBatchSize || _codeUnits >= _bufferCodeUnits) {
      await flush();
    }
  }

  Future<void> flush() async {
    if (_count == 0) return;
    try {
      await _pending.commit(noResult: true);
    } on DatabaseException catch (error) {
      if (!fromFile || !error.isUniqueConstraintError()) rethrow;
      throw const FormatException('В файле повторяется идентификатор записи.');
    }
    _pending = _db.batch();
    _count = 0;
    _codeUnits = 0;
  }
}

Never _missingField(String field) =>
    throw FormatException('В файле отсутствует поле «$field».');

Object? _field(_Row row, String field) {
  if (!row.containsKey(field)) _missingField(field);
  return row[field];
}

String _text(_Row row, String field, {bool nonBlank = false}) {
  final value = _field(row, field);
  if (value is! String || (nonBlank && _blankBeforeNull(value))) {
    throw FormatException('В файле недопустимое значение поля «$field».');
  }
  return value;
}

bool _blankBeforeNull(String value) {
  final terminator = value.indexOf('\x00');
  final prefix = terminator < 0 ? value : value.substring(0, terminator);
  return prefix.trim().isEmpty;
}

void _nullableText(_Row row, String field) {
  if (_field(row, field) != null) _text(row, field);
}

int _number(_Row row, String field, {int? min, int? max}) {
  final value = _field(row, field);
  if (value is! int ||
      (min != null && value < min) ||
      (max != null && value > max)) {
    throw FormatException('В файле недопустимое число в поле «$field».');
  }
  return value;
}

void _date(_Row row, String field) {
  final value = _text(row, field);
  try {
    WorkDate.parse(value);
  } on FormatException {
    throw FormatException('В файле недопустимая дата в поле «$field».');
  }
}

void _nullableDate(_Row row, String field) {
  if (_field(row, field) != null) _date(row, field);
}
