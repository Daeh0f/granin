import 'dart:math';

import 'models.dart';

final class WorkDateRange {
  WorkDateRange(this.start, this.end) {
    if (end.isBefore(start)) {
      throw ArgumentError('The end date must be on or after the start date');
    }
  }

  final WorkDate start;
  final WorkDate end;

  bool _containsDate(WorkDate date) =>
      !date.isBefore(start) && !date.isAfter(end);

  bool _containsRange(WorkDateRange other) =>
      _containsDate(other.start) && _containsDate(other.end);
}

enum StatisticsScale {
  week,
  month,
  quarter,
  year;

  WorkDateRange rangeContaining(WorkDate date) {
    final year = date.year;
    final quarterStart = ((date.month - 1) ~/ 3) * 3 + 1;
    return switch (this) {
      StatisticsScale.week => _weekContaining(date),
      StatisticsScale.month => WorkDateRange(
        WorkDate(year, date.month, 1),
        _monthEnd(year, date.month),
      ),
      StatisticsScale.quarter => WorkDateRange(
        WorkDate(year, quarterStart, 1),
        _monthEnd(year, quarterStart + 2),
      ),
      StatisticsScale.year => WorkDateRange(
        WorkDate(year, 1, 1),
        WorkDate(year, 12, 31),
      ),
    };
  }
}

final class StatisticsTotals {
  StatisticsTotals._(this.actualMinutes, this._planned, this._credited);

  final int actualMinutes;
  final BigInt _planned;
  final BigInt _credited;

  double get plannedMinutes => _planned / _unitsPerMinute;
  double get creditedMinutes => _credited / _unitsPerMinute;
  double get remainingMinutes => (_planned - _credited) / _unitsPerMinute;
  double? get completionPercent =>
      _planned == BigInt.zero ? null : (_credited * _hundred) / _planned;

  int get roundedPlannedMinutes => _round(_planned, _unitsPerMinute);
  int get roundedCreditedMinutes => _round(_credited, _unitsPerMinute);
  int get roundedRemainingMinutes =>
      _round(_planned - _credited, _unitsPerMinute);
  int get roundedActualMinusPlannedMinutes {
    final difference = _minutesToUnits(actualMinutes) - _planned;
    return difference.sign * _round(difference.abs(), _unitsPerMinute);
  }

  int? get roundedCompletionPercent =>
      _planned == BigInt.zero ? null : _round(_credited * _hundred, _planned);
}

final class WeeklySummary {
  const WeeklySummary._({
    required this.range,
    required this.projects,
    required this.totals,
    required this.actualMinutesByProject,
    required this._completedGoals,
  });

  final WorkDateRange range;

  /// Active projects in priority order, followed by archived projects in
  /// creation order.
  final List<Project> projects;
  final StatisticsTotals totals;
  final Map<String, int> actualMinutesByProject;
  final Set<String> _completedGoals;

  bool isGoalMet(String projectId) => _completedGoals.contains(projectId);

  bool get hasProjects => projects.isNotEmpty;
  double get loadPercent => (totals._planned * _hundred) / _weeklyBudget;
  int get roundedLoadPercent =>
      _round(totals._planned * _hundred, _weeklyBudget);
}

final class ProjectContribution {
  const ProjectContribution._(
    this.project,
    this.totals, {
    required this.hasLongerPeriodGoal,
  });

  final Project project;
  final StatisticsTotals totals;
  final bool hasLongerPeriodGoal;
}

final class ProjectGoalProgress {
  const ProjectGoalProgress._(this.range, this.totals);

  /// Complete calendar dates of the goal's own period.
  final WorkDateRange range;

  /// Actual minutes here count only dates on which the goal applies.
  final StatisticsTotals totals;
}

final class StatisticsBucket {
  const StatisticsBucket._(
    this.calendarRange,
    this.range,
    this.totals,
    this.contributions,
  );

  final WorkDateRange calendarRange;

  /// A started bucket ends no later than today. Future buckets have no totals.
  final WorkDateRange range;
  final StatisticsTotals? totals;
  final List<ProjectContribution> contributions;
}

