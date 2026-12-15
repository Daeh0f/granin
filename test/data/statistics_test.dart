import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/data/models.dart';
import 'package:granin/data/statistics.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late GraninStore store;
  late DateTime clock;
  var nextOperation = 0;

  void today(int month, int day, {int year = 2026}) {
    clock = DateTime(year, month, day, 12);
  }

  Future<void> project(String id, [String? classId]) =>
      store.saveProject(id: id, name: id, classId: classId, create: true);

  Future<void> changeClass(String id, String? classId) =>
      store.saveProject(id: id, name: id, classId: classId, create: false);

  Future<void> record(
    String id,
    int minutes, {
    WorkDate? date,
    int? expectedMinutes,
  }) => store.recordTime(
    TimeOperation(
      id: 'operation-${nextOperation++}',
      projectId: id,
      date: date ?? store.today,
      minutes: minutes,
      source: expectedMinutes == null
          ? TimeSource.manual
          : TimeSource.adjustment,
    ),
    expectedMinutes: expectedMinutes,
  );

  WorkDateRange dates(int month, int first, int last) =>
      WorkDateRange(WorkDate(2026, month, first), WorkDate(2026, month, last));

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    today(3, 1);
    store = await GraninStore.open(
      databasePath: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
      clock: () => clock,
    );
  });
  tearDown(() => store.close());

  test('weekly summary follows the full-week control example', () async {
    await project('granin', 'week-270');
    await project('english', 'week-60');
    await project('bike');
    today(3, 9);
    await record('granin', 160);
    await record('english', 80);
    await record('bike', 45);

    final week = await store.weeklySummary();
    expect(week.range.start, WorkDate(2026, 3, 9));
    expect(week.range.end, WorkDate(2026, 3, 15));
    expect(week.hasProjects, isTrue);
    expect(week.actualMinutesByProject, {
      'granin': 160,
      'english': 80,
      'bike': 45,
    });
    expect(week.totals.actualMinutes, 285);
    expect(week.totals.plannedMinutes, 330);
    expect(week.totals.creditedMinutes, 220);
    expect(week.totals.roundedCompletionPercent, 67);
    expect(week.loadPercent, 5.5);
    expect(week.roundedLoadPercent, 6);

    await record('bike', 15);
    await record('english', -15, expectedMinutes: 80);
    final adjusted = await store.weeklySummary();
    expect(adjusted.totals.actualMinutes, 285);
    expect(adjusted.actualMinutesByProject['bike'], 60);
    expect(adjusted.totals.roundedCompletionPercent, 67);
  });

  test(
    'weekly summary applies the weekly estimate for every active class',
    () async {
      expect((await store.weeklySummary()).hasProjects, isFalse);
      await project('daily', 'day-10');
      await project('weekly', 'week-60');
      await project('monthly', 'month-60');
      await project('quarterly', 'quarter-60');
      today(3, 10);
      await record('monthly', 30);
      await record('quarterly', 10);

      final week = await store.weeklySummary();
      expect(week.hasProjects, isTrue);
      expect(week.totals.plannedMinutes, 70 + 60 + 15 + 5);
      expect(week.totals.creditedMinutes, 15 + 5);
      expect(week.totals.actualMinutes, 40);

      await changeClass('weekly', 'day-120');
      expect(
        (await store.weeklySummary()).totals.plannedMinutes,
        70 + 840 + 15 + 5,
      );
      for (final id in ['daily', 'weekly', 'monthly', 'quarterly']) {
        await store.archiveProject(id);
      }

      final archived = await store.weeklySummary();
      expect(archived.hasProjects, isTrue);
      expect(archived.projects.every((project) => project.isArchived), isTrue);
      expect(archived.actualMinutesByProject, isEmpty);
      expect(archived.totals.actualMinutes, 0);
      expect(archived.loadPercent, 0);
      expect(archived.totals.completionPercent, isNull);
      final past = await store.statistics(StatisticsScale.month);
      expect(past.totals.actualMinutes, 40);
      expect(past.totals.plannedMinutes, greaterThan(0));
    },
  );

  test(
    'weekly load rounds an overloaded half percent up without capping',
    () async {
      for (var index = 0; index < 8; index++) {
        await project('daily-$index', 'day-120');
      }
      await project('big-week', 'week-270');
      await project('small-week', 'week-120');

      final week = await store.weeklySummary();
      expect(week.totals.plannedMinutes, 7110);
      expect(week.loadPercent, 118.5);
      expect(week.roundedLoadPercent, 119);
    },
  );

  test(
    'active projects compare urgency exactly and preserve creation ties',
    () async {
      today(6, 1);
      await project('monthly', 'month-60');
      await project('weekly', 'week-60');

      final june = await store.weeklySummary();
      expect(june.projects.map((project) => project.id), ['weekly', 'monthly']);

      await project('completed-first', 'day-10');
      await project('completed-second', 'day-10');
      await project('unplanned-first');
      await project('unplanned-second');
      await project('archived-first', 'day-120');
      await project('archived-second');
      await store.archiveProject('archived-second');
      today(6, 2);
      await store.archiveProject('archived-first');

      today(8, 24);
      await project('daily', 'day-10');
      await project('weekly-tie', 'week-60');
      final augustMonday = await store.weeklySummary();
      expect(augustMonday.projects.take(3).map((project) => project.id), [
        'completed-first',
        'completed-second',
        'daily',
      ]);
      expect(
        augustMonday.projects.skip(3).take(3).map((project) => project.id),
        ['weekly', 'weekly-tie', 'monthly'],
      );

      today(8, 25);
      await record('completed-first', 11);
      await record('completed-second', 10);
      await record('unplanned-first', 200);
      final augustTuesday = await store.weeklySummary();
      expect(augustTuesday.projects.map((project) => project.id), [
        'weekly',
        'daily',
        'weekly-tie',
        'monthly',
        'unplanned-first',
        'unplanned-second',
        'completed-first',
        'completed-second',
        'archived-first',
        'archived-second',
      ]);
      expect(augustTuesday.isGoalMet('completed-first'), isTrue);
      expect(augustTuesday.isGoalMet('completed-second'), isTrue);
      expect(augustTuesday.isGoalMet('unplanned-first'), isFalse);
      expect(augustTuesday.isGoalMet('unknown'), isFalse);
      expect(augustTuesday.isGoalMet('archived-first'), isFalse);
    },
  );

  test(
    'full quarter and month goals include time from before creation',
    () async {
      today(3, 25);
      await project('quarterly', 'quarter-120');
      await project('monthly', 'month-60');
      await project('unplanned');
      await record('quarterly', 120, date: WorkDate(2025, 12, 31));
      await record('monthly', 60, date: WorkDate(2026, 2, 28));
      final emptyPeriods = await store.weeklySummary();
      expect(emptyPeriods.projects.map((project) => project.id), [
        'quarterly',
        'monthly',
        'unplanned',
      ]);

      await record('quarterly', 120, date: WorkDate(2026, 1, 1));
      await record('monthly', 60, date: WorkDate(2026, 3, 1));
      final completed = await store.weeklySummary();
      expect(completed.projects.map((project) => project.id), [
        'unplanned',
        'quarterly',
        'monthly',
      ]);
      expect(completed.isGoalMet('quarterly'), isTrue);
      expect(completed.isGoalMet('monthly'), isTrue);
      expect(completed.actualMinutesByProject, {
        'quarterly': 0,
        'monthly': 0,
        'unplanned': 0,
      });
      expect(completed.totals.plannedMinutes, 25);
      expect(completed.totals.creditedMinutes, 0);

      await record(
        'monthly',
        -1,
        date: WorkDate(2026, 3, 1),
        expectedMinutes: 60,
      );
      final adjusted = await store.weeklySummary();
      expect(adjusted.projects.first.id, 'monthly');
      expect(adjusted.isGoalMet('monthly'), isFalse);

      today(3, 31);
      await project('last-day', 'quarter-120');
      await record('last-day', 119);
      expect((await store.weeklySummary()).isGoalMet('last-day'), isFalse);
      await record('last-day', 1);
      expect((await store.weeklySummary()).isGoalMet('last-day'), isTrue);
      await changeClass('monthly', 'quarter-60');
      expect((await store.weeklySummary()).isGoalMet('monthly'), isTrue);

      today(4, 1);
      final newQuarter = await store.weeklySummary();
      expect(newQuarter.isGoalMet('quarterly'), isFalse);
      expect(newQuarter.isGoalMet('last-day'), isFalse);
      expect(newQuarter.isGoalMet('monthly'), isFalse);
      expect(newQuarter.actualMinutesByProject['last-day'], 120);
      expect(newQuarter.totals.actualMinutes, 120);
    },
  );

  test('goal facts end today and weekly facts cover the full week', () async {
    today(3, 31);
    await project('daily', 'day-30');
    await project('weekly', 'week-60');
    await project('monthly', 'month-60');
    await record('daily', 30);
    await record('weekly', 60, date: WorkDate(2026, 3, 30));

    today(4, 1);
    final nextDay = await store.weeklySummary();
    expect(nextDay.isGoalMet('daily'), isFalse);
    expect(nextDay.isGoalMet('weekly'), isTrue);
    expect(nextDay.actualMinutesByProject, {
      'daily': 30,
      'weekly': 60,
      'monthly': 0,
    });
    today(4, 6);
    await record('weekly', 60);
    today(4, 5);
    await record('daily', 30);
    await record('monthly', 60);
    expect((await store.weeklySummary()).isGoalMet('daily'), isTrue);
    today(4, 4);
    final earlierDay = await store.weeklySummary();
    expect(earlierDay.isGoalMet('daily'), isFalse);
    expect(earlierDay.isGoalMet('monthly'), isFalse);
    expect(earlierDay.actualMinutesByProject, {
      'daily': 60,
      'weekly': 60,
      'monthly': 60,
    });
    today(4, 6);
    final nextWeek = await store.weeklySummary();
    expect(nextWeek.isGoalMet('daily'), isFalse);
    expect(nextWeek.isGoalMet('weekly'), isTrue);
    expect(nextWeek.isGoalMet('monthly'), isTrue);
    expect(nextWeek.actualMinutesByProject, {
      'daily': 0,
      'weekly': 60,
      'monthly': 0,
    });
  });

  test(
    'historical project contributions match the March control example',
    () async {
      await project('granin', 'week-270');
      await project('english', 'week-60');
      await project('bike');
      today(3, 15);
      await record('granin', 120);
      await record('english', 70);
      await record('bike', 20);
      final report = await store.statistics(StatisticsScale.month);

      expect(report.range.end, WorkDate(2026, 3, 31));
      expect(report.calculatedRange.end, WorkDate(2026, 3, 15));
      final first = report.buckets[0];
      expect(first.range.start, WorkDate(2026, 3, 1));
      expect(first.range.end, WorkDate(2026, 3, 1));
      expect(first.totals!.roundedCompletionPercent, isNull);
      final second = report.buckets[1];
      expect(second.range.start, WorkDate(2026, 3, 2));
      expect(second.range.end, WorkDate(2026, 3, 8));
      final third = report.buckets[2];
      expect(third.range.start, WorkDate(2026, 3, 9));
      expect(third.range.end, WorkDate(2026, 3, 15));
      expect(third.totals!.actualMinutes, 210);
      expect(third.totals!.creditedMinutes, 180);
      expect(third.totals!.plannedMinutes, 330);
      expect(third.totals!.roundedCompletionPercent, 55);
      expect(
        third.contributions.map(
          (item) => (
            item.project.id,
            item.totals.actualMinutes,
            item.totals.roundedRemainingMinutes,
            item.totals.roundedCompletionPercent,
          ),
        ),
        [
          ('granin', 120, 150, 44),
          ('english', 70, 0, 100),
          ('bike', 20, 0, null),
        ],
      );
      expect(report.buckets[3].totals, isNull);
      expect(report.buckets[3].contributions, isEmpty);

      today(3, 31);
      final completeMonth = await store.statistics(StatisticsScale.month);
      expect(completeMonth.totals.plannedMinutes, 5 * 330);
      expect(completeMonth.totals.creditedMinutes, 180);
      expect(completeMonth.buckets.first.totals!.plannedMinutes, 0);
      expect(completeMonth.buckets.last.totals!.plannedMinutes, 0);
    },
  );

  test('daily and weekly classes cap credit within each own period', () async {
    await project('daily', 'day-10');
    await project('weekly', 'week-60');
    today(3, 2);
    await record('daily', 30);
    await record('weekly', 120);
    today(3, 15);

    final daily = await store.projectStatistics('daily', dates(3, 2, 3));
    expect(daily.actualMinutes, 30);
    expect(daily.creditedMinutes, 10);
    expect(daily.plannedMinutes, 20);
    expect(daily.roundedCompletionPercent, 50);

    final weekly = await store.projectStatistics('weekly', dates(3, 2, 15));
    expect(weekly.actualMinutes, 120);
    expect(weekly.creditedMinutes, 60);
    expect(weekly.plannedMinutes, 120);
    expect(weekly.roundedCompletionPercent, 50);
  });

  test(
    'full monthly and quarterly credit is independent of graph buckets',
    () async {
      await project('monthly', 'month-60');
      await project('quarterly', 'quarter-120');
      today(3, 2);
      await record('monthly', 75);
      today(3, 31);

      final month = await store.statistics(
        StatisticsScale.month,
        projectId: 'monthly',
      );
      final year = await store.statistics(
        StatisticsScale.year,
        projectId: 'monthly',
      );
      final march = year.buckets[2].totals!;
      expect(month.totals.actualMinutes, 75);
      expect(month.totals.creditedMinutes, 60);
      expect(month.totals.plannedMinutes, 60);
      expect(month.totals.roundedCompletionPercent, 100);
      expect(march.actualMinutes, month.totals.actualMinutes);
      expect(march.creditedMinutes, month.totals.creditedMinutes);
      expect(march.plannedMinutes, month.totals.plannedMinutes);
      expect(month.buckets[1].totals!.actualMinutes, 75);
      expect(month.buckets[1].totals!.roundedCompletionPercent, isNull);
      expect(month.lowestBucketIndex, isNull);
      expect(month.buckets[1].contributions.single.hasLongerPeriodGoal, isTrue);

      today(4, 1);
      await record('quarterly', 120);
      today(6, 30);
      final quarter = await store.statistics(
        StatisticsScale.quarter,
        projectId: 'quarterly',
      );
      final april = await store.projectStatistics('quarterly', dates(4, 1, 30));
      expect(quarter.totals.creditedMinutes, 120);
      expect(quarter.totals.plannedMinutes, 120);
      expect(april.actualMinutes, 120);
      expect(april.roundedCompletionPercent, isNull);
      final quarterInYear = await store.statistics(
        StatisticsScale.year,
        projectId: 'quarterly',
      );
      for (final (index, bucket)
          in quarterInYear.buckets.indexed.skip(3).take(3)) {
        expect(bucket.totals!.actualMinutes, index == 3 ? 120 : 0);
        expect(bucket.totals!.roundedCompletionPercent, isNull);
      }
      expect(quarterInYear.lowestBucketIndex, isNull);
    },
  );

  test('split weeks allocate the full goal to the month of Sunday', () async {
    today(8, 31);
    await project('weekly', 'week-60');
    await record('weekly', 60);
    final august = await store.statistics(StatisticsScale.month);
    expect(august.totals.actualMinutes, 60);
    expect(august.totals.roundedCompletionPercent, isNull);
    expect(august.buckets.last.totals!.actualMinutes, 60);
    expect(august.buckets.last.totals!.plannedMinutes, 0);

    today(9, 1);
    await record('weekly', 7);
    final september = await store.statistics(StatisticsScale.month);
    expect(september.totals.actualMinutes, 7);
    expect(september.totals.creditedMinutes, 60);
    expect(september.totals.plannedMinutes, 60);
    expect(september.buckets.first.totals!.actualMinutes, 7);
    expect(september.buckets.first.totals!.plannedMinutes, 0);
    expect(
      september.buckets.first.contributions.single.hasLongerPeriodGoal,
      isTrue,
    );
    expect(september.lowestBucketIndex, isNull);
    today(9, 6);

    final week = await store.statistics(
      StatisticsScale.week,
      projectId: 'weekly',
    );
    expect(week.totals.creditedMinutes, 60);
    expect(week.totals.plannedMinutes, 60);
    expect(week.totals.actualMinutes, 67);
    final daily = await store.projectStatistics('weekly', dates(8, 31, 31));
    final fragment = await store.projectStatistics('weekly', dates(9, 1, 6));
    expect(daily.actualMinutes, 60);
    expect(daily.roundedCompletionPercent, isNull);
    expect(fragment.actualMinutes, 7);
    expect(fragment.roundedCompletionPercent, isNull);
  });

  test('split weeks are credited once across a quarter boundary', () async {
    today(3, 30);
    await project('weekly', 'week-60');
    await record('weekly', 60);
    final firstQuarter = await store.statistics(StatisticsScale.quarter);
    expect(firstQuarter.totals.actualMinutes, 60);
    expect(firstQuarter.totals.plannedMinutes, 0);
    expect(firstQuarter.buckets.last.totals!.plannedMinutes, 0);

    today(4, 1);
    final secondQuarter = await store.statistics(StatisticsScale.quarter);
    expect(secondQuarter.totals.actualMinutes, 0);
    expect(secondQuarter.totals.plannedMinutes, 60);
    expect(secondQuarter.totals.creditedMinutes, 60);
    expect(secondQuarter.buckets.first.totals!.plannedMinutes, 0);
    expect(secondQuarter.buckets[1].totals, isNull);

    final year = await store.statistics(StatisticsScale.year);
    expect(year.totals.plannedMinutes, 60);
    expect(year.buckets[2].totals!.actualMinutes, 60);
    expect(year.buckets[2].totals!.plannedMinutes, 0);
    final april = year.buckets[3];
    expect(april.contributions.single.totals.actualMinutes, 0);
    expect(april.contributions.single.totals.creditedMinutes, 60);
    expect(april.range.end, WorkDate(2026, 4, 1));
    expect(april.calendarRange.end, WorkDate(2026, 4, 30));
    final details = await store.projectStatistics(
      'weekly',
      april.calendarRange,
      asOf: april.range.end,
    );
    expect(details.actualMinutes, 0);
    expect(details.plannedMinutes, 60);
    expect(details.creditedMinutes, 60);
    expect(await store.history('weekly', range: april.range), isEmpty);
  });

  test('a Sunday in a new year keeps the whole weekly credit', () async {
    today(12, 28);
    await project('weekly', 'week-60');
    await record('weekly', 43);
    today(12, 31);
    final lastYear = await store.statistics(StatisticsScale.year);
    expect(lastYear.totals.actualMinutes, 43);
    expect(lastYear.totals.roundedCompletionPercent, isNull);

    today(1, 1, year: 2027);
    await record('weekly', 12);
    final newYear = await store.statistics(StatisticsScale.year);
    expect(newYear.totals.actualMinutes, 12);
    expect(newYear.totals.plannedMinutes, 60);
    expect(newYear.totals.creditedMinutes, 55);
    expect(newYear.buckets.first.totals!.creditedMinutes, 55);
    expect(newYear.buckets.first.totals!.actualMinutes, 12);
    expect(newYear.buckets[1].totals, isNull);
  });

  test(
    'archives stop plan before the archive day and preserve earlier history',
    () async {
      today(3, 2);
      await project('work', 'week-60');
      today(3, 9);
      await record('work', 25, date: WorkDate(2026, 3, 1));
      await record('work', 60, date: WorkDate(2026, 3, 2));
      await record('work', 20);
      await store.archiveProject('work');

      final report = await store.statistics(StatisticsScale.month);
      expect(report.totals.actualMinutes, 105);
      expect(report.totals.plannedMinutes, 60);
      expect(report.totals.creditedMinutes, 60);
      expect(report.buckets[0].totals!.plannedMinutes, 0);
      expect(report.buckets[2].totals!.actualMinutes, 20);
      expect(report.buckets[2].totals!.plannedMinutes, 0);
      expect(report.buckets[2].contributions.single.project.isArchived, isTrue);
      expect((await store.weeklySummary()).totals.actualMinutes, 0);

      await store.deleteProject('work');
      final deleted = await store.statistics(StatisticsScale.month);
      expect(deleted.totals.actualMinutes, 0);
      expect(deleted.lowestBucketIndex, isNull);
    },
  );

  test('first and last active days belong to one full goal', () async {
    today(3, 11);
    await project('work', 'week-60');
    await record('work', 90, date: WorkDate(2026, 3, 10));
    await record('work', 15);
    today(3, 12);
    await record('work', 80);
    await store.archiveProject('work');
    today(6, 1);

    final report = await store.statistics(
      StatisticsScale.month,
      projectId: 'work',
      asOf: WorkDate(2026, 3, 31),
    );
    final bucket = report.buckets[2];
    expect(bucket.totals!.actualMinutes, 185);
    expect(bucket.totals!.plannedMinutes, 60);
    expect(bucket.totals!.creditedMinutes, 15);
    expect(bucket.totals!.remainingMinutes, 45);
    expect(report.lowestBucketIndex, 2);

    final archive = await store.statistics(
      StatisticsScale.week,
      projectId: 'work',
    );
    expect(archive.totals.roundedCompletionPercent, isNull);
    expect(archive.currentGoal!.range.start, WorkDate(2026, 3, 9));
    expect(archive.currentGoal!.range.end, WorkDate(2026, 3, 15));
    expect(archive.currentGoal!.totals.actualMinutes, 15);
    expect(archive.currentGoal!.totals.plannedMinutes, 60);
    expect(archive.currentGoal!.totals.creditedMinutes, 15);

    await project('same-day-archive', 'week-60');
    await record('same-day-archive', 100);
    await store.archiveProject('same-day-archive');
    final sameDay = await store.statistics(
      StatisticsScale.week,
      projectId: 'same-day-archive',
    );
    expect(sameDay.totals.actualMinutes, 100);
    expect(sameDay.totals.plannedMinutes, 0);
    expect(sameDay.currentGoal, isNull);
  });

  test('earlier monthly contributions survive archive', () async {
    await project('granin', 'month-60');
    await project('english', 'month-60');
    await record('granin', 60);
    today(4, 1);
    await store.archiveProject('english');
    final year = await store.statistics(StatisticsScale.year);
    final march = year.buckets[2];
    expect(march.totals!.roundedCompletionPercent, 50);
    expect(march.contributions.map((entry) => entry.project.id), [
      'granin',
      'english',
    ]);
    expect(year.buckets[3].contributions.single.project.id, 'granin');
  });

  test('a mixed week keeps all fact and uses only eligible goals', () async {
    today(3, 9);
    await project('daily', 'day-10');
    await project('weekly', 'week-60');
    await project('monthly', 'month-60');
    await project('quarterly', 'quarter-120');
    await project('unplanned');
    await record('daily', 30);
    await record('weekly', 25);
    await record('monthly', 70);
    await record('quarterly', 120);
    await record('unplanned', 15);
    today(3, 10);

    final month = await store.statistics(StatisticsScale.month);
    final bucket = month.buckets[2];
    expect(bucket.totals!.actualMinutes, 260);
    expect(bucket.totals!.plannedMinutes, 80);
    expect(bucket.totals!.creditedMinutes, 35);
    expect(bucket.totals!.roundedCompletionPercent, 44);
    expect(month.lowestBucketIndex, 2);
    expect(
      bucket.contributions.map(
        (entry) => (
          entry.project.id,
          entry.hasLongerPeriodGoal,
          entry.totals.roundedPlannedMinutes,
        ),
      ),
      [
        ('daily', false, 20),
        ('weekly', false, 60),
        ('monthly', true, 0),
        ('quarterly', true, 0),
        ('unplanned', false, 0),
      ],
    );
    expect(month.totals.plannedMinutes, 140);
    expect(month.totals.creditedMinutes, 95);
  });

  test(
    'historical class edits apply retroactively and preserve dated facts',
    () async {
      await project('work', 'week-60');
      today(3, 15);
      await record('work', 90);
      final week = dates(3, 9, 15);
      expect(
        (await store.projectStatistics('work', week)).roundedCompletionPercent,
        100,
      );

      today(4, 1);
      await changeClass('work', 'week-120');
      final changed = await store.projectStatistics('work', week);
      expect(changed.actualMinutes, 90);
      expect(changed.roundedCompletionPercent, 75);
      await changeClass('work', null);
      final unplanned = await store.projectStatistics('work', week);
      expect(unplanned.actualMinutes, 90);
      expect(unplanned.completionPercent, isNull);
    },
  );

  test('an elapsed week has its full goal while days show only fact', () async {
    today(3, 9);
    await project('work', 'week-270');
    await record('work', 270);
    today(3, 10);
    await record('work', 21);
    today(3, 9);
    final weekly = await store.weeklySummary();
    final report = await store.statistics(
      StatisticsScale.week,
      projectId: 'work',
    );

    expect(weekly.totals.actualMinutes, 291);
    expect(weekly.totals.creditedMinutes, 270);
    expect(weekly.totals.plannedMinutes, 270);
    expect(report.totals.actualMinutes, 270);
    expect(report.totals.plannedMinutes, 270);
    expect(report.totals.creditedMinutes, 270);
    expect(report.lowestBucketIndex, isNull);
    expect(report.buckets.first.totals!.actualMinutes, 270);
    expect(report.buckets.first.totals!.roundedCompletionPercent, isNull);
    expect(
      report.buckets.skip(1).map((bucket) => bucket.totals),
      everyElement(isNull),
    );
    final month = await store.statistics(StatisticsScale.month);
    final started = month.buckets[2];
    expect(started.range.end, WorkDate(2026, 3, 9));
    expect(started.calendarRange.end, WorkDate(2026, 3, 15));
    expect(started.totals!.plannedMinutes, 270);
    expect(started.totals!.creditedMinutes, 270);
    expect(month.lowestBucketIndex, 2);

    await record('work', -70, expectedMinutes: 270);
    for (final scale in StatisticsScale.values) {
      final updated = await store.statistics(scale, projectId: 'work');
      final goal = updated.currentGoal!;
      expect(goal.range.start, WorkDate(2026, 3, 9));
      expect(goal.range.end, WorkDate(2026, 3, 15));
      expect(goal.totals.creditedMinutes, 200);
      expect(goal.totals.remainingMinutes, 70);
      if (scale == StatisticsScale.week) {
        expect(updated.buckets.first.totals!.roundedCompletionPercent, isNull);
      }
    }
  });

  test('a monthly goal persists above a shorter actual-only chart', () async {
    await project('reading', 'month-60');
    today(3, 3);
    await record('reading', 75);
    today(3, 12);
    final week = await store.statistics(
      StatisticsScale.week,
      projectId: 'reading',
    );
    expect(week.totals.actualMinutes, 0);
    expect(week.totals.roundedCompletionPercent, isNull);
    expect(week.currentGoal!.range.start, WorkDate(2026, 3, 1));
    expect(week.currentGoal!.range.end, WorkDate(2026, 3, 31));
    expect(week.currentGoal!.totals.actualMinutes, 75);
    expect(week.currentGoal!.totals.creditedMinutes, 60);
  });

  test(
    'lowest interval compares exact ratios and chooses earliest exact tie',
    () async {
      // At 270 minutes/week, one minute rounds to the same 0% as none.
      today(4, 6);
      await project('week', 'week-270');
      await record('week', 1);
      today(4, 30);
      final report = await store.statistics(
        StatisticsScale.month,
        projectId: 'week',
      );
      expect(report.buckets[0].totals!.roundedCompletionPercent, isNull);
      expect(report.buckets[1].totals!.roundedCompletionPercent, 0);
      expect(report.buckets[2].totals!.roundedCompletionPercent, 0);
      expect(report.buckets[3].totals!.roundedCompletionPercent, 0);
      expect(report.lowestBucketIndex, 2);
    },
  );

  test(
    'inclusive filtered history retains zero days and descending order',
    () async {
      await project('work');
      today(3, 4);
      for (final day in [1, 2, 3, 4]) {
        await record('work', 10, date: WorkDate(2026, 3, day));
      }
      await record(
        'work',
        -10,
        date: WorkDate(2026, 3, 2),
        expectedMinutes: 10,
      );
      final filtered = await store.history('work', range: dates(3, 2, 3));
      expect(filtered.map((day) => (day.date.day, day.minutes)), [
        (3, 10),
        (2, 0),
      ]);
      expect(await store.history('work'), hasLength(4));
      expect(await store.hasHistoryOutside('work', dates(3, 2, 3)), isTrue);
      expect(await store.hasHistoryOutside('work', dates(3, 1, 4)), isFalse);
      expect(await store.hasHistoryOutside('other', dates(3, 2, 3)), isFalse);
    },
  );

  test(
    'calendar limits keep the final representable weekly goal whole',
    () async {
      today(12, 27, year: 9999);
      await project('weekly', 'week-60');
      today(12, 31, year: 9999);
      final weekly = await store.weeklySummary();
      final report = await store.statistics(
        StatisticsScale.week,
        projectId: 'weekly',
      );
      expect(report.range.start, WorkDate(9999, 12, 27));
      expect(report.range.end, WorkDate(9999, 12, 31));
      expect(report.buckets, hasLength(5));
      expect(report.totals.plannedMinutes, 60);
      expect(weekly.totals.plannedMinutes, 60);
    },
  );

  test(
    'an open historical period can refresh after the calendar changes',
    () async {
      await project('work', 'week-60');
      today(3, 31);
      await record('work', 14);
      final march = await store.statistics(StatisticsScale.month);
      today(4, 1);
      await record('work', 8, date: WorkDate(2026, 3, 31));
      await record('work', 25);

      final refreshed = await store.statistics(
        StatisticsScale.month,
        asOf: march.calculatedRange.end,
      );
      expect(refreshed.range.start, march.range.start);
      expect(refreshed.calculatedRange.end, march.calculatedRange.end);
      expect(refreshed.totals.actualMinutes, 22);
      expect(refreshed.buckets.last.totals!.actualMinutes, 22);
      expect(
        (await store.statistics(StatisticsScale.month)).totals.actualMinutes,
        25,
      );
    },
  );
}
