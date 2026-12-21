import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/main.dart';
import 'package:granin/ui/statistics_screen.dart';
import 'package:granin/ui/weekly_summary_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('empty and archived-only projects have different summaries', (
    tester,
  ) async {
    final store = await _open(tester);
    final card = find.byType(WeeklySummaryCard);
    expect(find.text('Пока нет амбиций'), findsOneWidget);
    expect(card, findsNothing);

    await tester.runAsync(() async {
      await store.saveProject(id: 'test', name: 'Чтение', create: true);
      await store.archiveProject('test');
    });
    // Reset the app to load the archived-only state as on an ordinary launch.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(GraninApp(database: Future.value(store)));
    await _settle(tester, store);
    expect(find.text('Нет активных амбиций'), findsOneWidget);
    expect(find.text('Факт · 0 мин'), findsOneWidget);
    expect(find.text('Нет плана'), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.batteryLow), findsOneWidget);
    await tester.tap(card);
    await _settle(tester, store);
    expect(find.byType(StatisticsScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await _settle(tester, store);
    expect(find.text('Нет активных амбиций'), findsOneWidget);
    expect(card, findsOneWidget);
  });

  testWidgets('summary and rows use the same local week after resume', (
    tester,
  ) async {
    var now = DateTime(2026, 3, 8, 23, 59);
    final semantics = tester.ensureSemantics();
    final store = await _open(
      tester,
      clock: () => now,
      seed: (store) async {
        await _seedProject(store, 'granin', 'Granin', 'week-270', 160);
        await _seedProject(store, 'english', 'Английский', 'week-60', 80);
        await _seedProject(store, 'bike', 'Велосипед', null, 45);
      },
    );
    expect(find.text('2–8 марта'), findsOneWidget);
    expect(find.text('Факт · 4 ч 45 мин'), findsOneWidget);
    expect(find.text('6%'), findsOneWidget);
    expect(find.text('3 ч 40 мин'), findsOneWidget);
    expect(find.text('из 5 ч 30 мин · 67%'), findsOneWidget);
    expect(find.text('2 ч 40 мин'), findsOneWidget);
    expect(find.text('1 ч 20 мин'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Велосипед. За неделю 45 мин'),
      findsOneWidget,
    );

    await _changeLifecycle(tester, AppLifecycleState.paused);
    now = DateTime(2026, 3, 9);
    await tester.runAsync(
      () => _changeLifecycle(tester, AppLifecycleState.resumed),
    );
    await _settle(tester, store);
    expect(find.text('9–15 марта'), findsOneWidget);
    expect(find.text('Факт · 0 мин'), findsOneWidget);
    expect(find.text('из 5 ч 30 мин · 0%'), findsOneWidget);
    expect(find.bySemanticsLabel('Велосипед. За неделю 0 мин'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('119% load keeps its amount and overload explanation at 320 dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(
      tester,
      seed: (store) async {
        for (var index = 0; index < 8; index++) {
          await _seedProject(store, '$index', 'Амбиция $index', 'day-120', 0);
        }
        await _seedProject(store, '8', 'Амбиция 8', 'week-270', 0);
        await _seedProject(store, '9', 'Амбиция 9', 'week-120', 0);
      },
    );
    expect(find.text('119%'), findsOneWidget);
    expect(find.text('На 19% выше бюджета'), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.prohibit), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _changeLifecycle(WidgetTester tester, AppLifecycleState state) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.lifecycle.name,
      const StringCodec().encodeMessage(state.toString()),
      (_) {},
    );

Future<void> _seedProject(
  GraninStore store,
  String id,
  String name,
  String? classId,
  int minutes,
) async {
  await store.saveProject(id: id, name: name, classId: classId, create: true);
  if (minutes > 0) {
    await store.recordTime(
      TimeOperation(
        id: 'entry-$id',
        projectId: id,
        date: store.today,
        minutes: minutes,
        source: TimeSource.manual,
      ),
    );
  }
}

Future<GraninStore> _open(
  WidgetTester tester, {
  DateTime Function()? clock,
  Future<void> Function(GraninStore)? seed,
}) async {
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final store = (await tester.runAsync(() async {
    final store = await GraninStore.open(
      factory: databaseFactoryFfiNoIsolate,
      databasePath: inMemoryDatabasePath,
      clock: clock ?? () => DateTime(2026, 3, 8),
    );
    await seed?.call(store);
    return store;
  }))!;
  addTearDown(store.close);
  await tester.pumpWidget(GraninApp(database: Future.value(store)));
  await _settle(tester, store);
  return store;
}

Future<void> _settle(WidgetTester tester, GraninStore store) async {
  await tester.runAsync(() async {
    for (var frame = 0; frame < 5; frame++) {
      await store.projects();
      await tester.pump(const Duration(milliseconds: 350));
    }
  });
  await tester.pumpAndSettle();
}