final class StatisticsReport {
  const StatisticsReport._({
    required this.range,
    required this.calculatedRange,
    required this.totals,
    required this.buckets,
    required this.lowestBucketIndex,
    required this.currentGoal,
  });

  final WorkDateRange range;
  final WorkDateRange calculatedRange;
  final StatisticsTotals totals;
  final List<StatisticsBucket> buckets;
  final int? lowestBucketIndex;
  final ProjectGoalProgress? currentGoal;
}

WeeklySummary calculateWeeklySummary(
  WorkDate today,
  List<Project> projects,
  Map<String, List<DayTotal>> history,
) {
  final range = StatisticsScale.week.rangeContaining(today);
  final totals = <StatisticsTotals>[];
  final facts = <String, int>{};
  final pending = <({int index, Project project, int minutes, int days})>[];
  final unplanned = <Project>[];
  final completed = <Project>[];
  final archived = <Project>[];
  for (final (index, project) in projects.indexed) {
    if (project.isArchived) {
      archived.add(project);
      continue;
    }
    final option = project.projectClass;
    final period = option == null
        ? null
        : _classPeriodContaining(option.period, today);
    var actual = 0;
    var remaining = option?.minutes ?? 0;
    for (final day in history[project.id] ?? const <DayTotal>[]) {
      if (!day.date.isBefore(range.start) && !day.date.isAfter(range.end)) {
        actual += day.minutes;
      }
      if (period != null &&
          !day.date.isBefore(period.start) &&
          !day.date.isAfter(today)) {
        remaining = max(0, remaining - day.minutes);
      }
    }
    if (period == null) {
      unplanned.add(project);
    } else if (remaining == 0) {
      completed.add(project);
    } else {
      pending.add((
        index: index,
        project: project,
        minutes: remaining,
        days: today.daysUntil(period.end) + 1,
      ));
    }
    final minutes = _minutesToUnits(option?.minutes ?? 0);
    final plan = switch (option?.period) {
      ClassPeriod.day => minutes * BigInt.from(7),
      ClassPeriod.month => minutes ~/ BigInt.from(4),
      ClassPeriod.quarter => minutes ~/ BigInt.from(12),
      ClassPeriod.week || null => minutes,
    };
    final actualUnits = _minutesToUnits(actual);
    totals.add(
      StatisticsTotals._(actual, plan, actualUnits < plan ? actualUnits : plan),
    );
    facts[project.id] = actual;
  }
  pending.sort((a, b) {
    final urgency = (b.minutes * a.days).compareTo(a.minutes * b.days);
    return urgency == 0 ? a.index.compareTo(b.index) : urgency;
  });
  return WeeklySummary._(
    range: range,
    projects: List.unmodifiable([
      for (final item in pending) item.project,
      ...unplanned,
      ...completed,
      ...archived,
    ]),
    totals: _sumTotals(totals),
    actualMinutesByProject: Map.unmodifiable(facts),
    completedGoals: Set.unmodifiable(completed.map((project) => project.id)),
  );
}

StatisticsReport calculateStatistics(
  StatisticsScale scale,
  WorkDate today,
  List<Project> projects,
  Map<String, List<DayTotal>> history, {
  Project? goalProject,
}) {
  final range = scale.rangeContaining(today);
  final calculatedRange = WorkDateRange(range.start, today);
  final bucketRanges = _bucketRanges(scale, range);
  final buckets = <StatisticsBucket>[];
  int? lowestBucketIndex;
  for (final bucketRange in bucketRanges) {
    if (bucketRange.start.isAfter(today)) {
      buckets.add(StatisticsBucket._(bucketRange, bucketRange, null, const []));
      continue;
    }
    final elapsed = WorkDateRange(
      bucketRange.start,
      _earlier(bucketRange.end, today),
    );
    final contributions = _historicalContributions(
      bucketRange,
      elapsed,
      projects,
      history,
    );
    final totals = _sumTotals(contributions.map((item) => item.totals));
    if (totals._planned > BigInt.zero &&
        (lowestBucketIndex == null ||
            _lowerCompletion(totals, buckets[lowestBucketIndex].totals!))) {
      lowestBucketIndex = buckets.length;
    }
    buckets.add(
      StatisticsBucket._(bucketRange, elapsed, totals, contributions),
    );
  }
  return StatisticsReport._(
    range: range,
    calculatedRange: calculatedRange,
    totals: calculateHistoricalTotals(range, projects, history, asOf: today),
    buckets: List.unmodifiable(buckets),
    lowestBucketIndex: lowestBucketIndex,
    currentGoal: goalProject == null
        ? null
        : _calculateGoalProgress(
            goalProject,
            today,
            history[goalProject.id] ?? const <DayTotal>[],
          ),
  );
}

