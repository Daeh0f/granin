import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../data/granin_store.dart';
import '../data/models.dart';

/// Demo state used only for visual verification against `ui.figcraft`.
///
/// Enabled in debug builds alone:
/// `flutter run --dart-define=GRANIN_FIXTURE=demo`.
/// Variants: `demo`, `statistics`, `empty`, `archived-one`, `archived`, `overload`.
/// Calendar goals: `calendar-weekly`, `calendar-monthly`, `calendar-mixed`,
/// and `calendar-zero`.
/// It opens its own database, so a normal launch never sees these ambitions.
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
    final path = '${await factory.getDatabasesPath()}/granin-fixture.sqlite';
    await factory.deleteDatabase(path);
    final statistics = variant == 'statistics';
    var date = switch (variant) {
      'empty' || 'overload' => now,
      'calendar-mixed' => DateTime(2026, 2, 28, 18),
      'calendar-zero' => DateTime(2026, 3, 2, 18),
      _ => DateTime(2026, 3, 1, 18),
    };
    final store = await GraninStore.open(databasePath: path, clock: () => date);
    await _seed(
      store,
      variant,
      afterProjects: () {
        date = switch (variant) {
          'calendar-weekly' => DateTime(2026, 3, 2, 18),
          'calendar-monthly' ||
          'calendar-mixed' ||
          'calendar-zero' => DateTime(2026, 3, 31, 18),
          _ => statistics ? DateTime(2026, 3, 15, 18) : now,
        };
      },
    );
    return store;
  }

  static Future<void> _seed(
    GraninStore store,
    String variant, {
    required void Function() afterProjects,
  }) async {
    if (variant == 'empty') return;
    if (variant == 'overload') return _seedOverload(store);
    if (variant.startsWith('calendar-')) {
      return _seedCalendarGoals(store, variant, afterProjects);
    }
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

    afterProjects();
    Future<void> record(String projectId, int day, int minutes) =>
        store.recordTime(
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

    if (variant == 'statistics') {
      await record(granin, 1, 40);
      await record(english, 1, 9);
      // Контрольный интервал 9–15 марта: факт 210, зачёт 180, план 330.
      await record(granin, 9, 45);
      await record(granin, 11, 35);
      await record(granin, 14, 40);
      await record(english, 12, 70);
      await record(bike, 15, 20);
    }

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

  static Future<void> _seedCalendarGoals(
    GraninStore store,
    String variant,
    void Function() afterProjects,
  ) async {
    const granin = 'fixture-project-granin';
    const english = 'fixture-project-english';
    const bike = 'fixture-project-bike';
    const reading = 'fixture-project-reading';
    final projects = [
      if (variant != 'calendar-monthly')
        (granin, 'Granin', const ProjectClass(ClassPeriod.week, 270)),
      if (variant == 'calendar-weekly' || variant == 'calendar-mixed')
        (english, 'Английский', const ProjectClass(ClassPeriod.week, 60)),
      if (variant == 'calendar-mixed') (bike, 'Велосипед', null),
      if (variant == 'calendar-monthly' || variant == 'calendar-mixed')
        (reading, 'Чтение', const ProjectClass(ClassPeriod.month, 60)),
    ];
    for (final (id, name, projectClass) in projects) {
      await store.saveProject(
        id: id,
        name: name,
        classId: projectClass?.id,
        create: true,
      );
    }
    afterProjects();

    final entries = switch (variant) {
      'calendar-monthly' => [(reading, 14, 75)],
      'calendar-mixed' => [
        // Five minutes carry into the first week goal, while February
        // retains those minutes in its fact.
        (granin, 0, 5),
        (granin, 1, 265),
        (granin, 2, 30),
        (granin, 4, 40),
        (granin, 6, 50),
        (granin, 8, 40),
        (granin, 9, 45),
        (granin, 11, 35),
        (granin, 14, 40),
        (granin, 16, 180),
        (granin, 23, 270),
        (english, 1, 60),
        (english, 2, 60),
        (english, 12, 70),
        (english, 16, 60),
        (english, 23, 60),
        (bike, 15, 20),
        (reading, 14, 75),
      ],
      'calendar-zero' => [
        (granin, 9, 270),
        (granin, 16, 270),
        (granin, 23, 270),
      ],
      'calendar-weekly' => <(String, int, int)>[],
      _ => throw ArgumentError.value(variant, 'variant'),
    };
    for (final (projectId, day, minutes) in entries) {
      await store.recordTime(
        TimeOperation(
          id: newId(),
          projectId: projectId,
          date: WorkDate(2026, 3, 1).plusDays(day - 1),
          minutes: minutes,
          source: TimeSource.manual,
        ),
      );
    }
  }

  static Future<void> _seedOverload(GraninStore store) async {
    const daily = ProjectClass(ClassPeriod.day, 60);
    const projects = [
      ('Английский', 260, daily),
      ('Плавание', 360, daily),
      ('Чтение', 195, daily),
      ('Рабочий сайт', 628, daily),
      ('Учёба', 330, daily),
      ('Рисование', 330, daily),
      ('Прогулки', 330, daily),
      ('Сад', 330, daily),
      ('Музыка', 330, daily),
      ('Фотография', 330, daily),
      ('Кулинария', 330, daily),
      ('Велосипед', 330, daily),
      ('Бег', 330, daily),
      ('Исследование', 330, daily),
      ('Домашние дела', 385, daily),
      ('Письмо', 120, daily),
      ('Granin', 0, ProjectClass(ClassPeriod.week, 270)),
      ('Французский', 0, ProjectClass(ClassPeriod.week, 120)),
    ];
    for (final (name, minutes, projectClass) in projects) {
      final id = newId();
      await store.saveProject(
        id: id,
        name: name,
        classId: projectClass.id,
        create: true,
      );
      if (minutes > 0) {
        await store.recordTime(
          TimeOperation(
            id: newId(),
            projectId: id,
            date: store.today,
            minutes: minutes,
            source: TimeSource.manual,
          ),
        );
      }
    }
  }
}
