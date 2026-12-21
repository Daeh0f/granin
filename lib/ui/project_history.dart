import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/granin_store.dart';
import '../data/models.dart';
import '../data/statistics.dart';
import 'granin_theme.dart';
import 'labels.dart';
import 'project_editor.dart';
import 'statistics_widgets.dart';
import 'time_editor.dart';

class ProjectHistory extends StatefulWidget {
  const ProjectHistory({required this.store, required this.project, super.key});

  final GraninStore store;
  final Project project;

  @override
  State<ProjectHistory> createState() => _ProjectHistoryState();
}

class _ProjectHistoryState extends State<ProjectHistory> {
  late Project _project = widget.project;
  StatisticsScale _scale = StatisticsScale.week;
  late Future<_ProjectPeriod> _history = _load();
  late final StreamSubscription<String> _automaticTimeChanges;

  @override
  void initState() {
    super.initState();
    _automaticTimeChanges = widget.store.automaticTimeChanges
        .where((projectId) => projectId == _project.id)
        .listen((_) => _refresh());
  }

  @override
  void dispose() {
    unawaited(_automaticTimeChanges.cancel());
    super.dispose();
  }

  Future<_ProjectPeriod> _load() async {
    final scale = _scale;
    final report = await widget.store.statistics(scale, projectId: _project.id);
    final days = await widget.store.history(
      _project.id,
      range: report.calculatedRange,
    );
    final hasOtherDates = await widget.store.hasHistoryOutside(
      _project.id,
      report.calculatedRange,
    );
    return (
      scale: scale,
      report: report,
      days: days,
      hasOtherDates: hasOtherDates,
    );
  }

  void _refresh() {
    final updated = _load();
    setState(() {
      _history = updated;
    });
  }

  void _selectScale(StatisticsScale scale) {
    if (_scale == scale) return;
    setState(() {
      _scale = scale;
      _history = _load();
    });
  }

  Future<void> _editProject() async {
    final result = await Navigator.of(context).push<EditResult>(
      MaterialPageRoute(
        builder: (_) => ProjectEditor(store: widget.store, project: _project),
      ),
    );
    if (!mounted || result == null) return;
    if (result == EditResult.archived || result == EditResult.deleted) {
      Navigator.of(context).pop(result);
      return;
    }
    final updated = await widget.store.project(_project.id);
    if (!mounted) return;
    if (updated == null) {
      Navigator.of(context).pop(EditResult.deleted);
      return;
    }
    setState(() {
      _project = updated;
      _history = _load();
    });
  }

