import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('project management and manual work history', (tester) async {
    final store = await _open(tester);
    final text = find.text;
    final date = find.byKey(const ValueKey('2026-03-08'));
    final dateLabel = text('Вс, 8 марта');

    expect(text('Пока нет проектов'), findsOneWidget);
    await _tap(tester, store, text('Новый проект'));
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
    final delete = text('Удалить проект');
    await tester.ensureVisible(delete);
    await _tap(tester, store, delete);
    expect(text('Удалить проект?'), findsOneWidget);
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

    await _tap(tester, store, find.text('Чтение на иностранном языке'));
      await tester.scrollUntilVisible(find.text('Вс, 8 марта'), 140);
    await _tap(tester, store, find.text('Вс, 8 марта'));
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
    await tester.scrollUntilVisible(find.text('Вс, 8 марта'), 140);
    expect(find.text('Вс, 8 марта'), findsOneWidget);
    expect(find.text('0 мин'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}

String _visibleText(WidgetTester tester) =>
    tester.widgetList<Text>(find.byType(Text)).map((item) => item.data).join(' | ');

Future<GraninStore> _open(
  WidgetTester tester, {
  Size size = const Size(393, 852),
  double textScale = 1,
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
      clock: () => DateTime(2026, 3, 8, 14),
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