StatisticsTotals calculateHistoricalTotals(
  WorkDateRange range,
  List<Project> projects,
  Map<String, List<DayTotal>> history, {
  WorkDate? asOf,
}) {
  final end = _earlier(range.end, asOf ?? range.end);
  if (range.start.isAfter(end)) {
    return StatisticsTotals._(0, BigInt.zero, BigInt.zero);
  }
  final elapsed = WorkDateRange(range.start, end);
  return _sumTotals(
    _historicalContributions(
      range,
      elapsed,
      projects,
      history,
    ).map((item) => item.totals),
  );
}

WorkDateRange? projectGoalPeriod(Project project, WorkDate today) {
  final option = project.projectClass;
  final archivedOn = project.archivedOn;
  if (option == null ||
      today.isBefore(project.createdOn) ||
      (archivedOn != null && !archivedOn.isAfter(project.createdOn))) {
    return null;
  }
  final lastActiveDate = archivedOn != null && !archivedOn.isAfter(today)
      ? archivedOn.plusDays(-1)
      : today;
  return _classPeriodContaining(option.period, lastActiveDate);
}

ProjectGoalProgress? _calculateGoalProgress(
  Project project,
  WorkDate today,
  List<DayTotal> history,
) {
  final period = projectGoalPeriod(project, today);
  if (period == null) return null;
  final activeDates = _activeDates(project, period, today)!;
  final minutes = project.projectClass!.minutes;
  final actual = history
      .where((day) => activeDates._containsDate(day.date))
      .fold(0, (total, day) => total + day.minutes);
  return ProjectGoalProgress._(
    period,
    StatisticsTotals._(
      actual,
      _minutesToUnits(minutes),
      _minutesToUnits(min(actual, minutes)),
    ),
  );
}

Iterable<WorkDateRange> _bucketRanges(
  StatisticsScale scale,
  WorkDateRange range,
) sync* {
  var start = range.start;
  while (true) {
    final periodEnd = switch (scale) {
      StatisticsScale.week => start,
      StatisticsScale.month ||
      StatisticsScale.quarter => _weekContaining(start).end,
      StatisticsScale.year => _monthEnd(start.year, start.month),
    };
    final end = _earlier(periodEnd, range.end);
    yield WorkDateRange(start, end);
    if (end == range.end) break;
    start = end.plusDays(1);
  }
}

List<ProjectContribution> _historicalContributions(
  WorkDateRange calendarRange,
  WorkDateRange elapsed,
  List<Project> projects,
  Map<String, List<DayTotal>> history,
) {
  final contributions = <ProjectContribution>[];
  for (final project in projects) {
    final projectHistory = history[project.id] ?? const <DayTotal>[];
    final days = projectHistory
        .where((day) => elapsed._containsDate(day.date))
        .toList();
    final actual = days.fold(0, (total, day) => total + day.minutes);
    var planned = 0;
    var credited = 0;
    final option = project.projectClass;
    var hasLongerPeriodGoal = false;
    if (option != null) {
      final periods = _goalsInRange(option.period, calendarRange);
      hasLongerPeriodGoal = periods.isEmpty;
      final minutesByDate = {
        for (final day in projectHistory) day.date: day.minutes,
      };
      for (final period in periods) {
        final activeDates = _activeDates(project, period, elapsed.end);
        if (activeDates == null) continue;
        var minutes = 0;
        var date = activeDates.start;
        while (true) {
          minutes += minutesByDate[date] ?? 0;
          if (date == activeDates.end) break;
          date = date.plusDays(1);
        }
        planned += option.minutes;
        credited += min(minutes, option.minutes);
      }
    }
    if (days.isNotEmpty || planned > 0) {
      contributions.add(
        ProjectContribution._(
          project,
          StatisticsTotals._(
            actual,
            _minutesToUnits(planned),
            _minutesToUnits(credited),
          ),
          hasLongerPeriodGoal: hasLongerPeriodGoal,
        ),
      );
    }
  }
  return List.unmodifiable(contributions);
}

