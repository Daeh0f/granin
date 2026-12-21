import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/main.dart';
import 'package:granin/ui/granin_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _channel = MethodChannel('dev.granin.app/backup_files');
final _day = WorkDate(2026, 3, 8);

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('export reports cancellation, retry and the saved filename', (
    tester,
  ) async {
    final app = await _BackupHarness.open(
      tester,
      seed: (store) =>
          store.saveProject(id: 'local', name: 'Текущая амбиция', create: true),
    );
    var pickerCalls = 0;
    app.mockPicker((call) async {
      expect(call.method, 'save');
      final json = jsonDecode(
        await File(call.arguments as String).readAsString(),
      ) as Map;
      expect(json['format'], 'granin');
      expect(json['schemaVersion'], 1);
      expect(json['projects'], [containsPair('id', 'local')]);
      switch (++pickerCalls) {
        case 1:
          return null;
        case 2:
          throw PlatformException(code: 'write_failed');
        default:
          return 'семейная копия.json';
      }
    });

    await app.openBackups();
    await app.tap(find.text('Сохранить копию'));
    expect(find.byType(Dialog), findsNothing);
    await app.tap(find.text('Сохранить копию'));
    expect(find.text('Копию сохранить не удалось'), findsOneWidget);
    await app.tap(find.text('Выбрать место'));
    expect(find.text('Копия сохранена'), findsOneWidget);
    expect(find.text('семейная копия.json'), findsOneWidget);
    await app.tap(find.text('Готово'));
    expect(find.byType(Dialog), findsNothing);
    expect(pickerCalls, 3);
    app.expectTemporaryFilesRemoved();
  });

  testWidgets('picker and confirmation can be cancelled at large text size', (
    tester,
  ) async {
    final app = await _BackupHarness.open(
      tester,
      size: const Size(320, 570),
      textScale: 1.8,
      seed: (store) =>
          store.saveProject(id: 'local', name: 'Текущая амбиция', create: true),
    );
    final bytes = (await tester.runAsync(() => _snapshot(app.store)))!;
    const name =
        'Моя очень длинная резервная копия, перенос между телефонами.json';
    final picker = Completer<Object?>();
    var pickerCalls = 0;
    app.mockPicker((call) async {
      expect(call.method, 'open');
      if (++pickerCalls == 1) return await picker.future;
      return app.document(bytes, name);
    });

    await app.openBackups();
    final restore = find.text('Восстановить из файла');
    await tester.scrollUntilVisible(restore, 100);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(restore), alignment: 0.5);
    await tester.pumpAndSettle();
    await app.tap(restore, allowBusy: true);
    await app.tap(restore, allowBusy: true);
    expect(pickerCalls, 1);
    picker.complete();
    await app.settle();
    expect(find.byType(Dialog), findsNothing);

    await app.tap(restore);
    expect(find.text('Заменить текущие данные?'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(find.bySemanticsLabel(name), findsOneWidget);
    } finally {
      semantics.dispose();
    }
    final filename = tester.widget<Text>(find.text(name));
    expect(filename.maxLines, 1);
    expect(filename.overflow, TextOverflow.ellipsis);
    final dialog = tester.getRect(find.byType(Dialog));
    expect(dialog.width, lessThanOrEqualTo(320));
    expect(dialog.height, lessThanOrEqualTo(570));
    await tester.binding.handlePopRoute();
    await app.settle();
    expect(find.byType(Dialog), findsNothing);

    await app.tap(restore);
    final cancel = find.text('Отмена');
    await tester.ensureVisible(cancel);
    await app.tap(cancel);
    expect(find.byType(Dialog), findsNothing);
    expect(app.store.generation, 0);
    expect(await tester.runAsync(() => _snapshot(app.store)), bytes);
    app.expectTemporaryFilesRemoved();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'restore replaces projects and history without carrying over the inbox',
    (tester) async {
      final app = await _BackupHarness.open(
        tester,
        seed: (store) => store.saveProject(
          id: 'local',
          name: 'Текущая амбиция',
          create: true,
        ),
      );
      final snapshot = (await tester.runAsync(_restoredSnapshot))!;
      app.mockPicker((call) async {
        expect(call.method, 'open');
        return app.document(snapshot, 'перенос.json');
      });

      await app.openBackups();
      await app.tap(find.text('Восстановить из файла'));
      expect(find.text('перенос.json'), findsOneWidget);
      app.expectTemporaryFilesRemoved();
      expect(app.store.generation, 0);
      await app.tap(find.text('Заменить данные'));
      expect(find.text('Данные восстановлены'), findsOneWidget);
      expect(find.text('перенос.json'), findsOneWidget);
      await app.tap(find.text('К амбициям'));
      expect(find.text('Текущая амбиция'), findsNothing);
      expect(find.text('Восстановленная амбиция'), findsOneWidget);
      expect(find.text('35 мин'), findsWidgets);

      await app.tap(find.text('Восстановленная амбиция'));
      expect(find.text('Вс, 8 марта'), findsOneWidget);
      await app.tap(find.byTooltip('Назад'));
      await app.tap(find.text('Архив'));
      expect(find.text('Архивная копия'), findsOneWidget);
      await app.tap(find.text('Разбор'));
      expect(find.text('Нет записей для разбора'), findsOneWidget);

      await app.tap(find.text('Амбиции'));
      await app.openBackups();
      await app.tap(find.text('Восстановить из файла'));
      await app.tap(find.text('Заменить данные'));
      await app.tap(find.text('К амбициям'));
      expect(find.text('Восстановленная амбиция'), findsOneWidget);
      expect(app.store.generation, 2);
      expect(await tester.runAsync(() => _snapshot(app.store)), snapshot);
      app.expectTemporaryFilesRemoved();
    },
  );

  testWidgets(
    'unreadable, malformed and unsupported copies stop before confirmation',
    (tester) async {
      final app = await _BackupHarness.open(tester);
      final before = (await tester.runAsync(() => _snapshot(app.store)))!;
      var pickerCalls = 0;
      app.mockPicker((call) async {
        expect(call.method, 'open');
        switch (++pickerCalls) {
          case 1:
            throw PlatformException(code: 'no_space');
          case 2:
            return app.document(Uint8List.fromList(utf8.encode('{')));
          default:
            return app.document(
              Uint8List.fromList(
                utf8.encode('{"format":"granin","schemaVersion":999}'),
              ),
            );
        }
      });

      await app.openBackups();
      await app.tap(find.text('Восстановить из файла'));
      expect(find.text('Файл не удалось прочитать'), findsOneWidget);
      expect(
        find.text(
          'Недостаточно места для чтения копии. Текущие данные сохранены.',
        ),
        findsOneWidget,
      );
      await app.tap(find.text('Выбрать файл'));
      expect(find.text('Файл не удалось прочитать'), findsOneWidget);
      expect(
        find.text('Файл содержит повреждённый JSON. Текущие данные сохранены.'),
        findsOneWidget,
      );
      await app.tap(find.text('Выбрать файл'));
      expect(find.text('Версия копии не поддерживается'), findsOneWidget);
      expect(find.text('Заменить данные'), findsNothing);
      await app.tap(find.text('Закрыть'));
      expect(await tester.runAsync(() => _snapshot(app.store)), before);
      expect(app.store.generation, 0);
      app.expectTemporaryFilesRemoved();
    },
  );

  testWidgets(
    'legacy inbox stops before replacement even when it arrives in chunks',
    (tester) async {
      final app = await _BackupHarness.open(tester);
      final before = (await tester.runAsync(() => _snapshot(app.store)))!;
      final legacy = jsonDecode(utf8.decode(before)) as Map;
      legacy['inbox'] = [
        {'transcript': 'Старая расшифровка'},
      ];
      app.mockPicker((call) async {
        expect(call.method, 'open');
        return app.document(
          Uint8List.fromList(utf8.encode(jsonEncode(legacy))),
        );
      });
      await app.openBackups();
      await app.tap(find.text('Восстановить из файла'));
      expect(
        find.textContaining('В копии есть сохранённые записи для разбора.'),
        findsOneWidget,
      );
      expect(find.text('Заменить данные'), findsNothing);
      expect(find.text('Старая расшифровка'), findsNothing);
      expect(await tester.runAsync(() => _snapshot(app.store)), before);
      expect(app.store.generation, 0);
      app.expectTemporaryFilesRemoved();
    },
  );

  testWidgets('a failed restore keeps the old list and can be retried', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('granin-backup-ui-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/test.sqlite';
    final app = await _BackupHarness.open(
      tester,
      databasePath: path,
      seed: (store) =>
          store.saveProject(id: 'local', name: 'Текущая амбиция', create: true),
    );
    final before = (await tester.runAsync(() => _snapshot(app.store)))!;
    final incoming = (await tester.runAsync(_restoredSnapshot))!;
    final connection = (await tester.runAsync(
      () => databaseFactoryFfiNoIsolate.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      ),
    ))!;
    addTearDown(connection.close);
    await tester.runAsync(
      () => connection.execute("""
        CREATE TRIGGER interrupt_replacement BEFORE INSERT ON projects
        WHEN NEW.id = 'archived'
        BEGIN SELECT RAISE(ABORT, 'Injected write fault'); END
      """),
    );
    app.mockPicker((_) async => app.document(incoming));

    await app.openBackups();
    await app.tap(find.text('Восстановить из файла'));
    await app.tap(find.text('Заменить данные'));
    expect(find.text('Данные восстановить не удалось'), findsOneWidget);
    expect(await tester.runAsync(() => _snapshot(app.store)), before);
    expect(app.store.generation, 0);

    await tester.runAsync(
      () => connection.execute('DROP TRIGGER interrupt_replacement'),
    );
    await app.tap(find.text('Выбрать файл'));
    await app.tap(find.text('Заменить данные'));
    await app.tap(find.text('К амбициям'));
    expect(find.text('Восстановленная амбиция'), findsOneWidget);
    expect(find.text('Текущая амбиция'), findsNothing);
    app.expectTemporaryFilesRemoved();
  });

  testWidgets('restoration invalidates open project and time drafts', (
    tester,
  ) async {
    final app = await _BackupHarness.open(
      tester,
      seed: (store) => store.saveProject(
        id: 'shared',
        name: 'Амбиция из копии',
        create: true,
      ),
    );
    final snapshot = (await tester.runAsync(() => _snapshot(app.store)))!;
    final restoreFile = app.stage()..writeAsBytesSync(snapshot);
    await app.tap(find.text('Амбиция из копии'));

    await app.tap(find.bySemanticsLabel('Редактировать'));
    await tester.enterText(find.byType(TextField).first, 'Устаревший черновик');
    await tester.runAsync(() => app.store.restoreBackupFile(restoreFile));
    await app.tap(find.text('Сохранить'));
    expect(find.text('Устаревший черновик'), findsNothing);
    final project = await tester.runAsync(() => app.store.project('shared'));
    expect(project?.name, 'Амбиция из копии');

    await app.tap(find.byTooltip('Добавить время'));
    await app.tap(find.byKey(const ValueKey('2026-03-08')));
    await app.tap(find.text('+5 мин'));
    await tester.runAsync(() => app.store.restoreBackupFile(restoreFile));
    await app.tap(find.text('Подтвердить'));
    expect(find.text('+5 мин'), findsNothing);
    expect(await tester.runAsync(() => app.store.dayTotal('shared', _day)), 0);
  });
}

