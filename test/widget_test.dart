import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/main.dart';
import 'package:granin/ui/granin_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('project management and manual work history', (tester) async {
    final store = await _open(tester);
    final text = find.text;
    final date = find.byKey(const ValueKey('2026-03-08'));
    final dateLabel = text('Вс, 8 марта');

    expect(text('Пока нет амбиций'), findsOneWidget);
    await _tap(tester, store, text('Новая амбиция'));
    expect(tester.widget<FilledButton>(_button('Сохранить')).onPressed, isNull);
    await tester.enterText(find.byType(TextField).first, '  Granin  ');
    await tester.enterText(find.byType(TextField).last, '   Учёт времени  ');
    await _tap(tester, store, text('Без класса'));
    final semantics = tester.ensureSemantics();
    final classLabel = find.bySemanticsLabel('10 мин в день');
    expect(classLabel, findsOneWidget);
    await _tap(tester, store, classLabel);
    semantics.dispose();
    await _tap(tester, store, text('Сохранить'));
    final project = (await tester.runAsync(store.projects))!.single;
    expect(project.name, 'Granin');
    expect(project.description, 'Учёт времени');
    expect(project.classId, 'day-10');

    await _tap(tester, store, text('Granin'));
    expect(
      text('Записей пока нет.\nДобавьте время кнопкой «+».'),
      findsOneWidget,
    );
    for (var operation = 0; operation < 2; operation++) {
      await _tap(tester, store, find.byTooltip('Добавить время'));
      expect(text('Март 2026'), findsOneWidget);
      final next = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Следующий месяц',
      );
      expect(tester.widget<IconButton>(next).onPressed, isNull);
      await _tap(tester, store, date);
      expect(text('Добавить время'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(_button('Подтвердить')).onPressed,
        isNull,
      );
      for (var step = 0; step < 3; step++) {
        await tester.tap(text('+5 мин'));
        await tester.pump();
      }
      await _tap(tester, store, text('Подтвердить'));
    }
    expect(dateLabel, findsOneWidget);
    final tracked = (await tester.runAsync(() => store.history(project.id)))!;
    expect(tracked.map((day) => day.minutes), [30]);
    expect(text('30 мин'), findsNWidgets(2), reason: _visibleText(tester));

    await _tap(tester, store, dateLabel);
    for (var step = 0; step < 6; step++) {
      await tester.tap(_stepButton('−5 мин'));
      await tester.pump();
    }
    expect(
      tester
          .widget<TextButton>(
            find.ancestor(
              of: text('−5 мин'),
              matching: find.byType(TextButton),
            ),
          )
          .onPressed,
      isNull,
    );
    await _tap(tester, store, text('Подтвердить'));
    expect(dateLabel, findsOneWidget);
    expect(text('0 мин'), findsNWidgets(2));

    await _tap(tester, store, find.bySemanticsLabel('Редактировать'));
    await tester.enterText(find.byType(TextField).first, 'Чтение');
    await _tap(tester, store, text('Сохранить'));
    expect(text('Чтение'), findsOneWidget);
    expect(dateLabel, findsOneWidget);

    await _tap(tester, store, find.bySemanticsLabel('Редактировать'));
    final delete = text('Удалить амбицию');
    await tester.ensureVisible(delete);
    await _tap(tester, store, delete);
    expect(text('Удалить амбицию?'), findsOneWidget);
    await _tap(tester, store, text('Отмена'));
    await tester.ensureVisible(text('Архивировать'));
    await _tap(tester, store, text('Архивировать'));
    expect(text('В архиве с 8 марта'), findsOneWidget);
    await _tap(tester, store, text('Чтение'));
    expect(text('В архиве'), findsOneWidget);
    expect(dateLabel, findsOneWidget);
    expect(find.byTooltip('Добавить время'), findsNothing);
    expect(find.bySemanticsLabel('Редактировать'), findsNothing);
    await _tap(tester, store, dateLabel);
    expect(text('Изменить время'), findsNothing);
    await _tap(tester, store, find.byTooltip('Назад'));
    expect(text('В архиве с 8 марта'), findsOneWidget);
  });

  testWidgets('active rows refresh order and goal state after a period ends', (
    tester,
  ) async {
    var now = DateTime(2026, 3, 1, 14);
    final store = await _open(
      tester,
      clock: () => now,
      seed: (store) async {
        for (final (id, name, classId) in [
          ('monthly', 'Английский', 'month-60'),
          ('bike', 'Велосипед', null),
          ('urgent', 'Чтение', 'day-10'),
          ('archived-first', 'Рисование', 'day-10'),
          ('archived-second', 'Плавание', 'week-15'),
        ]) {
          await store.saveProject(
            id: id,
            name: name,
            classId: classId,
            create: true,
          );
        }
        for (final (id, minutes) in [('monthly', 60), ('archived-first', 10)]) {
          await store.recordTime(
            TimeOperation(
              id: 'time-$id',
              projectId: id,
              date: store.today,
              minutes: minutes,
              source: TimeSource.manual,
            ),
          );
        }
        await store.archiveProject('archived-second');
        await store.archiveProject('archived-first');
        now = DateTime(2026, 3, 8, 14);
      },
    );
    final semantics = tester.ensureSemantics();
    final reading = find.text('Чтение');
    final bike = find.text('Велосипед');
    final english = find.text('Английский');
    final completed = find.bySemanticsLabel(
      'Английский. 1 ч в месяц. За неделю 0 мин. Цель выполнена',
    );
    expect(tester.getTopLeft(reading).dy, lessThan(tester.getTopLeft(bike).dy));
    expect(tester.getTopLeft(bike).dy, lessThan(tester.getTopLeft(english).dy));
    expect(_textColor(tester, bike), GraninColors.text);
    expect(_textColor(tester, english), const Color(0xFF526054));
    expect(completed, findsOneWidget);

    await _tap(tester, store, find.text('Архив'));
    final drawing = find.text('Рисование');
    final swimming = find.text('Плавание');
    expect(
      tester.getTopLeft(drawing).dy,
      lessThan(tester.getTopLeft(swimming).dy),
    );
    expect(_textColor(tester, drawing), GraninColors.text);
    expect(find.bySemanticsLabel(RegExp('Цель выполнена')), findsNothing);
    await _tap(tester, store, find.text('Активные'));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = DateTime(2026, 4, 1, 14);
    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await _settle(tester, store);
    expect(_textColor(tester, english), GraninColors.text);
    expect(completed, findsNothing);
    expect(tester.getTopLeft(english).dy, lessThan(tester.getTopLeft(bike).dy));
    semantics.dispose();
  });

  testWidgets('removing the class restores the regular project row', (
    tester,
  ) async {
    final store = await _open(
      tester,
      seed: (store) async {
        await store.saveProject(
          id: 'english',
          name: 'Английский',
          classId: 'day-10',
          create: true,
        );
        await store.recordTime(
          TimeOperation(
            id: 'lesson',
            projectId: 'english',
            date: store.today,
            minutes: 10,
            source: TimeSource.manual,
          ),
        );
      },
    );
    final semantics = tester.ensureSemantics();
    final completed = find.bySemanticsLabel(
      'Английский. 10 мин в день. За неделю 10 мин. Цель выполнена',
    );
    expect(completed, findsOneWidget);
    await _tap(tester, store, completed);
    await _tap(tester, store, find.bySemanticsLabel('Редактировать'));
    await _tap(tester, store, find.text('10 мин в день'));
    await _tap(tester, store, find.bySemanticsLabel('Без класса'));
    await _tap(tester, store, find.text('Сохранить'));
    await _tap(tester, store, find.byTooltip('Назад'));

    expect(_textColor(tester, find.text('Английский')), GraninColors.text);
    expect(completed, findsNothing);
    expect(
      find.bySemanticsLabel('Английский. За неделю 10 мин'),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('narrow screen, large text and non-multiple time correction', (
    tester,
  ) async {
    final date = WorkDate(2026, 3, 8);
    final store = await _open(
      tester,
      size: const Size(320, 720),
      textScale: 1.8,
      seed: (store) async {
        await store.saveProject(
          id: 'test',
          name: 'Чтение на иностранном языке',
          classId: 'day-10',
          create: true,
        );
        await store.enqueue(
          InboxReport(
            id: 'report',
            startedAt: DateTime.utc(2026, 3, 8, 12),
            localDate: date,
            timeZoneOffset: Duration.zero,
            transcript: 'Двенадцать минут чтения',
            reason: 'needs_review',
          ),
        );
        await store.completeReport(
          TimeOperation(
            id: 'report',
            projectId: 'test',
            date: date,
            minutes: 12,
            source: TimeSource.review,
          ),
        );
      },
    );

    final semantics = tester.ensureSemantics();
    final project = find.text('Чтение на иностранном языке');
    final completed = find.bySemanticsLabel(
      'Чтение на иностранном языке. 10 мин в день. За неделю 12 мин. Цель выполнена',
    );
    final day = find.text('Вс, 8 марта');
    final verticalScroll = find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(project, 140, scrollable: verticalScroll);
    expect(_textColor(tester, project), const Color(0xFF526054));
    expect(completed, findsOneWidget);
    await _tap(tester, store, project);
    final history = find.byKey(const PageStorageKey('project-history'));
    await tester.scrollUntilVisible(
      day,
      140,
      scrollable: find.descendant(of: history, matching: verticalScroll),
    );
    await tester.pumpAndSettle();
    await _tap(tester, store, day);
    final decrement = _stepButton('−5 мин');
    await tester.scrollUntilVisible(find.text('Итог за день'), 100);
    for (final total in ['7 мин', '2 мин', '0 мин']) {
      await tester.ensureVisible(decrement);
      await _tap(tester, store, decrement);
      final value = find.text(total);
      await tester.ensureVisible(value.last);
      expect(value, findsWidgets);
      expect(tester.takeException(), isNull);
    }
    await _tap(tester, store, find.text('Подтвердить'));
    await tester.scrollUntilVisible(day, 140, scrollable: verticalScroll);
    expect(day, findsOneWidget);
    expect(find.text('0 мин'), findsWidgets);
    final tracked = await tester.runAsync(() => store.history('test'));
    expect(tracked!.single.minutes, 0);
    await _tap(tester, store, find.byTooltip('Назад'));
    await tester.scrollUntilVisible(project, 140, scrollable: verticalScroll);
    expect(_textColor(tester, project), GraninColors.text);
    expect(find.bySemanticsLabel(RegExp('Цель выполнена')), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}

Color? _textColor(WidgetTester tester, Finder finder) =>
    tester.widget<Text>(finder).style?.color;

String _visibleText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((item) => item.data)
    .join(' | ');

Future<GraninStore> _open(
  WidgetTester tester, {
  Size size = const Size(393, 852),
  double textScale = 1,
  DateTime Function()? clock,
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
      databasePath: inMemoryDatabasePath,
      clock: clock ?? () => DateTime(2026, 3, 8, 14),
    ),
  ))!;
  addTearDown(store.close);
  if (seed != null) await tester.runAsync(() => seed(store));
  await tester.pumpWidget(GraninApp(database: Future.value(store)));
  await _settle(tester, store);
  return store;
}

Finder _button(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(FilledButton));

Finder _stepButton(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(TextButton));

Future<void> _tap(WidgetTester tester, GraninStore store, Finder finder) async {
  await tester.runAsync(() => tester.tap(finder));
  await _settle(tester, store);
}

Future<void> _settle(WidgetTester tester, GraninStore store) async {
  await tester.runAsync(() async {
    // Let SQLite and the futures it unblocks finish while fake frame time is paused.
    for (var i = 0; i < 4; i++) {
      await store.projects();
      await tester.pump(const Duration(milliseconds: 350));
    }
  });
  await tester.pumpAndSettle();
}