WorkDateRange? _activeDates(
  Project project,
  WorkDateRange period,
  WorkDate asOf,
) {
  final start = _later(period.start, project.createdOn);
  var end = _earlier(period.end, asOf);
  final archivedOn = project.archivedOn;
  if (archivedOn != null && !archivedOn.isAfter(end)) {
    if (!archivedOn.isAfter(start)) return null;
    end = archivedOn.plusDays(-1);
  }
  return start.isAfter(end) ? null : WorkDateRange(start, end);
}

Iterable<WorkDateRange> _goalsInRange(
  ClassPeriod period,
  WorkDateRange range,
) sync* {
  var date = range.start;
  while (true) {
    final full = _classPeriodContaining(period, date);
    if (period == ClassPeriod.week) {
      // When the containing month is part of the interval, Sunday decides
      // where the whole week is counted, including across larger boundaries.
      final sundayMonth = StatisticsScale.month.rangeContaining(full.end);
      if (range._containsRange(full) || range._containsRange(sundayMonth)) {
        yield full;
      }
    } else if (range._containsRange(full)) {
      yield full;
    }
    if (!full.end.isBefore(range.end)) break;
    date = full.end.plusDays(1);
  }
}

WorkDateRange _classPeriodContaining(ClassPeriod period, WorkDate date) =>
    switch (period) {
      ClassPeriod.day => WorkDateRange(date, date),
      ClassPeriod.week => StatisticsScale.week.rangeContaining(date),
      ClassPeriod.month => StatisticsScale.month.rangeContaining(date),
      ClassPeriod.quarter => StatisticsScale.quarter.rangeContaining(date),
    };

StatisticsTotals _sumTotals(Iterable<StatisticsTotals> parts) {
  var actual = 0;
  var planned = BigInt.zero;
  var credited = BigInt.zero;
  for (final part in parts) {
    actual += part.actualMinutes;
    planned += part._planned;
    credited += part._credited;
  }
  return StatisticsTotals._(actual, planned, credited);
}

bool _lowerCompletion(StatisticsTotals left, StatisticsTotals right) =>
    left._credited * right._planned < right._credited * left._planned;

WorkDateRange _weekContaining(WorkDate date) {
  final start = date.monday;
  final daysThroughEndOfCalendar = start.daysUntil(WorkDate(9999, 12, 31));
  return WorkDateRange(start, start.plusDays(min(6, daysThroughEndOfCalendar)));
}

WorkDate _monthEnd(int year, int month) =>
    WorkDate.local(DateTime.utc(year, month + 1, 0));

WorkDate _earlier(WorkDate a, WorkDate b) => a.isBefore(b) ? a : b;
WorkDate _later(WorkDate a, WorkDate b) => a.isAfter(b) ? a : b;

// The weekly estimates divide minutes by 4 and 12. Historical goals are whole
// minutes, so both calculations are exact in twelfths of a minute.
final _unitsPerMinute = BigInt.from(12);
final _hundred = BigInt.from(100);
final _weeklyBudget = _minutesToUnits(6000);

BigInt _minutesToUnits(int minutes) => BigInt.from(minutes) * _unitsPerMinute;

int _round(BigInt numerator, BigInt denominator) =>
    ((numerator + denominator ~/ BigInt.two) ~/ denominator).toInt();
