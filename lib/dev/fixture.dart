import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../data/granin_store.dart';
import '../data/models.dart';

/// Demo state used only for visual verification against `ui.figcraft`.
///
/// Enabled in debug builds alone:
/// `flutter run --dart-define=GRANIN_FIXTURE=demo`.
/// Variants: `demo`, `empty`, `archived-one`, `archived`.
/// It opens its own database, so a normal launch never sees these projects.
final class VisualFixture {
  const VisualFixture._();

  /// Sunday, 8 March 2026: the week «2–8 марта» of the accepted frames.
  static DateTime get now => DateTime(2026, 3, 8, 18);

  static const graninDescription =
      'Разработка личного приложения для учёта времени.';
  static const englishDescription = 'Изучение английского языка.';

  static Future<GraninStore> open([String variant = 'demo']) async {
    assert(kDebugMode, 'The visual fixture must not run in a release build.');
    final factory = databaseFactory;
    final path =
        '${await factory.getDatabasesPath()}/granin-fixture.sqlite';
    await factory.deleteDatabase(path);
    final store = await GraninStore.open(
      databasePath: path,
      clock: () => now,
    );
    await _seed(store, variant);
    return store;
  }

  static Future<void> _seed(GraninStore store, String variant) async {
    if (variant == 'empty') return;
    const granin = 'fixture-project-granin';
    const english = 'fixture-project-english';
    const bike = 'fixture-project-bike';

    await store.saveProject(
      id: granin,
      name: 'Granin',
      description: graninDescription,
      classId: const ProjectClass(ClassPeriod.week, 270).id,
      create: true,
    );
    await store.saveProject(
      id: english,
      name: 'Английский',
      description: englishDescription,
      classId: const ProjectClass(ClassPeriod.week, 60).id,
      create: true,
    );
    await store.saveProject(
      id: bike,
      name: 'Велосипед',
      description: 'Велосипедные прогулки.',
      create: true,
    );

    Future<void> record(String projectId, int day, int minutes) => store
        .recordTime(
          TimeOperation(
            id: newId(),
            projectId: projectId,
            date: WorkDate(2026, 3, day),
            minutes: minutes,
            source: TimeSource.manual,
          ),
        );

    // Granin: 2 ч 40 мин за неделю — Пн 30, Ср 40, Пт 50, Вс 40.
    await record(granin, 2, 30);
    await record(granin, 4, 40);
    await record(granin, 6, 50);
    await record(granin, 8, 40);

    // Английский: 1 ч 20 мин за неделю — Пн 30, Чт 25, Вс 25.
    await record(english, 2, 30);
    await record(english, 5, 25);
    await record(english, 8, 25);

    // Велосипед: 45 мин за неделю, без класса.
    await record(bike, 5, 45);

    // Две записи в очереди разбора — счётчик «2» на вкладке.
    await store.enqueue(
      InboxReport(
        id: 'fixture-inbox-1',
        startedAt: DateTime(2026, 3, 8, 9, 12),
        localDate: WorkDate(2026, 3, 8),
        timeZoneOffset: const Duration(hours: 3),
        transcript: 'вчера 12 минут на Granin',
        workDate: WorkDate(2026, 3, 7),
        minutes: 12,
        reason: 'unconfirmed',
      ),
    );
    await store.enqueue(
      InboxReport(
        id: 'fixture-inbox-2',
        startedAt: DateTime(2026, 3, 8, 17, 40),
        localDate: WorkDate(2026, 3, 8),
        timeZoneOffset: const Duration(hours: 3),
        transcript: 'полчаса английский',
        minutes: 30,
        reason: 'ambiguous-project',
        candidateIds: const [english],
      ),
    );

    if (variant == 'archived' || variant == 'archived-one') {
      await store.archiveProject(granin);
    }
    if (variant == 'archived') {
      await store.archiveProject(english);
      await store.archiveProject(bike);
    }
  }
}
