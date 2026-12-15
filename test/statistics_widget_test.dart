import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/ui/granin_theme.dart';
import 'package:granin/ui/project_history.dart';
import 'package:granin/ui/statistics_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets(
    'monthly statistics drills down to exact dates and updates after editing',
    (tester) async {
      final store = await _open(tester);
      await _show(tester, store, StatisticsScreen(store: store));
      final semantics = tester.ensureSemantics();

      expect(find.text('Март 2026'), findsOneWidget);
      expect(find.text('9–15 марта · 55%'), findsOneWidget);
      final week = find.bySemanticsLabel(
        RegExp(r'^9–15 марта 2026\. Факт 3 ч 30 мин.*Открыть вклад проектов$'),
      );
      await _tap(tester, store, week);
      expect(find.text('Вклад проектов'), findsOneWidget);
      expect(find.text('55%'), findsOneWidget);
      expect(find.text('3 ч из 5 ч 30 мин'), findsOneWidget);
      expect(find.text('Общий факт · 3 ч 30 мин'), findsOneWidget);
      expect(find.text('Факт 20 мин · Без класса'), findsOneWidget);
      final next = find.widgetWithText(OutlinedButton, 'Следующий');
      expect(tester.widget<OutlinedButton>(next).onPressed, isNull);
      await _tap(tester, store, find.text('Предыдущий'));
      expect(find.text('2–8 марта 2026'), findsOneWidget);
      await _tap(tester, store, next);
      expect(find.text('9–15 марта 2026'), findsOneWidget);

      await _tap(tester, store, find.text('Открыть Granin'));
      expect(find.text('Записи проекта'), findsOneWidget);
      expect(find.text('2 ч учтено · ориентир 4 ч 30 мин'), findsOneWidget);
      expect(find.text('Сб, 14 марта'), findsOneWidget);
      expect(find.text('Ср, 11 марта'), findsOneWidget);
      expect(find.text('Пн, 9 марта'), findsOneWidget);
      expect(find.text('Вс, 8 марта'), findsNothing);
      await _tap(tester, store, find.byTooltip('Добавить время'));
      expect(
        tester
            .widget<TextButton>(find.byKey(const ValueKey('2026-03-08')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const ValueKey('2026-03-09')))
            .onPressed,
        isNotNull,
      );
      await _tap(tester, store, find.byTooltip('Назад'));
      await _tap(tester, store, find.text('Сб, 14 марта'));
      await tester.tap(find.text('+5 мин'));
      await tester.pump();
      await _tap(tester, store, find.text('Подтвердить'));
      expect(
        find.text('2 ч 5 мин учтено · ориентир 4 ч 30 мин'),
        findsOneWidget,
        reason: _visibleText(tester),
      );
      await _tap(tester, store, find.byTooltip('Назад'));
      expect(find.text('56%'), findsOneWidget);
      await _tap(tester, store, find.byTooltip('Назад'));
      expect(find.text('9–15 марта · 56%'), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'narrow project chart keeps 48 dp targets and scale after return',
    (tester) async {
      final store = await _open(
        tester,
        size: const Size(320, 720),
        textScale: 1.8,
      );
      final project = (await tester.runAsync(() => store.project('granin')))!;
      await _show(
        tester,
        store,
        ProjectHistory(store: store, project: project),
      );
      final semantics = tester.ensureSemantics();

      await _tap(tester, store, find.text('Год'));
      await tester.scrollUntilVisible(
        find.text('2026 год'),
        200,
        scrollable: find
            .byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            )
            .first,
      );
      final chart = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      );
      expect(chart, findsOneWidget, reason: _visibleText(tester));
      await tester.ensureVisible(chart);
      await tester.pump();
      await tester.drag(chart.hitTestable(), const Offset(-95, 0));
      await _settle(tester, store);
      final march = find.bySemanticsLabel(
        RegExp(r'^1–15 марта 2026\. Факт.*Открыть записи проекта$'),
      );
      expect(tester.getSize(march).width, greaterThanOrEqualTo(48));
      await _tap(tester, store, march.hitTestable());
      expect(find.text('Записи проекта'), findsOneWidget);
      expect(find.text('1–15 марта'), findsOneWidget);
      await _tap(tester, store, find.byTooltip('Назад'));
      expect(find.text('2026 год'), findsOneWidget);
      expect(march.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'a new empty project uses the empty design until history exists',
    (tester) async {
      final store = await _open(tester);
      final project = (await tester.runAsync(() async {
        await store.saveProject(id: 'reading', name: 'Чтение', create: true);
        return store.project('reading');
      }))!;
      await _show(
        tester,
        store,
        ProjectHistory(store: store, project: project),
      );
      expect(find.text('Последние даты'), findsOneWidget);
      expect(find.text('Месяц'), findsNothing);
      expect(find.byTooltip('Редактировать'), findsOneWidget);
      expect(find.byTooltip('Добавить время'), findsOneWidget);

      await tester.runAsync(
        () => store.recordTime(
          TimeOperation(
            id: 'previous-week',
            projectId: 'reading',
            date: WorkDate(2026, 3, 8),
            minutes: 25,
            source: TimeSource.manual,
          ),
        ),
      );
      await _show(
        tester,
        store,
        ProjectHistory(key: UniqueKey(), store: store, project: project),
      );
      expect(find.text('Месяц'), findsOneWidget);
      await _tap(tester, store, find.text('Месяц'));
      expect(find.text('Вс, 8 марта'), findsOneWidget);
    },
  );

  testWidgets('archived project period and interval history stay read-only', (
    tester,
  ) async {
    final store = await _open(tester);
    await tester.runAsync(() => store.archiveProject('granin'));
    final project = (await tester.runAsync(() => store.project('granin')))!;
    await _show(tester, store, ProjectHistory(store: store, project: project));
    final semantics = tester.ensureSemantics();

    expect(find.text('В архиве'), findsOneWidget);
    expect(find.byTooltip('Добавить время'), findsNothing);
    await _tap(tester, store, find.byTooltip('Выбрать период'));
    await _tap(tester, store, find.text('Месяц'));
    final week = find.bySemanticsLabel(
      RegExp(r'^9–15 марта 2026\. Факт 2 ч.*Открыть записи проекта$'),
    );
    await _tap(tester, store, week);
    expect(find.text('Записи проекта'), findsOneWidget);
    expect(find.byTooltip('Добавить время'), findsNothing);
    await _tap(tester, store, find.text('Сб, 14 марта'));
    expect(find.text('Изменить время'), findsNothing);
    await _tap(tester, store, find.byTooltip('Назад'));
    await _tap(tester, store, find.text('Все записи'));
    expect(find.text('Все даты'), findsOneWidget);
    expect(find.text('Вт, 30 декабря 2025'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('one Monday session can close the full weekly goal', (
    tester,
  ) async {
    final store = await _open(
      tester,
      projects: {'Granin': 'week-270'},
      sessions: [('Granin', 2, 270)],
      asOfDay: 2,
    );
    final project = (await tester.runAsync(() => store.project('Granin')))!;
    await _show(tester, store, ProjectHistory(store: store, project: project));
    final semantics = tester.ensureSemantics();

    expect(find.text('Факт за неделю'), findsOneWidget);
    expect(find.text('Цель недели'), findsOneWidget);
    expect(find.text('4 ч 30 мин из 4 ч 30 мин · 100%'), findsOneWidget);
    expect(find.text('Цель'), findsNothing);
    expect(find.text('Вт'), findsOneWidget);
    expect(find.text('Вс'), findsOneWidget);
    await _tap(
      tester,
      store,
      find.bySemanticsLabel(
        '2 марта 2026. Факт 4 ч 30 мин. Открыть записи проекта',
      ),
    );
    expect(find.text('4 ч 30 мин учтено'), findsOneWidget);
    await _tap(tester, store, find.byTooltip('Назад'));

    await _tap(tester, store, find.text('Месяц'));
    expect(find.text('4 ч 30 мин из 4 ч 30 мин · 100%'), findsOneWidget);
    expect(find.text('Цель'), findsOneWidget);
    await _tap(
      tester,
      store,
      find.bySemanticsLabel(
        '2 марта 2026. Факт 4 ч 30 мин. Ориентир 4 ч 30 мин. Открыть записи проекта',
      ),
    );
    expect(find.text('2 марта'), findsOneWidget);
    expect(
      find.text('4 ч 30 мин учтено · ориентир 4 ч 30 мин'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('monthly goal shows fact in weekly columns and contributions', (
    tester,
  ) async {
    final store = await _open(
      tester,
      size: const Size(320, 570),
      textScale: 1.8,
      projects: {'Чтение': 'month-60'},
      sessions: [('Чтение', 14, 75)],
    );
    final project = (await tester.runAsync(() => store.project('Чтение')))!;
    await _show(tester, store, ProjectHistory(store: store, project: project));
    await _tap(tester, store, find.text('Месяц'));
    expect(find.text('Факт за месяц'), findsOneWidget);
    expect(find.text('Цель месяца'), findsOneWidget);
    expect(find.text('1–31 марта'), findsOneWidget);
    expect(find.text('1 ч из 1 ч · 100%'), findsOneWidget);
    expect(find.text('Цель'), findsNothing);

    await _show(tester, store, StatisticsScreen(store: store));
    final semantics = tester.ensureSemantics();
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('1 ч из 1 ч'), findsOneWidget);
    expect(find.text('Общий факт · 1 ч 15 мин'), findsOneWidget);
    expect(find.text('Факт, мин'), findsOneWidget);
    expect(find.text('Самое низкое выполнение'), findsNothing);
    await _tapVisible(
      tester,
      store,
      find.bySemanticsLabel(
        '9–15 марта 2026. Факт 1 ч 15 мин. Открыть вклад проектов',
      ),
    );
    expect(find.text('Общий факт'), findsOneWidget);
    expect(find.text('Нет цели за интервал'), findsOneWidget);
    final reading = find.text('Факт 1 ч 15 мин · Цель за месяц');
    await _ensureVisible(tester, reading);
    expect(reading, findsOneWidget, reason: _visibleText(tester));
    expect(find.textContaining('Осталось'), findsNothing);
    await _tapVisible(tester, store, find.text('Чтение'));
    expect(find.text('Сб, 14 марта'), findsOneWidget);
    expect(find.text('1 ч 15 мин учтено'), findsOneWidget);
    await _tap(tester, store, find.byTooltip('Назад'));
    expect(reading, findsOneWidget);
    await _tapVisible(tester, store, find.text('Предыдущий'));
    expect(find.text('2–8 марта 2026'), findsOneWidget);
    await _ensureVisible(
      tester,
      find.text('За эти даты нет планов и записей.'),
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('a zero percent column differs from an interval without a goal', (
    tester,
  ) async {
    final store = await _open(
      tester,
      projects: {'Granin': 'week-270'},
      sessions: [
        ('Granin', 1, 15),
        ('Granin', 9, 270),
        ('Granin', 16, 270),
        ('Granin', 23, 270),
      ],
      asOfDay: 31,
    );
    await _show(tester, store, StatisticsScreen(store: store));
    final semantics = tester.ensureSemantics();
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('15 мин'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));
    expect(find.text('2–8 марта · 0%'), findsOneWidget);
    expect(find.text('—  Без цели за интервал'), findsOneWidget);

    await _tap(
      tester,
      store,
      find.bySemanticsLabel(
        '1 марта 2026. Факт 15 мин. Без цели за интервал. Открыть вклад проектов',
      ),
    );
    expect(find.text('Нет цели за интервал'), findsOneWidget);
    await _tap(tester, store, find.text('Следующий'));
    expect(find.text('2–8 марта 2026'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('0 мин из 4 ч 30 мин'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}

Future<GraninStore> _open(
  WidgetTester tester, {
  Size size = const Size(393, 852),
  double textScale = 1,
  Map<String, String?>? projects,
  List<(String, int, int)>? sessions,
  int asOfDay = 15,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  var today = DateTime(2026, 3, 1);
  final store = (await tester.runAsync(() async {
    final database = await GraninStore.open(
      factory: databaseFactoryFfiNoIsolate,
      databasePath: inMemoryDatabasePath,
      clock: () => today,
    );
    Future<void> record(String project, int day, int minutes) =>
        database.recordTime(
          TimeOperation(
            id: '$project-$day',
            projectId: project,
            date: WorkDate(2026, 3, day),
            minutes: minutes,
            source: TimeSource.manual,
          ),
        );
    if (projects != null && sessions != null) {
      for (final entry in projects.entries) {
        await database.saveProject(
          id: entry.key,
          name: entry.key,
          classId: entry.value,
          create: true,
        );
      }
      today = DateTime(2026, 3, asOfDay);
      for (final (project, day, minutes) in sessions) {
        await record(project, day, minutes);
      }
      return database;
    }

    await database.saveProject(
      id: 'granin',
      name: 'Granin',
      classId: 'week-270',
      create: true,
    );
    await database.saveProject(
      id: 'english',
      name: 'Английский',
      classId: 'week-60',
      create: true,
    );
    await database.saveProject(id: 'bike', name: 'Велосипед', create: true);
    today = DateTime(2026, 3, asOfDay);
    await record('granin', 1, 40);
    await record('english', 1, 9);
    await record('granin', 8, 160);
    await record('english', 8, 80);
    await record('granin', 9, 45);
    await record('granin', 11, 35);
    await record('granin', 14, 40);
    await record('english', 12, 70);
    await record('bike', 15, 20);
    await database.recordTime(
      TimeOperation(
        id: 'previous-year',
        projectId: 'granin',
        date: WorkDate(2025, 12, 30),
        minutes: 25,
        source: TimeSource.manual,
      ),
    );
    return database;
  }))!;
  addTearDown(store.close);
  return store;
}

Future<void> _show(
  WidgetTester tester,
  GraninStore store,
  Widget screen,
) async {
  await tester.pumpWidget(MaterialApp(theme: graninTheme(), home: screen));
  await _settle(tester, store);
}

Future<void> _tap(WidgetTester tester, GraninStore store, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.runAsync(() => tester.tap(finder));
  await _settle(tester, store);
}

Future<void> _tapVisible(
  WidgetTester tester,
  GraninStore store,
  Finder finder,
) async {
  await _ensureVisible(tester, finder);
  await _tap(tester, store, finder.hitTestable());
}

Future<void> _ensureVisible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      150,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _settle(WidgetTester tester, GraninStore store) async {
  await tester.runAsync(() async {
    for (var index = 0; index < 8; index++) {
      await store.projects();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump(const Duration(milliseconds: 350));
    }
  });
  await tester.pumpAndSettle();
}

String _visibleText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((item) => item.data)
    .join(' | ');