  Future<void> _openRecords(StatisticsBucket? bucket) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ProjectRecordsScreen(
          store: widget.store,
          project: _project,
          range: bucket?.range,
          calendarRange: bucket?.calendarRange,
        ),
      ),
    );
    if (mounted && !_project.isArchived) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final archived = _project.isArchived;
    return GraninPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenHeader(
            _project.name,
            titleSize: 28,
            trailing: archived
                ? const GraninPill(
                    label: 'В архиве',
                    icon: PhosphorIconsRegular.archive,
                    compact: true,
                  )
                : Semantics(
                    label: 'Редактировать',
                    button: true,
                    onTap: _editProject,
                    excludeSemantics: true,
                    child: GraninIconButton(
                      label: 'Редактировать',
                      icon: PhosphorIconsRegular.pencilSimple,
                      onPressed: _editProject,
                    ),
                  ),
          ),
          Expanded(
            child: FutureBuilder(
              future: _history,
              builder: (context, snapshot) {
                if (snapshot.hasError) return _HistoryError(onRetry: _refresh);
                final history = snapshot.data;
                if (history == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                final (:scale, :report, :days, :hasOtherDates) = history;
                final isNew =
                    !archived &&
                    _project.projectClass == null &&
                    scale == StatisticsScale.week &&
                    _project.createdOn == widget.store.today &&
                    days.isEmpty &&
                    !hasOtherDates;
                return ListView(
                  key: const PageStorageKey('project-history'),
                  padding: graninGutter.add(
                    const EdgeInsets.only(top: 3, bottom: 20),
                  ),
                  children: [
                    if (archived)
                      _ArchivePeriod(
                        label: statisticsPeriod(report.range, scale),
                        onSelect: _selectScale,
                      )
                    else if (!isNew)
                      StatisticsScaleFilter(
                        scales: projectScales,
                        selected: _scale,
                        onSelect: _selectScale,
                      ),
                    if (!isNew) const SizedBox(height: 16),
                    ...[
                      if (archived)
                        _ArchivedOverview(
                          report: report,
                          scale: scale,
                          onSelect: (index) =>
                              _openRecords(report.buckets[index]),
                        )
                      else ...[
                        _ProjectTotals(
                          actualMinutes: report.totals.actualMinutes,
                          scale: scale,
                          goal: report.currentGoal,
                          goalPeriod: _project.projectClass?.period,
                        ),
                        const SizedBox(height: 14),
                        GraninCard(
                          radius: 18,
                          padding: const EdgeInsets.fromLTRB(4, 12, 4, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  isNew
                                      ? 'Последние даты'
                                      : statisticsPeriod(report.range, scale),
                                  style: body(14, weight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(height: 4),
                              if (isNew)
                                const SizedBox(
                                  height: 128,
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(11, 0, 11, 34),
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: Divider(
                                        height: 1,
                                        color: GraninColors.border,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                StatisticsChart(
                                  report: report,
                                  scale: scale,
                                  onSelect: (index) =>
                                      _openRecords(report.buckets[index]),
                                ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      _ProjectRecords(
                        store: widget.store,
                        project: _project,
                        days: days,
                        onChanged: _refresh,
                        grouped: archived,
                        title: archived ? 'Записи времени' : 'История',
                        openAll: hasOtherDates
                            ? () => _openRecords(null)
                            : null,
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

typedef _ProjectPeriod = ({
  StatisticsScale scale,
  StatisticsReport report,
  List<DayTotal> days,
  bool hasOtherDates,
});

class ProjectRecordsScreen extends StatefulWidget {
  const ProjectRecordsScreen({
    required this.store,
    required this.project,
    required this.range,
    this.calendarRange,
    super.key,
  });

  final GraninStore store;
  final Project project;
  final WorkDateRange? range;
  final WorkDateRange? calendarRange;

  @override
  State<ProjectRecordsScreen> createState() => _ProjectRecordsScreenState();
}

class _ProjectRecordsScreenState extends State<ProjectRecordsScreen> {
  late Future<(StatisticsTotals?, List<DayTotal>)> _history = _load();
  late final StreamSubscription<String> _automaticTimeChanges;

  @override
  void initState() {
    super.initState();
    _automaticTimeChanges = widget.store.automaticTimeChanges
        .where((projectId) => projectId == widget.project.id)
        .listen((_) => _refresh());
  }

  @override
  void dispose() {
    unawaited(_automaticTimeChanges.cancel());
    super.dispose();
  }

  Future<(StatisticsTotals?, List<DayTotal>)> _load() async {
    final range = widget.range;
    final days = await widget.store.history(widget.project.id, range: range);
    final totals = range == null
        ? null
        : await widget.store.projectStatistics(
            widget.project.id,
            widget.calendarRange ?? range,
            asOf: range.end,
          );
    return (totals, days);
  }

  void _refresh() {
    final updated = _load();
    setState(() {
      _history = updated;
    });
  }

  @override
  Widget build(BuildContext context) => GraninPage(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ScreenHeader('Записи амбиции', titleSize: 28),
        Expanded(
          child: FutureBuilder(
            future: _history,
            builder: (context, snapshot) {
              if (snapshot.hasError) return _HistoryError(onRetry: _refresh);
              final history = snapshot.data;
              if (history == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final (totals, days) = history;
              final range = widget.range;
              final minutes =
                  totals?.actualMinutes ??
                  days.fold<int>(0, (total, day) => total + day.minutes);
              final total = '${durationLabel(minutes)} учтено';
              return ListView(
                padding: graninGutter.add(
                  const EdgeInsets.only(top: 8, bottom: 20),
                ),
                children: [
                  Text(
                    widget.project.name,
                    style: body(
                      14,
                      color: GraninColors.secondary,
                      weight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    range == null ? 'Все даты' : statisticsDates(range),
                    style: heading(26),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    totals != null && totals.plannedMinutes > 0
                        ? '$total · ориентир ${durationLabel(totals.roundedPlannedMinutes)}'
                        : total,
                    style: body(14, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 20),
                  _ProjectRecords(
                    store: widget.store,
                    project: widget.project,
                    days: days,
                    onChanged: _refresh,
                    grouped: true,
                    emptyLabel: 'Записей нет',
                    range: range,
                    title: 'История',
                  ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _HistoryError extends StatelessWidget {
  const _HistoryError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: onRetry,
      child: const Text('Не удалось загрузить историю. Повторить'),
    ),
  );
}

class _ArchivePeriod extends StatelessWidget {
  const _ArchivePeriod({required this.label, required this.onSelect});

  final String label;
  final ValueChanged<StatisticsScale> onSelect;

  @override
  Widget build(BuildContext context) => PopupMenuButton<StatisticsScale>(
    tooltip: 'Выбрать период',
    onSelected: onSelect,
    itemBuilder: (context) => [
      for (final scale in projectScales)
        PopupMenuItem(value: scale, child: Text(scaleLabel(scale))),
    ],
    child: GraninCard(
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            const Icon(
              PhosphorIconsRegular.calendarBlank,
              size: 20,
              color: GraninColors.icon,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(label, style: body(14, weight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),
            const Icon(
              PhosphorIconsRegular.caretDown,
              size: 16,
              color: GraninColors.icon,
            ),
          ],
        ),
      ),
    ),
  );
}

class _ArchivedOverview extends StatelessWidget {
  const _ArchivedOverview({
    required this.report,
    required this.scale,
    required this.onSelect,
  });

  final StatisticsReport report;
  final StatisticsScale scale;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final goal = report.currentGoal;
    return GraninCard(
      color: GraninColors.forest,
      radius: 20,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _factPeriod(scale),
            style: body(
              12,
              weight: FontWeight.w600,
              color: GraninColors.onForest,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                durationLabel(report.totals.actualMinutes),
                style: heading(26, color: GraninColors.lime),
              ),
              if (goal != null)
                Text(
                  'Цель · ${statisticsDates(goal.range, includeYear: goal.range.end.year != report.range.start.year)}',
                  style: body(
                    12,
                    weight: FontWeight.w600,
                    color: GraninColors.onForest,
                  ),
                ),
            ],
          ),
          if (goal != null) ...[
            const SizedBox(height: 5),
            Text(
              _goalProgress(goal.totals),
              style: body(12, color: GraninColors.onForest),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: goal.totals.completionPercent! / 100,
              minHeight: 5,
              borderRadius: BorderRadius.circular(4),
              color: GraninColors.lime,
              backgroundColor: GraninColors.chartBaseline,
            ),
          ],
          const SizedBox(height: 10),
          StatisticsChart(
            report: report,
            scale: scale,
            onSelect: onSelect,
            dark: true,
          ),
        ],
      ),
    );
  }
}

class _ProjectTotals extends StatelessWidget {
  const _ProjectTotals({
    required this.actualMinutes,
    required this.scale,
    required this.goal,
    required this.goalPeriod,
  });

  final int actualMinutes;
  final StatisticsScale scale;
  final ProjectGoalProgress? goal;
  final ClassPeriod? goalPeriod;

  @override
  Widget build(BuildContext context) {
    final progress = goal;
    final period = goalPeriod;
    return GraninCard(
      color: GraninColors.forest,
      radius: 20,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final label = _total(
                period == null ? 'Учтено' : _factPeriod(scale),
                durationLabel(actualMinutes),
                period == null || scale == StatisticsScale.week ? 24 : 20,
              );
              if (progress == null || period == null) return label;
              final target = _total(
                switch (period) {
                  ClassPeriod.day => 'Цель дня',
                  ClassPeriod.week => 'Цель недели',
                  ClassPeriod.month => 'Цель месяца',
                  ClassPeriod.quarter => 'Цель квартала',
                },
                statisticsDates(progress.range),
                18,
              );
              if (width < MediaQuery.textScalerOf(context).scale(24) * 9) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [label, const SizedBox(height: 10), target],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: label),
                  Container(
                    width: 1,
                    height: MediaQuery.textScalerOf(context).scale(52),
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    color: GraninColors.chartBaseline,
                  ),
                  Expanded(child: target),
                ],
              );
            },
          ),
          if (progress != null) ...[
            const SizedBox(height: 10),
            Text(
              _goalProgress(progress.totals),
              style: body(14, color: GraninColors.onForest),
            ),
          ],
        ],
      ),
    );
  }

  Widget _total(String label, String value, double size) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: body(12, weight: FontWeight.w600, color: GraninColors.onForest),
      ),
      const SizedBox(height: 4),
      Text(value, style: heading(size, color: GraninColors.lime)),
    ],
  );
}

String _factPeriod(StatisticsScale scale) => switch (scale) {
  StatisticsScale.week => 'Факт за неделю',
  StatisticsScale.month => 'Факт за месяц',
  StatisticsScale.quarter => 'Факт за квартал',
  StatisticsScale.year => 'Факт за год',
};

String _goalProgress(StatisticsTotals totals) =>
    '${creditedOverPlan(totals)} · ${totals.roundedCompletionPercent}%';

class _ProjectRecords extends StatelessWidget {
  const _ProjectRecords({
    required this.store,
    required this.project,
    required this.days,
    required this.onChanged,
    required this.title,
    required this.grouped,
    this.emptyLabel,
    this.openAll,
    this.range,
  });

  final GraninStore store;
  final Project project;
  final List<DayTotal> days;
  final VoidCallback onChanged;
  final String title;
  final String? emptyLabel;
  final bool grouped;
  final VoidCallback? openAll;
  final WorkDateRange? range;

  Future<void> _addTime(BuildContext context) async {
    final generation = store.generation;
    final date = await Navigator.of(context).push<WorkDate>(
      MaterialPageRoute(
        builder: (_) => TimeCalendar(
          projectName: project.name,
          today: store.today,
          range: range,
        ),
      ),
    );
    if (!context.mounted || date == null) return;
    try {
      final minutes = await store.dayTotal(project.id, date);
      if (context.mounted &&
          generation == store.generation &&
          ModalRoute.of(context)?.isCurrent == true) {
        await _editTime(
          context,
          DayTotal(date, minutes),
          generation: generation,
          add: true,
        );
      }
    } catch (_) {
      if (context.mounted) {
        showSaveError(context, 'Не удалось прочитать время за дату.');
      }
    }
  }

  Future<void> _editTime(
    BuildContext context,
    DayTotal day, {
    required int generation,
    bool add = false,
  }) async {
    final success = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TimeEditor(
          store: store,
          project: project,
          day: day,
          add: add,
          generation: generation,
        ),
      ),
    );
    if (context.mounted && success == true) onChanged();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: heading(18)),
            ),
          ),
          if (!project.isArchived)
            GraninIconButton(
              label: 'Добавить время',
              icon: PhosphorIconsRegular.plus,
              onPressed: () => _addTime(context),
              filled: true,
            ),
        ],
      ),
      if (openAll != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: openAll,
            child: const Text('Все записи'),
          ),
        ),
      const SizedBox(height: 6),
      if (days.isEmpty)
        GraninCard(
          radius: 16,
          padding: const EdgeInsets.all(14),
          child: Text(
            emptyLabel ??
                (project.isArchived
                    ? 'Записей пока нет.'
                    : 'Записей пока нет.\nДобавьте время кнопкой «+».'),
            style: body(14, color: GraninColors.secondary),
          ),
        )
      else if (grouped)
        GraninCard(
          radius: 16,
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var index = 0; index < days.length; index++) ...[
                if (index > 0)
                  const Divider(
                    height: 1,
                    thickness: 1,
                    indent: 16,
                    endIndent: 16,
                    color: GraninColors.border,
                  ),
                _dayRow(context, days[index]),
              ],
            ],
          ),
        )
      else
        for (final day in days)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: GraninCard(
              radius: 16,
              padding: EdgeInsets.zero,
              child: _dayRow(context, day),
            ),
          ),
    ],
  );

  Widget _dayRow(BuildContext context, DayTotal day) => InkWell(
    onTap: project.isArchived
        ? null
        : () => _editTime(context, day, generation: store.generation),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 26),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Text(
                historyDateLabel(day.date, store.today),
                style: body(14, weight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Text(
                durationLabel(day.minutes),
                style: body(14, weight: FontWeight.w700),
                textAlign: TextAlign.end,
              ),
            ),
            if (!project.isArchived) ...[
              const SizedBox(width: 8),
              const Icon(
                PhosphorIconsRegular.caretRight,
                size: 16,
                color: GraninColors.icon,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
