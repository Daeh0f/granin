import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/granin_store.dart';
import '../data/models.dart';
import '../data/statistics.dart';
import 'granin_theme.dart';
import 'labels.dart';
import 'project_history.dart';
import 'statistics_widgets.dart';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({required this.store, super.key});

  final GraninStore store;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  StatisticsScale _scale = StatisticsScale.month;
  late Future<(StatisticsScale, StatisticsReport)> _statistics = _load();
  late final StreamSubscription<String> _automaticTimeChanges;

  @override
  void initState() {
    super.initState();
    _automaticTimeChanges = widget.store.automaticTimeChanges.listen(
      (_) => _refresh(),
    );
  }

  @override
  void dispose() {
    unawaited(_automaticTimeChanges.cancel());
    super.dispose();
  }

  Future<(StatisticsScale, StatisticsReport)> _load() async {
    final scale = _scale;
    return (scale, await widget.store.statistics(scale));
  }

  void _refresh() {
    final updated = _load();
    setState(() {
      _statistics = updated;
    });
  }

  void _selectScale(StatisticsScale scale) {
    if (_scale == scale) return;
    setState(() {
      _scale = scale;
      _statistics = _load();
    });
  }

  Future<void> _openContributions(
    StatisticsScale scale,
    StatisticsReport report,
    int index,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _ProjectContributions(
          store: widget.store,
          scale: scale,
          report: report,
          initialIndex: index,
        ),
      ),
    );
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) => GraninPage(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ScreenHeader('Статистика', titleSize: 24),
        Expanded(
          child: FutureBuilder(
            future: _statistics,
            builder: (context, snapshot) {
              final result = snapshot.data;
              return ListView(
                key: const PageStorageKey('statistics'),
                padding: graninGutter.add(
                  const EdgeInsets.only(top: 3, bottom: 20),
                ),
                children: [
                  StatisticsScaleFilter(
                    scales: overallScales,
                    selected: _scale,
                    onSelect: _selectScale,
                  ),
                  const SizedBox(height: 18),
                  if (snapshot.hasError)
                    _StatisticsError(onRetry: _refresh)
                  else if (result == null)
                    const Center(child: CircularProgressIndicator())
                  else ...[
                    Semantics(
                      header: true,
                      child: Text(
                        statisticsPeriod(result.$2.range, result.$1),
                        style: heading(24),
                      ),
                    ),
                    const SizedBox(height: 9),
                    _CompletionOverview(
                      report: result.$2,
                      scale: result.$1,
                      onSelect: (index) =>
                          _openContributions(result.$1, result.$2, index),
                    ),
                    const SizedBox(height: 15),
                    Text(
                      'Коснитесь столбца или даты, чтобы увидеть вклад.',
                      style: body(14, color: GraninColors.secondary),
                    ),
                    if (result.$2.lowestBucketIndex case final index?) ...[
                      const SizedBox(height: 7),
                      _LowestCompletion(
                        bucket: result.$2.buckets[index],
                        onTap: () =>
                            _openContributions(result.$1, result.$2, index),
                      ),
                    ],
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

class _StatisticsError extends StatelessWidget {
  const _StatisticsError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: onRetry,
      child: const Text('Не удалось загрузить статистику. Повторить'),
    ),
  );
}

class _CompletionOverview extends StatelessWidget {
  const _CompletionOverview({
    required this.report,
    required this.scale,
    required this.onSelect,
  });

  final StatisticsReport report;
  final StatisticsScale scale;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final totals = report.totals;
    final percent = totals.roundedCompletionPercent;
    final showsCompletion = report.lowestBucketIndex != null;
    return GraninCard(
      color: GraninColors.forest,
      radius: 20,
      padding: const EdgeInsets.fromLTRB(15, 15, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            percent == null ? 'Общий факт' : 'Выполнение плана',
            style: body(
              14,
              color: GraninColors.onForest,
              weight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            percent == null ? durationLabel(totals.actualMinutes) : '$percent%',
            style: heading(36, color: GraninColors.lime),
          ),
          const SizedBox(height: 8),
          Text(
            percent == null ? 'Нет цели за период' : creditedOverPlan(totals),
            style: body(
              14,
              color: GraninColors.onForest,
              weight: FontWeight.w700,
            ),
          ),
          if (percent != null) ...[
            const SizedBox(height: 4),
            Text(
              'Общий факт · ${durationLabel(totals.actualMinutes)}',
              style: body(14, color: GraninColors.onForest),
            ),
          ],
          const SizedBox(height: 17),
          Text(
            showsCompletion ? 'Выполнение плана, %' : 'Факт, мин',
            style: body(
              12,
              color: GraninColors.onForest,
              weight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          StatisticsChart(
            report: report,
            scale: scale,
            overall: true,
            dark: true,
            onSelect: onSelect,
          ),
          const SizedBox(height: 15),
          Text(
            switch (scale) {
              StatisticsScale.week || StatisticsScale.month => 'Дни месяца',
              StatisticsScale.quarter => 'Начало интервала',
              StatisticsScale.year => 'Месяц',
            },
            textAlign: TextAlign.center,
            style: body(
              12,
              color: GraninColors.onForest,
              weight: FontWeight.w700,
            ),
          ),
          if (showsCompletion &&
              report.buckets.any(
                (bucket) =>
                    bucket.totals != null &&
                    bucket.totals!.completionPercent == null,
              )) ...[
            const SizedBox(height: 7),
            Text(
              '—  Без цели за интервал',
              style: body(12, color: GraninColors.onForest),
            ),
          ],
        ],
      ),
    );
  }
}

class _LowestCompletion extends StatelessWidget {
  const _LowestCompletion({required this.bucket, required this.onTap});

  final StatisticsBucket bucket;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GraninCard(
    radius: 16,
    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
    onTap: onTap,
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Самое низкое выполнение',
                style: body(
                  14,
                  weight: FontWeight.w700,
                  color: GraninColors.secondary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${statisticsDates(bucket.range)} · ${bucket.totals!.roundedCompletionPercent}%',
                style: heading(17),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        const Icon(
          PhosphorIconsRegular.caretRight,
          size: 18,
          color: GraninColors.icon,
        ),
      ],
    ),
  );
}

class _ProjectContributions extends StatefulWidget {
  const _ProjectContributions({
    required this.store,
    required this.scale,
    required this.report,
    required this.initialIndex,
  });

  final GraninStore store;
  final StatisticsScale scale;
  final StatisticsReport report;
  final int initialIndex;

  @override
  State<_ProjectContributions> createState() => _ProjectContributionsState();
}

class _ProjectContributionsState extends State<_ProjectContributions> {
  late StatisticsReport _report = widget.report;
  late int _index = widget.initialIndex;
  final _scroll = ScrollController();
  bool _refreshFailed = false;
  late final StreamSubscription<String> _automaticTimeChanges;

  @override
  void initState() {
    super.initState();
    _automaticTimeChanges = widget.store.automaticTimeChanges.listen(
      (_) => unawaited(_refresh()),
    );
  }

  @override
  void dispose() {
    unawaited(_automaticTimeChanges.cancel());
    _scroll.dispose();
    super.dispose();
  }

  void _step(int delta) {
    setState(() => _index += delta);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _refresh() async {
    try {
      final report = await widget.store.statistics(
        widget.scale,
        asOf: widget.report.calculatedRange.end,
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _refreshFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _refreshFailed = true);
    }
  }

  Future<void> _openProject(ProjectContribution contribution) async {
    final range = _report.buckets[_index].range;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ProjectRecordsScreen(
          store: widget.store,
          project: contribution.project,
          range: range,
          calendarRange: _report.buckets[_index].calendarRange,
        ),
      ),
    );
    if (mounted && !contribution.project.isArchived) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final bucket = _report.buckets[_index];
    final totals = bucket.totals!;
    final previous = _index > 0 && _report.buckets[_index - 1].totals != null;
    final next =
        _index + 1 < _report.buckets.length &&
        _report.buckets[_index + 1].totals != null;
    return GraninPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ScreenHeader('Вклад амбиций', titleSize: 24),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: graninGutter.add(const EdgeInsets.only(bottom: 12)),
              children: [
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    statisticsDates(bucket.range, includeYear: true),
                    style: heading(24),
                  ),
                ),
                const SizedBox(height: 12),
                _ContributionTotals(totals),
                const SizedBox(height: 16),
                if (_refreshFailed) _StatisticsError(onRetry: _refresh),
                Semantics(
                  header: true,
                  child: Text('Амбиции за этот интервал', style: heading(17)),
                ),
                const SizedBox(height: 12),
                if (bucket.contributions.isEmpty)
                  GraninCard(
                    child: Text(
                      'За эти даты нет планов и записей.',
                      style: body(14, color: GraninColors.secondary),
                    ),
                  ),
                for (
                  var index = 0;
                  index < bucket.contributions.length;
                  index++
                ) ...[
                  _ContributionCard(
                    entry: bucket.contributions[index],
                    showOpenLabel:
                        index == 0 && totals.completionPercent != null,
                    onTap: () => _openProject(bucket.contributions[index]),
                  ),
                  const SizedBox(height: 10),
                ],
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: _IntervalButton(
                        'Предыдущий',
                        back: true,
                        onTap: previous ? () => _step(-1) : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _IntervalButton(
                        'Следующий',
                        onTap: next ? () => _step(1) : null,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ContributionTotals extends StatelessWidget {
  const _ContributionTotals(this.totals);

  final StatisticsTotals totals;

  @override
  Widget build(BuildContext context) {
    final percent = totals.roundedCompletionPercent;
    return GraninCard(
      color: GraninColors.forest,
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            percent == null ? 'Общий факт' : 'Выполнение плана',
            style: body(
              14,
              weight: FontWeight.w700,
              color: GraninColors.onForest,
            ),
          ),
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 4,
              children: [
                Text(
                  percent == null
                      ? durationLabel(totals.actualMinutes)
                      : '$percent%',
                  style: heading(36, color: GraninColors.lime),
                ),
                if (percent != null)
                  Text(
                    creditedOverPlan(totals),
                    style: body(
                      14,
                      weight: FontWeight.w700,
                      color: GraninColors.lime,
                    ),
                  ),
              ],
            ),
          ),
          if (percent != null)
            const Divider(
              height: 13,
              thickness: 1,
              color: GraninColors.chartBaseline,
            ),
          Text(
            percent == null
                ? 'Нет цели за интервал'
                : 'Общий факт · ${durationLabel(totals.actualMinutes)}',
            style: body(
              14,
              weight: FontWeight.w700,
              color: GraninColors.onForest,
            ),
          ),
        ],
      ),
    );
  }
}

class _ContributionCard extends StatelessWidget {
  const _ContributionCard({
    required this.entry,
    required this.showOpenLabel,
    required this.onTap,
  });

  final ProjectContribution entry;
  final bool showOpenLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final project = entry.project;
    final totals = entry.totals;
    final percent = totals.roundedCompletionPercent;
    final fact = 'Факт ${durationLabel(totals.actualMinutes)}';
    final classPeriod = project.projectClass?.period;
    final plan = switch (classPeriod) {
      _ when percent != null =>
        'План ${durationLabel(totals.roundedPlannedMinutes)}',
      null => 'Без класса',
      _ when !entry.hasLongerPeriodGoal => 'Без цели за интервал',
      ClassPeriod.day => 'Цель за день',
      ClassPeriod.week => 'Цель за неделю',
      ClassPeriod.month => 'Цель за месяц',
      ClassPeriod.quarter => 'Цель за квартал',
    };
    final openLabel = 'Открыть ${project.name}';
    return GraninCard(
      radius: 16,
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 39,
              height: 39,
              decoration: BoxDecoration(
                color: GraninColors.monogram,
                borderRadius: BorderRadius.circular(13),
              ),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(4),
              child: FittedBox(
                child: Text(
                  project.name.characters.first.toUpperCase(),
                  style: heading(16, color: GraninColors.forest),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(project.name, style: heading(17)),
                const SizedBox(height: 4),
                Text(
                  '$fact · $plan',
                  style: body(
                    14,
                    weight: FontWeight.w600,
                    color: GraninColors.secondary,
                  ),
                ),
                if (percent != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Зачёт ${durationLabel(totals.roundedCreditedMinutes)}'
                    ' · Осталось ${durationLabel(totals.roundedRemainingMinutes)}',
                    style: body(
                      12,
                      weight: FontWeight.w700,
                      color: GraninColors.forest,
                    ),
                  ),
                ],
                if (showOpenLabel) ...[
                  const SizedBox(height: 5),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: GraninColors.filter,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              openLabel,
                              style: body(
                                14,
                                weight: FontWeight.w700,
                                color: GraninColors.forest,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(
                            PhosphorIconsRegular.caretRight,
                            size: 16,
                            color: GraninColors.icon,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!showOpenLabel) ...[
            const SizedBox(width: 8),
            const Icon(
              PhosphorIconsRegular.caretRight,
              size: 16,
              color: GraninColors.icon,
            ),
          ],
        ],
      ),
    );
  }
}

class _IntervalButton extends StatelessWidget {
  const _IntervalButton(this.label, {this.back = false, this.onTap});

  final String label;
  final bool back;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      backgroundColor: GraninColors.card,
      foregroundColor: GraninColors.forest,
      disabledBackgroundColor: GraninColors.disabled,
      disabledForegroundColor: GraninColors.secondary,
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      side: const BorderSide(color: GraninColors.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    onPressed: onTap,
    child: Row(
      children: [
        if (back) const Icon(PhosphorIconsRegular.caretLeft, size: 16),
        Expanded(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: body(
              14,
              weight: FontWeight.w700,
              color: onTap == null
                  ? GraninColors.secondary
                  : GraninColors.forest,
            ),
          ),
        ),
        if (!back) const Icon(PhosphorIconsRegular.caretRight, size: 16),
      ],
    ),
  );
}