Future<Uint8List> _snapshot(GraninStore store) async {
  final scratch = Directory.systemTemp.createTempSync('granin-snapshot-ui-');
  try {
    final file = File('${scratch.path}/snapshot.json');
    await store.exportBackupFile(file);
    return await file.readAsBytes();
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

Future<Uint8List> _restoredSnapshot() async {
  final directory = Directory.systemTemp.createTempSync('granin-source-ui-');
  final store = await GraninStore.open(
    factory: databaseFactoryFfiNoIsolate,
    databasePath: '${directory.path}/source.sqlite',
    clock: () => DateTime(2026, 3, 8, 14),
  );
  try {
    await store.saveProject(
      id: 'restored',
      name: 'Восстановленная амбиция',
      classId: 'week-60',
      create: true,
    );
    await store.saveProject(
      id: 'archived',
      name: 'Архивная копия',
      create: true,
    );
    await store.archiveProject('archived');
    await store.recordTime(
      TimeOperation(
        id: 'entry',
        projectId: 'restored',
        date: _day,
        minutes: 35,
        source: TimeSource.manual,
      ),
    );
    await store.enqueue(
      InboxReport(
        id: 'inbox-report',
        startedAt: DateTime.utc(2026, 3, 8, 12),
        localDate: _day,
        timeZoneOffset: Duration.zero,
        transcript: 'Проверить время',
        reason: 'needs_review',
      ),
    );
    return await _snapshot(store);
  } finally {
    await store.close();
    directory.deleteSync(recursive: true);
  }
}

class _BackupHarness {
  _BackupHarness(this.tester, this.store, this.scratch);

  final WidgetTester tester;
  final GraninStore store;
  final Directory scratch;
  final stagedFiles = <File>[];
  final _documents = <String, (Uint8List, int)>{};
  var _sourceCounter = 0;

  static Future<_BackupHarness> open(
    WidgetTester tester, {
    Size size = const Size(393, 852),
    double textScale = 1,
    String databasePath = inMemoryDatabasePath,
    Future<void> Function(GraninStore)? seed,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = (await tester.runAsync(
      () => GraninStore.open(
        factory: databaseFactoryFfiNoIsolate,
        databasePath: databasePath,
        clock: () => DateTime(2026, 3, 8, 14),
      ),
    ))!;
    addTearDown(store.close);
    if (seed != null) await tester.runAsync(() => seed(store));

    final scratch = Directory.systemTemp.createTempSync(
      'granin-backup-picker-',
    );
    addTearDown(() => scratch.deleteSync(recursive: true));
    final harness = _BackupHarness(tester, store, scratch);
    addTearDown(() => harness.mockPicker(null));
    const diagnostics = MethodChannel(
      'dev.granin.app/auto_tracking_diagnostics',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(diagnostics, (call) async {
      expect(call.method, anyOf('getState', 'clear'));
      return {'enabled': false, 'generation': 'disabled'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(diagnostics, null));
    await tester.pumpWidget(GraninApp(database: Future.value(store)));
    await harness.settle();
    return harness;
  }

  void mockPicker(Future<Object?> Function(MethodCall)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _channel,
          handler == null
              ? null
              : (call) async {
                  if (call.method == 'createTemporaryFile') {
                    expect(call.arguments, isNull);
                    return stage().path;
                  }
                  if (call.method == 'read') {
                    final id = call.arguments as String;
                    final (bytes, offset) = _documents[id]!;
                    if (offset >= bytes.length) return null;
                    final end = (offset + 7).clamp(0, bytes.length);
                    _documents[id] = (bytes, end);
                    return Uint8List.sublistView(bytes, offset, end);
                  }
                  if (call.method == 'close') {
                    expect(
                      _documents.remove(call.arguments as String),
                      isNotNull,
                    );
                    return null;
                  }
                  return await handler(call);
                },
        );
  }

  File stage() {
    final file = File('${scratch.path}/backup-${stagedFiles.length}.json');
    file.createSync();
    stagedFiles.add(file);
    return file;
  }

  Map<String, Object> document(Uint8List bytes, [String name = 'копия.json']) {
    final id = 'mock-source-${_sourceCounter++}';
    _documents[id] = (bytes, 0);
    return {'sourceId': id, 'displayName': name};
  }

  void expectTemporaryFilesRemoved() {
    expect(_documents, isEmpty);
    expect(stagedFiles.where((file) => file.existsSync()), isEmpty);
  }

  Future<void> tap(Finder finder, {bool allowBusy = false}) async {
    await tester.runAsync(() => tester.tap(finder));
    await settle(allowBusy: allowBusy);
  }

  Future<void> settle({bool allowBusy = false}) async {
    await tester.runAsync(() async {
      final timeout = Stopwatch()..start();
      for (var index = 0; ; index++) {
        await store.projects();
        await tester.pump(const Duration(milliseconds: 350));
        final working = tester
            .widgetList<GraninPage>(find.byType(GraninPage))
            .any((page) => !page.canPop);
        final dialogOpen = find.byType(Dialog).evaluate().isNotEmpty;
        if (index >= 3 && (allowBusy || !working || dialogOpen)) return;
        if (timeout.elapsed > const Duration(seconds: 5)) {
          throw StateError('The backup screen did not finish its operation');
        }
        await Future<void>.delayed(const Duration(milliseconds: 8));
      }
    });
    await tester.pumpAndSettle();
  }

  Future<void> openBackups() async {
    await tap(find.byTooltip('Настройки'));
    await tap(find.text('Резервные копии'));
  }
}
