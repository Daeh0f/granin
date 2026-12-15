import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _empty = '''
{"format":"granin","schemaVersion":1,"classes":[],"projects":[],
"entries":[],"inbox":[]}
''';

Matcher _formatError(String message) => throwsA(
  isA<FormatException>().having((error) => error.message, 'message', message),
);

void main() {
  setUpAll(sqfliteFfiInit);
  late GraninStore store;

  setUp(() async {
    store = await GraninStore.open(
      factory: databaseFactoryFfiNoIsolate,
      databasePath: inMemoryDatabasePath,
    );
  });

  tearDown(() => store.close());

  test(
    'reads every token across chunks with reordered objects and UTF-8',
    () async {
      final file = _ChunkedFile(r'''
{
  "entries":[
    {"source":"manual","workDate":"2026-03-08","deltaMinutes":35,"projectId":"p","id":"e"},
    {"id":"a","deltaMinutes":-5,"workDate":"2026-03-08","source":"adjustment","projectId":"p"}
  ],
  "unknown":[true, false, null, 0, -0.5E+7, 76.34e-02, {"delimiter": "[\"}]"}],
  "inbox":[{
    "reason":"needs_review","transcript":"На проверку 🤔",
    "localDate":"2026-03-08","startedAt":1772964000000,
    "workDate":null,"utcOffsetSeconds":3600,"minutes":null,
    "candidateIds":["p"],"id":"report"
  }],
  "projects":[{
    "createdOn":"2026-03-08","archivedOn":null,"description":"Строка\n\t\"альфа\"\\\/\uD83C\uDF35",
    "name":"Книги 📚 и \u0410","id":"p","classId":null,"ignored":{"k":[{"v":[]}]} }],
  "format":"granin",
  "classes":[],
  "schemaVersion":1
}
''');
      await store.validateBackupFile(file);
      await store.restoreBackupFile(file);
      final project = (await store.projects()).single;
      expect(project.name, 'Книги 📚 и А');
      expect(project.description, 'Строка\n\t"альфа"\\/🌵');
      expect(await store.dayTotal('p', WorkDate(2026, 3, 8)), 30);
      expect((await store.inbox()).single.candidateIds, ['p']);
    },
  );

  test(
    'skips large unknown values and accepts maximum supported depth',
    () async {
      final ignored = List.filled(80 * 1024, 'я').join();
      final longKey = 'schemaVersion$ignored';
      final longNumber = '9' * (80 * 1024);
      final nesting = '${'[' * 31}"$ignored"${']' * 31}';
      final source = _empty.replaceFirst(
        '"format"',
        '"$longKey":$longNumber,"extra":$nesting,"format"',
      );
      await store.validateBackupFile(_ChunkedFile(source, blockSize: 4096));
    },
  );

  test(
    'rejects excessive nesting and a truncated UTF-8 scalar safely',
    () async {
      final nesting = '${'[' * 32}0${']' * 32}';
      final source = _empty.replaceFirst(
        '"format"',
        '"extra":$nesting,"format"',
      );
      await expectLater(
        store.validateBackupFile(_ChunkedFile(source)),
        _formatError('В файле слишком глубокая вложенность JSON.'),
      );

      final broken = _ChunkedFile.bytes([...utf8.encode('{"x":"'), 0xf0, 0x9f]);
      await expectLater(
        store.validateBackupFile(broken),
        _formatError('Файл содержит повреждённый JSON.'),
      );
    },
  );

  test(
    'rejects incomplete values, malformed tokens and extra documents',
    () async {
      const syntaxError = 'Файл содержит повреждённый JSON.';
      final badSources = [
        '',
        '[',
        '{"format"',
        '{"format":',
        '{"format":"granin',
        r'{"format":"granin\',
        r'{"format":"granin\u02',
        r'{"x":{"y":"\q"}}',
        r'{"x":{"y":"\u01xz"}}',
        '{"x":"literal\tcontrol"}',
        '{"x":01}',
        '{"x":-}',
        '{"x":0.}',
        '{"x":1e+}',
        '{"x":True}',
        '{"x":truefalse}',
        '{"x":[1,]}',
        '{"x":[],}',
        _empty.replaceFirst('"inbox":[]', '"inbox":[null]'),
        _empty.replaceFirst('"projects":[]', '"projects":{}'),
        '$_empty{}',
      ];
      for (final source in badSources) {
        await expectLater(
          store.validateBackupFile(_ChunkedFile(source)),
          _formatError(syntaxError),
          reason: 'Rejected source: ${jsonEncode(source)}',
        );
      }
      expect(store.generation, 0);
    },
  );

  test(
    'rejects duplicate decoded root and row keys before replacement',
    () async {
      await store.saveProject(id: 'old', name: 'Сохранить', create: true);
      for (final source in [
        _empty.replaceFirst('"format"', r'"\u0066ormat":"granin","format"'),
        _empty.replaceFirst('"classes":[]', '"classes":[],"classes":[]'),
        _empty.replaceFirst(
          '"projects":[]',
          r'"projects":[{"id":"p","\u0069d":"p","name":"Проект",'
              r'"description":null,"classId":null,"createdOn":"2026-03-08",'
              r'"archivedOn":null}]',
        ),
        _empty.replaceFirst(
          '"projects":[]',
          '"projects":[{"id":"p","id":"p","name":"Проект",'
              '"description":null,"classId":null,"createdOn":"2026-03-08",'
              '"archivedOn":null}]',
        ),
      ]) {
        for (final blockSize in [1, 64 * 1024]) {
          await expectLater(
            store.restoreBackupFile(_ChunkedFile(source, blockSize: blockSize)),
            _formatError('Файл содержит повреждённый JSON.'),
          );
        }
      }
      expect((await store.projects()).single.id, 'old');
      expect(store.generation, 0);
    },
  );

  test(
    'detects missing schema fields and an unsupported integer version',
    () async {
      final missing = [
        _empty.replaceFirst('"classes":[],', ''),
        _empty.replaceFirst(
          '"projects":[]',
          '"projects":[{"id":"p","name":"Проект","description":null,'
              '"classId":null,"archivedOn":null}]',
        ),
      ];
      for (final source in missing) {
        await expectLater(
          store.validateBackupFile(_ChunkedFile(source)),
          throwsFormatException,
        );
      }
      await expectLater(
        store.validateBackupFile(
          _ChunkedFile(
            _empty.replaceFirst('"schemaVersion":1', '"schemaVersion":2'),
          ),
        ),
        throwsA(isA<UnsupportedBackupVersion>()),
      );
    },
  );
  test('an oversized numeric token cannot stand in for nullable minutes', () async {
    final huge = '9' * (80 * 1024);
    final source = _empty.replaceFirst(
      '"inbox":[]',
      '"inbox":[{"id":"report","reason":"needs_review","transcript":"Проверить",'
          '"localDate":"2026-03-08","startedAt":1772964000000,"workDate":null,'
          '"utcOffsetSeconds":3600,"minutes":$huge,"candidateIds":[]}]',
    );
    await expectLater(
      store.validateBackupFile(_ChunkedFile(source, blockSize: 4096)),
      throwsFormatException,
    );
  });
}

class _ChunkedFile implements File {
  _ChunkedFile(String source, {this.blockSize = 1})
    : bytes = utf8.encode(source);
  _ChunkedFile.bytes(this.bytes) : blockSize = 1;

  final List<int> bytes;
  final int blockSize;

  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    final limit = end ?? bytes.length;
    for (var offset = start ?? 0; offset < limit; offset += blockSize) {
      final next = (offset + blockSize).clamp(offset, limit);
      yield bytes.sublist(offset, next);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
